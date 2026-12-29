//! Keeps track of every phone and keeps trying until each one is usable.
use crate::usb::{self, Seen};
use mtp_rs::CancelToken;
use mtp_rs::mtp::{Error, MtpDevice, Storage};
use serde::Serialize;
use serde_json::{Value, json};
use std::collections::{BTreeMap, HashMap};
use std::future::Future;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::sync::{Notify, RwLock, Semaphore, mpsc::UnboundedSender, watch};
use tokio::task::JoinHandle;
use tokio::time::{Instant, sleep, timeout};

/// With no sign of life for this long, the phone is treated as stuck.
pub const STALL: Duration = Duration::from_secs(45);

#[derive(Debug)]
pub enum Fault {
    Mtp(Error),
    Io(std::io::Error),
    Cancelled,
    Stalled,
    Said(String),
}
pub type Res<T> = Result<T, Fault>;

impl From<Error> for Fault {
    fn from(e: Error) -> Self {
        if matches!(e, Error::Cancelled) { Fault::Cancelled } else { Fault::Mtp(e) }
    }
}
impl From<std::io::Error> for Fault {
    fn from(e: std::io::Error) -> Self {
        Fault::Io(e)
    }
}

impl Fault {
    /// The connection is dead, so the phone has to be opened again.
    pub fn ends_session(&self) -> bool {
        matches!(
            self,
            Fault::Stalled | Fault::Mtp(Error::Disconnected | Error::DeviceReset | Error::Timeout | Error::NoDevice)
        )
    }
    /// Carrying on with the next file would only fail the same way.
    pub fn ends_batch(&self) -> bool {
        self.ends_session()
            || matches!(self, Fault::Cancelled | Fault::Mtp(Error::StorageFull))
            || matches!(self, Fault::Io(e) if matches!(e.raw_os_error(), Some(libc::ENOSPC | libc::EROFS)))
    }
    pub fn text(&self) -> String {
        match self {
            Fault::Cancelled => "Cancelled.".into(),
            Fault::Stalled | Fault::Mtp(Error::Timeout) => {
                "The phone stopped responding. Unlock it, or unplug it and plug it back in.".into()
            }
            Fault::Mtp(Error::Disconnected | Error::NoDevice) => "The phone was disconnected.".into(),
            Fault::Mtp(Error::DeviceReset) => "The phone restarted its connection. Try again.".into(),
            Fault::Mtp(Error::StorageFull) => "The phone is full.".into(),
            Fault::Mtp(Error::AccessDenied) => "The phone doesn’t allow changes here.".into(),
            Fault::Mtp(Error::NotFound | Error::StaleHandle) => "The item is no longer on the phone.".into(),
            Fault::Mtp(Error::NameTooLong { .. }) => "The name is too long for the phone.".into(),
            Fault::Mtp(Error::Unsupported) => "This phone doesn’t support that.".into(),
            Fault::Mtp(e) => format!("The phone reported a problem: {e}."),
            Fault::Io(e) if e.raw_os_error() == Some(libc::ENOSPC) => "The Mac is out of space.".into(),
            Fault::Io(e) if e.kind() == std::io::ErrorKind::PermissionDenied => {
                "The Mac doesn’t allow access to this location.".into()
            }
            Fault::Io(e) => format!("The Mac reported a problem: {e}."),
            Fault::Said(s) => s.clone(),
        }
    }
}

/// Copies go one at a time, since a phone handles parallel copies badly. The others wait here in order.
#[derive(Default)]
pub struct Line {
    state: Mutex<Queue>,
    moved: Notify,
}
#[derive(Default)]
struct Queue {
    busy: bool,
    waiting: Vec<u64>,
}
/// Being first. Dropping it lets the next one go.
pub struct Turn(Arc<Line>);
impl Drop for Turn {
    fn drop(&mut self) {
        self.0.state.lock().unwrap().busy = false;
        self.0.moved.notify_waiters();
    }
}
/// A place in the line, given up when dropped.
struct Spot<'a>(&'a Line, u64);
impl Drop for Spot<'_> {
    fn drop(&mut self) {
        self.0.state.lock().unwrap().waiting.retain(|id| *id != self.1);
        self.0.moved.notify_waiters();
    }
}
impl Line {
    pub async fn wait(self: Arc<Self>, id: u64) -> Turn {
        self.state.lock().unwrap().waiting.push(id);
        let _spot = Spot(&self, id);
        loop {
            // Made before looking, so a change in between isn't missed.
            let moved = self.moved.notified();
            {
                let mut queue = self.state.lock().unwrap();
                if !queue.busy && queue.waiting.first() == Some(&id) {
                    queue.busy = true;
                    return Turn(self.clone());
                }
            }
            moved.await;
        }
    }
    /// Let this one go next, if it's still waiting.
    pub fn front(&self, id: u64) {
        let mut queue = self.state.lock().unwrap();
        if let Some(at) = queue.waiting.iter().position(|w| *w == id) {
            queue.waiting[..=at].rotate_right(1);
            drop(queue);
            self.moved.notify_waiters();
        }
    }
    pub fn is_free(&self) -> bool {
        let queue = self.state.lock().unwrap();
        !queue.busy && queue.waiting.is_empty()
    }
}

/// Stops or pauses one request.
#[derive(Default)]
pub struct Cancel {
    pub token: CancelToken,
    wake: Notify,
    paused: watch::Sender<bool>,
    /// A copy's place at the front of the line. Given up while paused, so the next copy can go.
    turn: Mutex<Option<Box<dyn Send>>>,
}
impl Cancel {
    pub fn cancel(&self) {
        self.token.cancel();
        self.wake.notify_one();
    }
    pub fn check(&self) -> Res<()> {
        if self.token.is_cancelled() { Err(Fault::Cancelled) } else { Ok(()) }
    }
    pub async fn wait(&self) {
        while !self.token.is_cancelled() {
            self.wake.notified().await;
        }
    }
    pub fn pause(&self, on: bool) {
        self.paused.send_replace(on);
    }
    pub async fn take_turn<T: Send + 'static>(&self, line: impl Future<Output = T>) -> Res<()> {
        let turn = tokio::select! {
            turn = line => turn,
            () = self.wait() => return Err(Fault::Cancelled),
        };
        *self.turn.lock().unwrap() = Some(Box::new(turn));
        Ok(())
    }
    /// If paused, wait here until resumed. Only call this while nothing is under way on the phone,
    /// which is then free for everything else.
    pub async fn hold(&self, hub: &Hub, session: &Session, id: u64) -> Res<()> {
        let mut paused = self.paused.subscribe();
        if !*paused.borrow_and_update() {
            // It may have been paused when the phone went away, and resumed before it came back.
            let waiting = self.turn.lock().unwrap().is_none();
            if waiting {
                self.take_turn(hub.transfers.clone().wait(id)).await?;
            }
            return Ok(());
        }
        hub.send(json!({"type": "paused", "id": id}));
        while *paused.borrow_and_update() {
            self.turn.lock().unwrap().take();
            tokio::select! {
                _ = paused.changed() => {}
                () = self.wait() => return Err(Fault::Cancelled),
                () = sleep(Duration::from_secs(1)) => {
                    if !hub.has(session) {
                        return Err(Fault::Mtp(Error::Disconnected));
                    }
                }
            }
            if !*paused.borrow() {
                self.take_turn(hub.transfers.clone().wait(id)).await?;
            }
        }
        hub.send(json!({"type": "resumed", "id": id}));
        Ok(())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum State {
    Connecting,
    Ready,
    /// Plugged in, but only charging.
    NeedsFileTransfer,
    /// Connected, but the phone is locked or hasn't been allowed yet.
    NeedsUnlock,
    /// Another app is using it.
    Busy,
    Failed,
}

pub struct Session {
    pub device: MtpDevice,
    alive: Mutex<Instant>,
    known: Mutex<HashMap<u64, Arc<Storage>>>,
    /// Held for reading by anything the user is waiting to see. Copies step aside for it.
    pub browsing: RwLock<()>,
    /// The pretend phone's cable has been pulled.
    #[cfg(feature = "virtual-device")]
    gone: std::sync::atomic::AtomicBool,
}

impl Session {
    pub fn new(device: MtpDevice) -> Self {
        Self {
            device,
            alive: Mutex::new(Instant::now()),
            known: Mutex::default(),
            browsing: RwLock::default(),
            #[cfg(feature = "virtual-device")]
            gone: Default::default(),
        }
    }
    pub fn touch(&self) {
        *self.alive.lock().unwrap() = Instant::now();
    }
    /// Wait for the phone, but give up once nothing at all has moved for `limit`.
    /// Activity from any other request counts, since they share one cable.
    pub async fn patient<T>(&self, limit: Duration, work: impl Future<Output = T>) -> Res<T> {
        #[cfg(feature = "virtual-device")]
        if self.gone.load(std::sync::atomic::Ordering::Relaxed) {
            return Err(Fault::Mtp(Error::Disconnected));
        }
        tokio::pin!(work);
        self.touch();
        loop {
            let idle = self.alive.lock().unwrap().elapsed();
            let Some(left) = limit.checked_sub(idle).filter(|d| !d.is_zero()) else {
                return Err(Fault::Stalled);
            };
            if let Ok(value) = timeout(left, &mut work).await {
                self.touch();
                return Ok(value);
            }
        }
    }
    pub async fn storage(&self, id: u64) -> Res<Arc<Storage>> {
        if let Some(known) = self.known.lock().unwrap().get(&id) {
            return Ok(known.clone());
        }
        let found = Arc::new(self.patient(STALL, self.device.storage(mtp_rs::mtp::StorageId(id))).await??);
        self.known.lock().unwrap().insert(id, found.clone());
        Ok(found)
    }
}

/// How long a copy waits for its phone to come back.
const PATIENCE: Duration = Duration::from_secs(600);

/// A copy's connection to its phone, which can be replaced while the copy is under way.
pub struct Link {
    pub key: String,
    serial: String,
    session: Option<Arc<Session>>,
    /// How far the copy had got when the phone last went away, and how often since without getting further.
    furthest: u64,
    tries: u32,
}

impl Link {
    pub fn new(key: &str, session: Arc<Session>) -> Self {
        let serial = session.device.device_info().serial_number.clone();
        Self { key: key.into(), serial, session: Some(session), furthest: 0, tries: 0 }
    }

    /// Don't keep this across `recover`: the phone can't be opened again until the old connection is gone.
    pub fn session(&self) -> Res<Arc<Session>> {
        self.session.clone().ok_or(Fault::Mtp(Error::Disconnected))
    }

    /// If the connection is what failed, wait for the phone and connect again. Every handle from
    /// before is worthless afterwards. Anything else, or failing again and again, is handed back.
    pub async fn recover(&mut self, hub: &Arc<Hub>, id: u64, fault: Fault, bytes: u64, cancel: &Cancel) -> Res<()> {
        if !fault.ends_session() {
            return Err(fault);
        }
        (self.furthest, self.tries) = if bytes > self.furthest { (bytes, 0) } else { (self.furthest, self.tries + 1) };
        if self.tries > 5 {
            return Err(fault);
        }
        let Some(lost) = self.session.take() else { return Err(fault) };
        hub.reconnect(&self.key, &lost);
        drop(lost);
        hub.send(json!({"type": "waiting", "id": id}));
        let until = Instant::now() + PATIENCE;
        while Instant::now() < until {
            if let Some((key, session)) = hub.find(&self.serial, &self.key) {
                (self.key, self.session) = (key, Some(session));
                hub.send(json!({"type": "back", "id": id}));
                return Ok(());
            }
            tokio::select! {
                () = sleep(Duration::from_millis(300)) => {}
                () = cancel.wait() => return Err(Fault::Cancelled),
            }
        }
        Err(fault)
    }
}

/// A healthy phone answers a greeting within milliseconds.
const ANSWER: Duration = Duration::from_secs(6);
/// Resetting can leave an Android phone needing to be replugged, so it comes after this many tries.
const LAST_RESORT: u32 = 3;

async fn open(location: u64, failures: u32) -> Result<Result<MtpDevice, Error>, tokio::time::error::Elapsed> {
    if failures > 0 {
        // It was stuck a moment ago. Greet it with a short limit first, and end that politely.
        match timeout(ANSWER * 3, MtpDevice::builder().timeout(ANSWER).open_by_location(location)).await? {
            Ok(device) => {
                let _ = timeout(ANSWER, device.close()).await;
                sleep(Duration::from_millis(300)).await;
            }
            Err(e) => return Ok(Err(e)),
        }
    }
    timeout(ANSWER + Duration::from_secs(2), MtpDevice::open_by_location(location)).await
}

/// The USB name is usually the one on the box ("realme 12 Pro+ 5G"), while the MTP model is often
/// a code ("RMX3840"). Some makers put a placeholder in the USB name instead.
fn friendly_name(usb: &str, model: &str) -> String {
    let (usb, model) = (usb.trim(), model.trim());
    let lower = usb.to_lowercase();
    let placeholder = usb.is_empty() || ["android", "mtp", "gadget", "composite"].iter().any(|w| lower.contains(w));
    if placeholder && !model.is_empty() { model.into() } else { usb.into() }
}

struct Phone {
    seen: Seen,
    name: String,
    state: State,
    detail: Option<String>,
    storages: Value,
    session: Option<Arc<Session>>,
    connecting: Option<JoinHandle<()>>,
}

pub struct Hub {
    out: UnboundedSender<Value>,
    phones: Mutex<BTreeMap<String, Phone>>,
    pub transfers: Arc<Line>,
    /// A few thumbnails at a time, so ones scrolled past can still be dropped.
    pub thumbs: Arc<Semaphore>,
}

impl Hub {
    pub fn new(out: UnboundedSender<Value>) -> Arc<Self> {
        Arc::new(Self { out, phones: Mutex::default(), transfers: Arc::default(), thumbs: Arc::new(Semaphore::new(2)) })
    }

    pub fn send(&self, value: Value) {
        let _ = self.out.send(value);
    }

    fn announce(&self) {
        let list: Vec<Value> = self
            .phones
            .lock()
            .unwrap()
            .iter()
            .map(|(key, p)| {
                json!({"id": key, "name": p.name, "state": p.state, "detail": p.detail,
                       "photos_only": p.seen.photos_only, "storages": p.storages})
            })
            .collect();
        self.send(json!({"type": "devices", "devices": list}));
    }

    pub async fn watch(self: Arc<Self>) {
        self.announce();
        loop {
            if let Ok(seen) = tokio::task::spawn_blocking(usb::scan).await {
                self.update(seen);
            }
            sleep(Duration::from_millis(1500)).await;
        }
    }

    pub fn update(self: &Arc<Self>, now: Vec<Seen>) {
        let mut changed = false;
        let mut arrived = Vec::new();
        {
            let mut phones = self.phones.lock().unwrap();
            // Compare identity, not every detail: descriptors can read differently between scans.
            phones.retain(|key, p| {
                let still = now
                    .iter()
                    .any(|s| s.key == *key && s.product == p.seen.product && s.location == p.seen.location);
                if !still {
                    changed = true;
                    if let Some(task) = &p.connecting {
                        task.abort();
                    }
                }
                still
            });
            for seen in now {
                if phones.contains_key(&seen.key) {
                    continue;
                }
                changed = true;
                let sharing = seen.location.is_some();
                if sharing {
                    arrived.push(seen.key.clone());
                }
                let state = if sharing { State::Connecting } else { State::NeedsFileTransfer };
                phones.insert(
                    seen.key.clone(),
                    Phone {
                        name: seen.name.clone(),
                        seen,
                        state,
                        detail: None,
                        storages: json!([]),
                        session: None,
                        connecting: None,
                    },
                );
            }
        }
        if changed {
            self.announce();
        }
        for key in arrived {
            self.connect(&key, Duration::ZERO);
        }
    }

    fn connect(self: &Arc<Self>, key: &str, delay: Duration) {
        let mut phones = self.phones.lock().unwrap();
        let Some(phone) = phones.get_mut(key) else { return };
        let Some(location) = phone.seen.location else { return };
        let (hub, id, vendor) = (self.clone(), key.to_string(), phone.seen.vendor);
        let task = tokio::spawn(async move {
            sleep(delay).await;
            hub.keep_trying(&id, location, vendor).await;
        });
        if let Some(old) = phone.connecting.replace(task) {
            old.abort();
        }
    }

    async fn keep_trying(&self, key: &str, location: u64, vendor: u16) {
        let (mut failures, mut blocked) = (0u32, 0u32);
        loop {
            let pause = match open(location, failures).await {
                Ok(Ok(device)) => {
                    if self.wait_until_unlocked(key, device).await {
                        return;
                    }
                    failures += 1;
                    2
                }
                Ok(Err(Error::ExclusiveAccess)) => {
                    blocked += 1;
                    let holder = tokio::task::spawn_blocking(move || {
                        let holder = usb::holder(vendor);
                        // Unknown holder: the camera helper is by far the likeliest.
                        if holder.as_ref().is_none_or(|(_, name)| name.contains("ptpcamera")) {
                            usb::release_from_camera_helper();
                        }
                        holder
                    })
                    .await
                    .unwrap_or_default();
                    // An earlier copy of this program may still be saying goodbye to the phone.
                    let ours = holder.as_ref().is_some_and(|(_, name)| name.contains("mtp-engine"));
                    if blocked > if ours { 80 } else { 8 } {
                        self.set(key, State::Busy, holder.map(|(_, name)| name));
                        3
                    } else {
                        // Quickly, to get in before macOS starts the helper again.
                        sleep(Duration::from_millis(150)).await;
                        0
                    }
                }
                other => {
                    failures += 1;
                    if failures == LAST_RESORT {
                        // Gentle retries have failed, so there is nothing left to lose.
                        let reset = MtpDevice::builder().timeout(ANSWER).reset_by_location(location);
                        let _ = timeout(ANSWER * 2, reset).await;
                    }
                    if failures >= 2 {
                        let why = match other {
                            Ok(Err(e)) => Fault::from(e),
                            _ => Fault::Stalled,
                        };
                        self.set(key, State::Failed, Some(why.text()));
                    }
                    // Quiet gaps let a stuck phone recover.
                    3
                }
            };
            sleep(Duration::from_secs(pause)).await;
        }
    }

    /// A locked phone connects but shows no storage. Wait here until it does.
    async fn wait_until_unlocked(&self, key: &str, device: MtpDevice) -> bool {
        let session = Arc::new(Session::new(device));
        loop {
            match self.storages(&session).await {
                Ok(list) if list.as_array().is_some_and(|l| !l.is_empty()) => {
                    let info = session.device.device_info();
                    let mut phones = self.phones.lock().unwrap();
                    let Some(phone) = phones.get_mut(key) else { return true };
                    phone.name = friendly_name(&phone.seen.name, &info.model);
                    phone.state = State::Ready;
                    phone.detail = None;
                    phone.storages = list;
                    phone.session = Some(session);
                    drop(phones);
                    self.announce();
                    return true;
                }
                Ok(_) | Err(Fault::Mtp(Error::AccessDenied | Error::Busy)) => {
                    self.set(key, State::NeedsUnlock, None);
                    sleep(Duration::from_millis(1500)).await;
                }
                Err(_) => return false,
            }
        }
    }

    async fn storages(&self, session: &Session) -> Res<Value> {
        let list = session.patient(Duration::from_secs(20), session.device.storages()).await??;
        Ok(list
            .iter()
            .map(|s| {
                let i = s.info();
                json!({"id": s.id().0, "name": i.description, "total": i.total_capacity.min(i64::MAX as u64),
                       "free": i.free_space.min(i64::MAX as u64), "writable": i.is_writable})
            })
            .collect())
    }

    /// End every connection properly. A phone left mid-conversation may not answer next time.
    pub async fn say_goodbye(&self) {
        let phones = std::mem::take(&mut *self.phones.lock().unwrap());
        for phone in phones.into_values() {
            if let Some(task) = phone.connecting {
                task.abort();
            }
            if let Some(session) = phone.session.and_then(Arc::into_inner) {
                let _ = timeout(Duration::from_secs(5), session.device.close()).await;
            }
        }
    }

    pub async fn refresh_space(&self, key: &str) {
        let Ok(session) = self.session(key) else { return };
        if let Ok(list) = self.storages(&session).await {
            if let Some(phone) = self.phones.lock().unwrap().get_mut(key) {
                phone.storages = list;
            }
            self.announce();
        }
    }

    fn set(&self, key: &str, state: State, detail: Option<String>) {
        {
            let mut phones = self.phones.lock().unwrap();
            let Some(phone) = phones.get_mut(key) else { return };
            if phone.state == state && phone.detail == detail {
                return;
            }
            phone.state = state;
            phone.detail = detail;
        }
        self.announce();
    }

    pub fn session(&self, key: &str) -> Res<Arc<Session>> {
        self.phones
            .lock()
            .unwrap()
            .get(key)
            .and_then(|p| p.session.clone())
            .ok_or(Fault::Mtp(Error::Disconnected))
    }

    /// The phone with this serial number, wherever it's plugged in now. Without a number, only the same
    /// port will do.
    fn find(&self, serial: &str, key: &str) -> Option<(String, Arc<Session>)> {
        self.phones.lock().unwrap().iter().find_map(|(at, p)| {
            let session = p.session.as_ref()?;
            let theirs = &session.device.device_info().serial_number;
            let same = if serial.is_empty() { theirs.is_empty() && at == key } else { theirs == serial };
            same.then(|| (at.clone(), session.clone()))
        })
    }

    /// Pull the pretend phone's cable.
    #[cfg(feature = "virtual-device")]
    pub fn unplug(&self) {
        for phone in self.phones.lock().unwrap().values() {
            if let Some(session) = &phone.session {
                session.gone.store(true, std::sync::atomic::Ordering::Relaxed);
            }
        }
    }

    /// Whether this connection is still the one in use.
    fn has(&self, session: &Session) -> bool {
        let phones = self.phones.lock().unwrap();
        phones.values().any(|p| p.session.as_deref().is_some_and(|s| std::ptr::eq(s, session)))
    }

    /// Drop a dead connection and open a new one, if the phone is still plugged in.
    pub fn reconnect(self: &Arc<Self>, key: &str, dead: &Arc<Session>) {
        {
            let mut phones = self.phones.lock().unwrap();
            let Some(phone) = phones.get_mut(key) else { return };
            if !phone.session.as_ref().is_some_and(|s| Arc::ptr_eq(s, dead)) {
                return;
            }
            phone.session = None;
            phone.state = State::Connecting;
            phone.detail = None;
        }
        self.announce();
        self.connect(key, Duration::from_secs(2));
    }
}

#[cfg(all(test, feature = "virtual-device"))]
mod tests {
    use super::*;
    use mtp_rs::virtual_device::{VirtualDeviceConfig, VirtualStorageConfig};

    async fn session(dir: &std::path::Path) -> Session {
        let storages = vec![VirtualStorageConfig {
            description: "Internal".into(),
            capacity: 1 << 30,
            backing_dir: dir.into(),
            read_only: false,
        }];
        let config = VirtualDeviceConfig { storages, watch_backing_dirs: false, ..Default::default() };
        Session::new(MtpDevice::builder().open_virtual(config).await.unwrap())
    }

    #[tokio::test(start_paused = true)]
    async fn a_stuck_phone_is_given_up_on() {
        let dir = tempfile::tempdir().unwrap();
        let s = session(dir.path()).await;
        let start = Instant::now();
        let result = s.patient(STALL, std::future::pending::<()>()).await;
        assert!(matches!(result, Err(Fault::Stalled)));
        assert!(start.elapsed() < STALL + Duration::from_secs(2));
    }

    #[tokio::test(start_paused = true)]
    async fn a_slow_but_moving_phone_is_not() {
        let dir = tempfile::tempdir().unwrap();
        let s = session(dir.path()).await;
        let work = async {
            for _ in 0..10 {
                sleep(STALL / 2).await;
                s.touch();
            }
        };
        assert!(s.patient(STALL, work).await.is_ok());
    }

    #[tokio::test]
    async fn the_line_can_be_reordered_and_left() {
        let line = Arc::new(Line::default());
        let first = line.clone().wait(1).await;
        let (tx, mut went) = tokio::sync::mpsc::unbounded_channel();
        let mut waiting = Vec::new();
        for id in 2..=5 {
            let (line, tx) = (line.clone(), tx.clone());
            waiting.push(tokio::spawn(async move {
                let _turn = line.wait(id).await;
                let _ = tx.send(id);
            }));
            tokio::task::yield_now().await;
        }
        drop(tx);
        line.front(4);
        line.front(99);
        waiting[1].abort();
        let _ = (&mut waiting[1]).await;
        assert!(!line.is_free() && went.try_recv().is_err(), "nobody goes before the first is done");
        drop(first);
        let mut order = Vec::new();
        while let Some(id) = went.recv().await {
            order.push(id);
        }
        assert_eq!(order, [4, 2, 5]);
        assert!(line.is_free());
    }

    #[test]
    fn phones_go_by_the_name_people_know() {
        assert_eq!(friendly_name("realme 12 Pro+ 5G", "RMX3840"), "realme 12 Pro+ 5G");
        assert_eq!(friendly_name("SAMSUNG_Android", "Galaxy S23"), "Galaxy S23");
        assert_eq!(friendly_name("", "Pixel 9"), "Pixel 9");
    }

    #[tokio::test]
    async fn phones_that_only_charge_are_shown_then_replaced() {
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        let hub = Hub::new(tx);
        let phone = |product, location| Seen {
            key: "k".into(),
            location,
            vendor: 0x18d1,
            product,
            name: "Pixel".into(),
            photos_only: false,
        };
        hub.update(vec![phone(1, None)]);
        assert_eq!(rx.recv().await.unwrap()["devices"][0]["state"], "needs_file_transfer");
        hub.update(vec![phone(1, None)]);
        assert!(rx.try_recv().is_err(), "nothing changed, so nothing is announced");
        // Turning on File Transfer changes the product ID.
        hub.update(vec![phone(2, Some(u64::MAX))]);
        assert_eq!(rx.recv().await.unwrap()["devices"][0]["state"], "connecting");
        hub.update(vec![]);
        assert_eq!(rx.recv().await.unwrap()["devices"], json!([]));
    }
}
