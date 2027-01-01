//! Talks to Android phones over USB on behalf of the Mac app.
//! Reads one JSON request per line on stdin and writes JSON events on stdout.
//! `mtp-engine check` prints a plain-language diagnosis instead.
mod clock;
mod files;
mod hub;
mod names;
mod usb;

use hub::{Cancel, Hub, Link, Res};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};

#[derive(Deserialize)]
struct Request {
    id: u64,
    device: String,
    #[serde(flatten)]
    what: What,
}

#[derive(Deserialize)]
#[serde(tag = "cmd", rename_all = "snake_case")]
enum What {
    List { storage: u64, parent: Option<u64> },
    /// Photos and videos in `roots`, and everything in `whole`, hidden folders included.
    Gather { storage: u64, roots: Vec<String>, #[serde(default)] whole: Vec<String> },
    /// Read the whole phone, for searching and folder sizes.
    Walk { storage: u64 },
    Thumb { storage: u64, item: u64, dest: PathBuf },
    /// `skip` leaves out files that are already there, and fills folders instead of making second ones.
    /// `remove` moves them: each file is deleted from the phone once it is safely on the Mac.
    Get {
        storage: u64,
        items: Vec<files::Pick>,
        dest: PathBuf,
        #[serde(default)]
        skip: bool,
        #[serde(default)]
        remove: bool,
    },
    /// `into` is the path of the folder to put them in, for when its number isn't known.
    Put {
        storage: u64,
        parent: Option<u64>,
        into: Option<String>,
        paths: Vec<PathBuf>,
        #[serde(default)]
        skip: bool,
    },
    Mkdir { storage: u64, parent: Option<u64>, name: String },
    Rename { storage: u64, parent: Option<u64>, item: u64, name: String },
    RenameAll { storage: u64, items: Vec<files::NewName> },
    Delete { storage: u64, items: Vec<u64> },
}

#[derive(Deserialize)]
struct Control {
    cancel: Option<u64>,
    pause: Option<u64>,
    resume: Option<u64>,
    /// A waiting copy that should go before the others.
    front: Option<u64>,
}

async fn run(hub: &Arc<Hub>, req: &Request, cancel: &Cancel) -> Res<Value> {
    let copying = matches!(req.what, What::Get { .. } | What::Put { .. });
    // Its handles belong to the connection the phone has now, which may be gone by the time it's this copy's turn.
    let asked = if copying { Some(Arc::downgrade(&hub.session(&req.device)?)) } else { None };
    match req.what {
        What::Get { .. } | What::Put { .. } => cancel.take_turn(hub.transfers.clone().wait(req.id)).await?,
        What::Thumb { .. } => cancel.take_turn(hub.thumbs.clone().acquire_owned()).await?,
        _ => {}
    }
    cancel.check()?;
    let session = hub.session(&req.device)?;
    if let Some(asked) = asked {
        if !std::ptr::eq(asked.as_ptr(), &*session) {
            return Err(hub::Fault::Mtp(mtp_rs::mtp::Error::Disconnected));
        }
        let mut link = Link::new(&req.device, session);
        let result = match &req.what {
            What::Get { storage, items, dest, skip, remove } => {
                files::get(hub, &mut link, req.id, *storage, items, dest, *skip, *remove, cancel).await
            }
            What::Put { storage, parent, into, paths, skip } => {
                files::put(hub, &mut link, req.id, *storage, *parent, into.as_deref(), paths, *skip, cancel).await
            }
            _ => unreachable!("only copies get here"),
        };
        match (&result, link.session()) {
            (Err(e), Ok(session)) if e.ends_session() => hub.reconnect(&link.key, &session),
            _ if matches!(req.what, What::Put { .. } | What::Get { remove: true, .. }) => hub.refresh_space(&link.key).await,
            _ => {}
        }
        return result;
    }
    let s = &*session;
    let browsing = if matches!(req.what, What::Walk { .. }) { None } else { Some(s.browsing.read().await) };
    let result = match &req.what {
        What::List { storage, parent } => files::list(hub, s, req.id, *storage, *parent, cancel).await,
        What::Gather { storage, roots, whole } => files::gather(hub, s, req.id, *storage, roots, whole, cancel).await,
        What::Walk { storage } => files::walk(hub, s, req.id, *storage, cancel).await,
        What::Thumb { storage, item, dest } => files::thumb(s, *storage, *item, dest).await,
        What::Get { .. } | What::Put { .. } => unreachable!("copies are done by now"),
        What::Mkdir { storage, parent, name } => files::make_dir(s, *storage, *parent, name, cancel).await,
        What::Rename { storage, parent, item, name } => {
            files::rename(s, *storage, *parent, *item, name, cancel).await
        }
        What::RenameAll { storage, items } => files::rename_all(hub, s, req.id, *storage, items, cancel).await,
        What::Delete { storage, items } => files::delete(s, *storage, items, cancel).await,
    };
    drop(browsing);
    match &result {
        Err(e) if e.ends_session() => hub.reconnect(&req.device, &session),
        _ if matches!(req.what, What::Delete { .. }) => hub.refresh_space(&req.device).await,
        _ => {}
    }
    result
}

type Running = Arc<Mutex<HashMap<u64, Arc<Cancel>>>>;

fn handle_line(hub: &Arc<Hub>, running: &Running, line: &str) {
    let control = serde_json::from_str(line);
    if let Ok(Control { front: Some(id), .. }) = control {
        return hub.transfers.front(id);
    }
    if let Ok(Control { cancel, pause, resume, .. }) = control
        && let Some(id) = cancel.or(pause).or(resume)
    {
        if let Some(job) = running.lock().unwrap().get(&id) {
            if cancel.is_some() { job.cancel() } else { job.pause(pause.is_some()) }
        }
        return;
    }
    let req: Request = match serde_json::from_str(line) {
        Ok(req) => req,
        Err(e) => return hub.send(json!({"type": "bad_request", "message": e.to_string()})),
    };
    let cancel = Arc::new(Cancel::default());
    running.lock().unwrap().insert(req.id, cancel.clone());
    let (hub, running) = (hub.clone(), running.clone());
    tokio::spawn(async move {
        let result = run(&hub, &req, &cancel).await;
        hub.send(match result {
            Ok(result) => json!({"type": "done", "id": req.id, "result": result}),
            Err(e) => json!({"type": "error", "id": req.id, "message": e.text(),
                             "cancelled": matches!(e, hub::Fault::Cancelled)}),
        });
        running.lock().unwrap().remove(&req.id);
    });
}

#[tokio::main]
async fn main() {
    #[cfg(feature = "virtual-device")]
    let plugged = pretend_phone(true);

    let (out, mut events) = tokio::sync::mpsc::unbounded_channel::<Value>();
    let hub = Hub::new(out);
    #[cfg(feature = "virtual-device")]
    pretend_cable(hub.clone(), plugged);
    let watching = tokio::spawn(hub.clone().watch());

    if std::env::args().nth(1).as_deref() == Some("check") {
        check(events).await;
        watching.abort();
        hub.say_goodbye().await;
        std::process::exit(0);
    }

    tokio::spawn(async move {
        let mut stdout = tokio::io::stdout();
        while let Some(event) = events.recv().await {
            let line = format!("{event}\n");
            if stdout.write_all(line.as_bytes()).await.is_err() || stdout.flush().await.is_err() {
                break;
            }
        }
    });

    // The app closing its end is the signal to quit.
    let running = Running::default();
    let mut lines = BufReader::new(tokio::io::stdin()).lines();
    while let Ok(Some(line)) = lines.next_line().await {
        handle_line(&hub, &running, &line);
    }
    let active: Vec<_> = running.lock().unwrap().values().cloned().collect();
    active.iter().for_each(|c| c.cancel());
    watching.abort();
    for _ in 0..200 {
        if running.lock().unwrap().is_empty() {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    hub.say_goodbye().await;
    std::process::exit(0);
}

async fn check(mut events: tokio::sync::mpsc::UnboundedReceiver<Value>) {
    println!("Looking for phones for 25 seconds. Plug yours in and unlock it.");
    let until = tokio::time::Instant::now() + std::time::Duration::from_secs(25);
    while let Ok(Some(event)) = tokio::time::timeout_at(until, events.recv()).await {
        for d in event["devices"].as_array().into_iter().flatten() {
            println!("  {} is {} {}", d["name"], d["state"], d["detail"].as_str().unwrap_or(""));
            for s in d["storages"].as_array().into_iter().flatten() {
                println!("    {}: {} of {} bytes free", s["name"], s["free"], s["total"]);
            }
        }
    }
    println!("Finished.");
}

#[cfg(feature = "virtual-device")]
const PRETEND_SERIAL: &str = "pretend-1";

/// A pretend phone whose files live in the folder named by MTP_PRETEND_PHONE.
#[cfg(feature = "virtual-device")]
fn pretend_phone(watch: bool) -> Option<u64> {
    use mtp_rs::virtual_device::{VirtualDeviceConfig, VirtualStorageConfig, register_virtual_device};
    let dir = std::env::var_os("MTP_PRETEND_PHONE")?;
    let phone = register_virtual_device(&VirtualDeviceConfig {
        manufacturer: "Google".into(),
        model: "Pixel 9 Pro".into(),
        serial: PRETEND_SERIAL.into(),
        storages: vec![VirtualStorageConfig {
            description: "Internal shared storage".into(),
            capacity: 128 << 30,
            backing_dir: dir.into(),
            read_only: false,
        }],
        undescribable_objects: std::env::var("MTP_PRETEND_UNREADABLE").into_iter().collect(),
        // Real phones send their own local time.
        utc_offset: clock::here(),
        // It notices changes in the folder a little late, and takes a file that was deleted and sent
        // again for one that's gone. A copy that goes on after a reconnection does just that.
        watch_backing_dirs: watch,
        ..Default::default()
    });
    Some(phone.location_id)
}

/// Tests pull the pretend phone's cable with SIGUSR1 and put it back with SIGUSR2.
#[cfg(feature = "virtual-device")]
fn pretend_cable(hub: Arc<Hub>, mut plugged: Option<u64>) {
    use tokio::signal::unix::{SignalKind, signal};
    let (Ok(mut out), Ok(mut back)) = (signal(SignalKind::user_defined1()), signal(SignalKind::user_defined2())) else { return };
    tokio::spawn(async move {
        loop {
            tokio::select! {
                _ = out.recv() => {
                    if let Some(at) = plugged.take() {
                        mtp_rs::virtual_device::unregister_virtual_device(at);
                        hub.unplug();
                    }
                }
                _ = back.recv() => if plugged.is_none() { plugged = pretend_phone(false) },
            }
        }
    });
}
