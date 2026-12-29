//! Listing, copying both ways, and the small edits.
use crate::hub::{Cancel, Fault, Hub, Res, STALL, Session};
use crate::{clock, names};
use bytes::Bytes;
use mtp_rs::mtp::{
    ByteRange, DownloadPacing, Error, ListingItem, NewObjectInfo, ObjectHandle, ObjectInfo, Storage,
    UploadError, UploadPacing,
};
use serde_json::{Value, json};
use std::collections::{HashMap, HashSet, VecDeque};
use std::ffi::CString;
use std::future::Future;
use std::ops::ControlFlow;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Mutex;
use std::time::{Duration, Instant, UNIX_EPOCH};
use tokio::io::{AsyncReadExt, AsyncSeekExt, AsyncWriteExt};

/// The phone answers an upload only once it has stored the file, which a slow card can drag out.
const STORING: Duration = Duration::from_secs(180);
/// Files below this are sent in one piece, which lets phones keep their original date. Bigger
/// ones go in short bursts, so browsing still works meanwhile and they can be paused.
const ONE_PIECE: u64 = 64 << 20;
/// How long a copy may hold the phone before anything else gets a turn.
const BURST: Duration = Duration::from_millis(500);

#[cfg(not(feature = "virtual-device"))]
fn download_pacing() -> DownloadPacing {
    DownloadPacing::MaxCancelDelay(BURST)
}
#[cfg(not(feature = "virtual-device"))]
fn upload_pacing() -> UploadPacing {
    UploadPacing::MaxWindowTime(BURST)
}

// The pretend phone runs at memory speed, where half a second is over a gigabyte. Use the burst
// a real phone at about 30 MB/s would get, so tests see realistic turns.
#[cfg(feature = "virtual-device")]
fn download_pacing() -> DownloadPacing {
    DownloadPacing::FixedWindow((BURST.as_millis() as u32) * 32_000)
}
#[cfg(feature = "virtual-device")]
fn upload_pacing() -> UploadPacing {
    UploadPacing::FixedWindow(16 << 20)
}

fn handle(id: Option<u64>) -> Option<ObjectHandle> {
    id.map(ObjectHandle)
}

fn item(o: &ObjectInfo) -> Value {
    json!({"id": o.handle.0, "name": o.filename, "folder": o.is_folder(), "size": o.size.min(i64::MAX as u64),
           "modified": o.modified.as_ref().or(o.created.as_ref()).and_then(clock::to_unix)})
}

/// Every object in a folder, plus how many the phone refused to describe.
async fn children(
    session: &Session,
    storage: &Storage,
    parent: Option<ObjectHandle>,
    cancel: &Cancel,
    mut each: impl FnMut(ObjectInfo, usize),
) -> Res<usize> {
    let mut listing =
        session.patient(STALL, storage.list_objects_stream_with_cancel(parent, Some(&cancel.token))).await??;
    let (total, mut skipped) = (listing.total(), 0);
    // Cancelling is left to the listing itself, which knows when it can stop without upsetting the phone.
    while let Some(next) = session.patient(STALL, listing.next()).await? {
        match next? {
            ListingItem::Object(o) => each(o, total),
            ListingItem::Skipped(_) => skipped += 1,
        }
    }
    Ok(skipped)
}

pub async fn list(
    hub: &Hub,
    session: &Session,
    id: u64,
    storage: u64,
    parent: Option<u64>,
    cancel: &Cancel,
) -> Res<Value> {
    let storage = session.storage(storage).await?;
    let mut batch = Vec::new();
    let mut last = Instant::now();
    let skipped = children(session, &storage, handle(parent), cancel, |o, total| {
        batch.push(item(&o));
        if batch.len() >= 500 || last.elapsed() > Duration::from_millis(120) {
            hub.send(json!({"type": "items", "id": id, "items": std::mem::take(&mut batch), "total": total}));
            last = Instant::now();
        }
    })
    .await?;
    hub.send(json!({"type": "items", "id": id, "items": batch}));
    Ok(json!({"skipped": skipped}))
}

/// The folder at a path such as DCIM/Camera, if the phone has it.
async fn find_folder(session: &Session, storage: &Storage, path: &str, cancel: &Cancel) -> Res<Option<ObjectHandle>> {
    let mut at = None;
    for part in path.split('/') {
        let mut next = None;
        children(session, storage, at, cancel, |o, _| {
            if o.is_folder() && o.filename.eq_ignore_ascii_case(part) {
                next = Some(o.handle);
            }
        })
        .await?;
        if next.is_none() {
            return Ok(None);
        }
        at = next;
    }
    Ok(at)
}

/// Phones are busy places: a file can vanish while its folder is being read, which spoils the
/// reading. Start that folder over, a few times. `None` means it never held still, and the caller
/// must say so rather than pretend the folder was empty.
macro_rules! steady {
    ($read:expr) => {{
        let mut found = None;
        for wait in [0, 50, 200, 600] {
            tokio::time::sleep(Duration::from_millis(wait)).await;
            match $read.await {
                Ok(value) => {
                    found = Some(value);
                    break;
                }
                Err(Fault::Mtp(Error::NotFound | Error::StaleHandle)) => {}
                Err(other) => return Err(other),
            }
        }
        found
    }};
}

/// Everything inside the folders where phones keep photos and videos, wherever they are nested.
/// Hidden folders are left out: they hold the phone's own thumbnails and deleted items. Folders the
/// person chose are read whole, with nothing left out.
pub async fn gather(
    hub: &Hub,
    session: &Session,
    id: u64,
    storage: u64,
    roots: &[String],
    whole: &[String],
    cancel: &Cancel,
) -> Res<Value> {
    let storage = session.storage(storage).await?;
    let (mut skipped, mut missed) = (0, false);
    let (mut visited, mut todo) = (HashSet::new(), Vec::new());
    // The last one is read first, with all that's in it. Whole folders come last here, so a folder
    // that is in both lists is read whole.
    for (root, all) in roots.iter().map(|r| (r, false)).chain(whole.iter().map(|r| (r, true))) {
        match steady!(find_folder(session, &storage, root, cancel)) {
            Some(Some(folder)) => todo.push((folder, root.clone(), all)),
            Some(None) => {}
            None => missed = true,
        }
    }
    while let Some((folder, path, all)) = todo.pop() {
        if !visited.insert(folder) {
            continue;
        }
        let read = steady!(async {
            if !all {
                return media_in(session, &storage, folder, &path, cancel).await;
            }
            let (items, folders, unread) = all_in(session, &storage, Some(folder), &path, cancel).await?;
            Ok((items.into_iter().filter(|i| i["folder"] == false).collect(), folders, unread))
        });
        let Some((items, folders, unread)) = read else {
            missed = true;
            continue;
        };
        skipped += unread;
        todo.extend(folders.into_iter().map(|(folder, path)| (folder, path, all)));
        if !items.is_empty() {
            hub.send(json!({"type": "items", "id": id, "items": items, "folder": path}));
        }
    }
    Ok(json!({"skipped": skipped, "missed": missed}))
}

/// The files in one folder, the folders in it with their paths, and how many items couldn't be read.
type Media = (Vec<Value>, Vec<(ObjectHandle, String)>, usize);

async fn media_in(session: &Session, storage: &Storage, folder: ObjectHandle, path: &str, cancel: &Cancel) -> Res<Media> {
    let (mut items, mut folders) = (Vec::new(), Vec::new());
    let skipped = children(session, storage, Some(folder), cancel, |o, _| {
        if o.filename.starts_with('.') {
            return;
        }
        if !o.is_folder() {
            items.push(item(&o));
        // Chat apps keep thousands of stickers, which nobody thinks of as photos.
        } else if !o.filename.to_lowercase().contains("sticker") {
            folders.push((o.handle, format!("{path}/{}", o.filename)));
        }
    })
    .await?;
    Ok((items, folders, skipped))
}

/// Everything on the phone, folder by folder from the top. It can take a while, so it steps aside for
/// whatever else the phone is asked to do.
pub async fn walk(hub: &Hub, session: &Session, id: u64, storage: u64, cancel: &Cancel) -> Res<Value> {
    let storage = session.storage(storage).await?;
    let (mut visited, mut todo) = (HashSet::new(), VecDeque::from([(None, String::new())]));
    while let Some((folder, path)) = todo.pop_front() {
        step_aside(hub, session, cancel).await?;
        if folder.is_some_and(|f| !visited.insert(f)) {
            continue;
        }
        let found: Res<_> = async { Ok(steady!(all_in(session, &storage, folder, &path, cancel))) }.await;
        // Say which folders couldn't be read, so nobody trusts their size.
        let (items, folders, missed) = match found {
            Ok(Some((items, folders, unread))) => (items, folders, unread > 0),
            Err(e) if e.ends_batch() => return Err(e),
            Ok(None) | Err(_) => (vec![], vec![], true),
        };
        todo.extend(folders.into_iter().map(|(folder, path)| (Some(folder), path)));
        hub.send(json!({"type": "items", "id": id, "items": items, "folder": path,
                        "parent": folder.map(|f| f.0), "missed": missed}));
    }
    Ok(json!({}))
}

/// Wait until nobody is copying or waiting to see something.
async fn step_aside(hub: &Hub, session: &Session, cancel: &Cancel) -> Res<()> {
    loop {
        tokio::select! {
            turn = session.browsing.write() => drop(turn),
            () = cancel.wait() => return Err(Fault::Cancelled),
        }
        if hub.transfers.available_permits() > 0 {
            return Ok(());
        }
        tokio::select! {
            () = tokio::time::sleep(Duration::from_millis(200)) => {}
            () = cancel.wait() => return Err(Fault::Cancelled),
        }
    }
}

async fn all_in(session: &Session, storage: &Storage, folder: Option<ObjectHandle>, path: &str, cancel: &Cancel) -> Res<Media> {
    let (mut items, mut folders) = (Vec::new(), Vec::new());
    let skipped = children(session, storage, folder, cancel, |o, _| {
        items.push(item(&o));
        if o.is_folder() {
            let inside = if path.is_empty() { o.filename.clone() } else { format!("{path}/{}", o.filename) };
            folders.push((o.handle, inside));
        }
    })
    .await?;
    Ok((items, folders, skipped))
}

/// Without a thumbnail from the phone, a picture up to this size is read whole instead.
const SMALL_PICTURE: u64 = 8 << 20;

/// How much of a video's start to read. Enough for its first frame, even in 4K.
const OPENING: u64 = 3 << 20;

/// Just enough of a video to show its first frame: the start, and the index wherever it is. The
/// rest of the file is left as a hole, so nothing is read or stored for it.
async fn opening(session: &Session, storage: &Storage, from: ObjectHandle, size: u64, dest: &Path) -> Res<()> {
    let read = async |at: u64, len: u64| -> Res<Vec<u8>> {
        let mut got = Vec::new();
        while (got.len() as u64) < len {
            let part = session.patient(STALL, storage.read_range(from, at + got.len() as u64, (len - got.len() as u64) as u32));
            let part = part.await??;
            if part.is_empty() {
                break;
            }
            got.extend(part);
        }
        Ok(got)
    };
    let mut out = tokio::fs::File::create(dest).await?;
    let start = read(0, size.min(OPENING)).await?;
    out.write_all(&start).await?;
    let mut at = 0;
    // Walk the file's top-level boxes to the index ("moov").
    for _ in 0..32 {
        let head = match start.get(at as usize..at as usize + 16) {
            Some(head) => head.to_vec(),
            None if at + 16 <= size => read(at, 16).await?,
            None => break,
        };
        let Some((kind, len)) = mp4_box(&head, size - at) else { break };
        if kind == *b"moov" {
            if len <= SMALL_PICTURE * 2 && at + len > start.len() as u64 {
                out.seek(std::io::SeekFrom::Start(at)).await?;
                out.write_all(&read(at, len).await?).await?;
            }
            break;
        }
        at += len;
    }
    out.set_len(size).await?;
    out.flush().await?;
    Ok(())
}

/// The kind and full length of the box starting here.
fn mp4_box(head: &[u8], left: u64) -> Option<([u8; 4], u64)> {
    let kind = head.get(4..8)?.try_into().ok()?;
    let len = match u32::from_be_bytes(head.get(..4)?.try_into().ok()?) {
        0 => left,
        1 => u64::from_be_bytes(head.get(8..16)?.try_into().ok()?),
        n => n.into(),
    };
    (8..=left).contains(&len).then_some((kind, len))
}

#[cfg(test)]
mod tests {
    use super::mp4_box;

    #[test]
    fn reads_video_boxes_and_refuses_nonsense() {
        let mut head = [0u8; 16];
        head[..8].copy_from_slice(b"\0\0\0\x20ftyp");
        assert_eq!(mp4_box(&head, 100), Some((*b"ftyp", 32)));
        assert_eq!(mp4_box(&head, 10), None, "longer than the file");
        head[..8].copy_from_slice(b"\0\0\0\x01mdat");
        head[8..].copy_from_slice(&(5u64 << 30).to_be_bytes());
        assert_eq!(mp4_box(&head, 6 << 30), Some((*b"mdat", 5 << 30)));
        head[..4].copy_from_slice(&[0, 0, 0, 0]);
        assert_eq!(mp4_box(&head, 77), Some((*b"mdat", 77)));
        head[..4].copy_from_slice(&[0, 0, 0, 3]);
        assert_eq!(mp4_box(&head, 77), None, "would never move forward");
    }
}

pub async fn thumb(session: &Session, storage: u64, id: u64, dest: &Path) -> Res<Value> {
    let storage = session.storage(storage).await?;
    let from = ObjectHandle(id);
    let bytes = match session.patient(STALL, storage.thumbnail(from)).await? {
        Ok(bytes) if !bytes.is_empty() => {
            // Phones often send previews without saying which way up they go. The start of the
            // photo itself does say.
            let head = session.patient(STALL, storage.read_range(from, 0, 128 << 10)).await?.unwrap_or_default();
            tokio::fs::write(dest.with_added_extension("head"), head).await?;
            bytes
        }
        Err(e @ (Error::Disconnected | Error::DeviceReset | Error::Timeout)) => return Err(e.into()),
        _ => {
            let info = session.patient(STALL, storage.get_object_info(from)).await??;
            let name = info.filename.to_lowercase();
            if [".mp4", ".mov", ".m4v", ".3gp"].iter().any(|e| name.ends_with(e)) {
                opening(session, &storage, from, info.size, dest).await?;
                return Ok(json!({"video": true}));
            }
            if info.size > SMALL_PICTURE {
                return Err(Fault::Said("There is no preview.".into()));
            }
            session.patient(STALL, storage.download_to_vec(from)).await??
        }
    };
    tokio::fs::write(dest, bytes).await?;
    Ok(json!({}))
}

/// Progress for one request, sent at most ten times a second.
struct Meter<'a> {
    hub: &'a Hub,
    id: u64,
    total: u64,
    files: usize,
    state: Mutex<(u64, usize, String, Option<Instant>)>,
}

impl<'a> Meter<'a> {
    fn new(hub: &'a Hub, id: u64, total: u64, files: usize) -> Self {
        Self { hub, id, total, files, state: Mutex::new((0, 0, String::new(), None)) }
    }
    fn file(&self, index: usize, name: &str) {
        let bytes = {
            let mut s = self.state.lock().unwrap();
            s.1 = index;
            s.2 = name.into();
            s.3 = None;
            s.0
        };
        self.at(bytes);
    }
    fn at(&self, bytes: u64) {
        let mut s = self.state.lock().unwrap();
        s.0 = bytes;
        if s.3.is_some_and(|t| t.elapsed() < Duration::from_millis(100)) {
            return;
        }
        s.3 = Some(Instant::now());
        self.hub.send(json!({"type": "progress", "id": self.id, "bytes": bytes, "total": self.total,
                             "file": s.2, "index": s.1, "files": self.files}));
    }
}

/// `there` counts the files left out because they had been copied before.
fn outcome(paths: Vec<Value>, copied: usize, there: usize, skipped: usize, failed: Vec<Value>) -> Value {
    json!({"paths": paths, "copied": copied, "there": there, "skipped": skipped, "failed": failed})
}

// MARK: Phone to Mac

/// Something to copy, and the name to give it if the Mac side chose one.
#[derive(serde::Deserialize)]
pub struct Pick {
    id: u64,
    name: Option<String>,
    /// A folder inside the destination, such as 2026-12 or Documents/Work, made if needed.
    to: Option<String>,
    /// Sent for a file the Mac side already has the details of, which saves asking the phone again.
    known: Option<Known>,
}

#[derive(serde::Deserialize)]
pub struct Known {
    name: String,
    size: u64,
    modified: Option<i64>,
    /// The folder it is in, such as DCIM/Camera, to find it again if the phone has renumbered it.
    path: String,
}

/// Where a file is on the phone.
enum Place {
    Folder(Option<ObjectHandle>),
    Path(String),
}

struct Fetch {
    object: ObjectInfo,
    name: String,
    parent: Place,
    folder: PathBuf,
    /// Set when this file was asked for itself, rather than found inside a folder.
    pick: Option<u64>,
}

#[expect(clippy::too_many_arguments)]
pub async fn get(
    hub: &Hub,
    session: &Session,
    id: u64,
    storage: u64,
    picks: &[Pick],
    dest: &Path,
    skip: bool,
    cancel: &Cancel,
) -> Res<Value> {
    let storage = session.storage(storage).await?;
    let (mut files, mut paths, mut failed) = (Vec::new(), Vec::new(), Vec::new());
    let (mut skipped, mut visited) = (0, HashSet::new());

    // Look through folders first, so progress is honest from the start.
    for pick in picks {
        cancel.check()?;
        let dest = match &pick.to {
            Some(sub) => sub.split('/').fold(dest.to_path_buf(), |at, part| at.join(names::for_mac(part))),
            None => dest.into(),
        };
        std::fs::create_dir_all(&dest)?;
        if let Some(known) = &pick.known {
            let mut object = ObjectInfo::default();
            object.handle = ObjectHandle(pick.id);
            object.filename = known.name.clone();
            object.size = known.size;
            object.modified = known.modified.and_then(clock::from_unix);
            let name = pick.name.clone().unwrap_or_else(|| known.name.clone());
            files.push(Fetch { object, name, parent: Place::Path(known.path.clone()), folder: dest, pick: Some(pick.id) });
            continue;
        }
        let object = session.patient(STALL, storage.get_object_info(ObjectHandle(pick.id))).await??;
        let name = pick.name.clone().unwrap_or_else(|| object.filename.clone());
        if !object.is_folder() {
            let parent = Place::Folder(Some(object.parent).filter(|p| *p != ObjectHandle::ROOT));
            files.push(Fetch { object, name, parent, folder: dest, pick: Some(pick.id) });
            continue;
        }
        let root = if skip { reuse_folder(&dest, &name)? } else { make_folder(&dest, &name)? };
        paths.push(json!(root));
        let mut todo = vec![(object.handle, root)];
        while let Some((folder, at)) = todo.pop() {
            if !visited.insert(folder) {
                continue;
            }
            let mut inside = Vec::new();
            skipped += children(session, &storage, Some(folder), cancel, |o, _| inside.push(o)).await?;
            for object in inside {
                if object.is_folder() {
                    let sub = if skip { reuse_folder(&at, &object.filename)? } else { make_folder(&at, &object.filename)? };
                    todo.push((object.handle, sub));
                } else {
                    let name = object.filename.clone();
                    files.push(Fetch { object, name, parent: Place::Folder(Some(folder)), folder: at.clone(), pick: None });
                }
            }
        }
    }

    let asked = files.len();
    if skip {
        files.retain(|f| !is_there(&f.folder.join(names::for_mac(&f.name)), f.object.size));
    }
    let there = asked - files.len();

    let total = files.iter().map(|f| f.object.size).sum();
    let meter = Meter::new(hub, id, total, files.len());
    let (mut before, mut copied) = (0, 0);
    for (i, file) in files.iter().enumerate() {
        meter.file(i + 1, &file.object.filename);
        let mut result = fetch(session, &storage, file, file.object.handle, before, &meter, cancel).await;
        if matches!(result, Err(Fault::Mtp(Error::StaleHandle | Error::NotFound))) {
            // Android renumbers files when it rescans. Find the file again by name, once.
            let parent = match &file.parent {
                Place::Folder(folder) => *folder,
                Place::Path(path) => find_folder(session, &storage, path, cancel).await?,
            };
            let mut again = None;
            children(session, &storage, parent, cancel, |o, _| {
                if o.filename == file.object.filename {
                    again = Some(o.handle);
                }
            })
            .await?;
            if let Some(found) = again {
                result = fetch(session, &storage, file, found, before, &meter, cancel).await;
            }
        }
        match result {
            Ok(path) => {
                copied += 1;
                if let Some(pick) = file.pick {
                    hub.send(json!({"type": "saved", "id": id, "item": pick}));
                }
                if file.folder == dest {
                    paths.push(json!(path));
                }
            }
            Err(e) if e.ends_batch() => return Err(e),
            Err(e) => failed.push(json!({"name": file.object.filename, "why": e.text()})),
        }
        before += file.object.size;
    }
    meter.at(total);
    Ok(outcome(paths, copied, there, skipped, failed))
}

/// The same name and size is taken to be the same file. Dates can't tell: phones don't always keep them.
fn is_there(path: &Path, size: u64) -> bool {
    path.metadata().is_ok_and(|m| m.is_file() && m.len() == size)
}

fn reuse_folder(parent: &Path, name: &str) -> Res<PathBuf> {
    let path = parent.join(names::for_mac(name));
    if path.is_dir() { Ok(path) } else { make_folder(parent, name) }
}

fn make_folder(parent: &Path, name: &str) -> Res<PathBuf> {
    let name = names::for_mac(name);
    loop {
        let path = parent.join(names::unused(&name, |n| parent.join(n).symlink_metadata().is_ok()));
        match std::fs::create_dir(&path) {
            Ok(()) => return Ok(path),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(e) => return Err(e.into()),
        }
    }
}

/// Deletes an unfinished file unless it was completed.
struct Partial(PathBuf);
impl Drop for Partial {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.0);
    }
}

async fn fetch(
    session: &Session,
    storage: &Storage,
    file: &Fetch,
    from: ObjectHandle,
    before: u64,
    meter: &Meter<'_>,
    cancel: &Cancel,
) -> Res<PathBuf> {
    let mut download = session
        .patient(STALL, storage.download_with_pacing(from, ByteRange::Full, download_pacing()))
        .await??;
    let partial = Partial(file.folder.join(format!(".mtp-{}-{}.partial", std::process::id(), from.0)));
    let out = tokio::fs::OpenOptions::new().write(true).create(true).truncate(true).open(&partial.0).await?;
    let mut out = tokio::io::BufWriter::with_capacity(1 << 20, out);
    let mut got = 0u64;
    loop {
        if !download.holds_session() {
            cancel.hold(meter.hub, session, meter.id).await?;
            // Between bursts: let any folder being opened finish loading first.
            tokio::select! {
                turn = session.browsing.write() => drop(turn),
                () = cancel.wait() => return Err(Fault::Cancelled),
            }
        }
        let chunk = tokio::select! {
            chunk = session.patient(STALL, download.next_chunk()) => chunk?,
            () = cancel.wait() => {
                let _ = tokio::time::timeout(Duration::from_secs(5), download.cancel(Duration::from_millis(300))).await;
                return Err(Fault::Cancelled);
            }
        };
        let Some(chunk) = chunk else { break };
        let chunk = chunk?;
        out.write_all(&chunk).await?;
        got += chunk.len() as u64;
        meter.at(before + got);
    }
    out.flush().await?;
    if got != download.size() {
        return Err(Fault::Said(format!("Only {got} of {} bytes arrived.", download.size())));
    }
    let out = out.into_inner().into_std().await;
    if let Some(secs) = file.object.modified.as_ref().and_then(clock::to_unix).and_then(|s| u64::try_from(s).ok()) {
        let _ = out.set_modified(UNIX_EPOCH + Duration::from_secs(secs));
    }
    drop(out);
    Ok(place(&partial.0, &file.folder, &names::for_mac(&file.name))?)
}

/// Give the finished file its real name without ever replacing another one.
fn place(from: &Path, folder: &Path, name: &str) -> std::io::Result<PathBuf> {
    let c = |p: &Path| CString::new(p.as_os_str().as_bytes()).map_err(std::io::Error::other);
    loop {
        let to = folder.join(names::unused(name, |n| folder.join(n).symlink_metadata().is_ok()));
        let (a, b) = (c(from)?, c(&to)?);
        // SAFETY: both are valid C strings that outlive the call.
        if unsafe { libc::renamex_np(a.as_ptr(), b.as_ptr(), libc::RENAME_EXCL) } == 0 {
            return Ok(to);
        }
        let e = std::io::Error::last_os_error();
        match e.raw_os_error() {
            Some(libc::EEXIST) => continue,
            // Some external and network drives can't do an exclusive rename.
            Some(libc::ENOTSUP | libc::EINVAL) => return std::fs::rename(from, &to).map(|()| to),
            _ => return Err(e),
        }
    }
}

// MARK: Mac to phone

struct Push {
    path: PathBuf,
    name: String,
    size: u64,
    /// Index into the list of folders to create, or the drop target itself.
    folder: Option<usize>,
}

struct NewFolder {
    name: String,
    /// Index of the folder it goes in, or the drop target itself.
    inside: Option<usize>,
    /// Set when the phone has it already.
    known: Option<ObjectHandle>,
}

/// What a phone folder holds. Android ignores letter case, so names are compared that way. Names that
/// are only planned have no object yet.
type Names = HashMap<String, Option<ObjectInfo>>;

async fn names_in(session: &Session, storage: &Storage, folder: Option<ObjectHandle>, cancel: &Cancel) -> Res<Names> {
    let mut names = Names::new();
    children(session, storage, folder, cancel, |o, _| {
        names.insert(o.filename.to_lowercase(), Some(o));
    })
    .await?;
    Ok(names)
}

#[expect(clippy::too_many_arguments)]
pub async fn put(
    hub: &Hub,
    session: &Session,
    id: u64,
    storage: u64,
    parent: Option<u64>,
    paths: &[PathBuf],
    skip: bool,
    cancel: &Cancel,
) -> Res<Value> {
    let storage = session.storage(storage).await?;
    let (mut folders, mut files, mut failed) = (Vec::<NewFolder>::new(), Vec::new(), Vec::new());
    let mut used = vec![names_in(session, &storage, handle(parent), cancel).await?];
    let mut there = 0;
    let mut todo: Vec<(PathBuf, Option<usize>)> = paths.iter().rev().map(|p| (p.clone(), None)).collect();
    while let Some((path, folder)) = todo.pop() {
        cancel.check()?;
        let original = path.file_name().unwrap_or_default().to_string_lossy().into_owned();
        if names::is_mac_clutter(&original) {
            continue;
        }
        let meta = match std::fs::symlink_metadata(&path) {
            Ok(m) => m,
            Err(e) => {
                failed.push(json!({"name": original, "why": Fault::from(e).text()}));
                continue;
            }
        };
        if !meta.is_dir() && !meta.is_file() {
            failed.push(json!({"name": original, "why": "Aliases and special files can’t be copied."}));
            continue;
        }
        let here = &mut used[folder.map_or(0, |f| f + 1)];
        let name = names::for_phone(&original);
        let old = here.get(&name.to_lowercase()).and_then(Option::as_ref).filter(|_| skip);
        if meta.is_file() && old.is_some_and(|o| !o.is_folder() && o.size == meta.len()) {
            there += 1;
            continue;
        }
        let known = old.filter(|o| meta.is_dir() && o.is_folder()).map(|o| o.handle);
        let name = if known.is_some() { name } else { names::unused(&name, |n| here.contains_key(&n.to_lowercase())) };
        if known.is_none() {
            here.insert(name.to_lowercase(), None);
        }
        if meta.is_file() {
            files.push(Push { path, name, size: meta.len(), folder });
            continue;
        }
        folders.push(NewFolder { name, inside: folder, known });
        used.push(if known.is_some() { names_in(session, &storage, known, cancel).await? } else { Names::new() });
        let this = Some(folders.len() - 1);
        match std::fs::read_dir(&path) {
            Ok(entries) => todo.extend(entries.flatten().map(|e| (e.path(), this))),
            Err(e) => failed.push(json!({"name": original, "why": Fault::from(e).text()})),
        }
    }

    // A folder is always listed after the one containing it.
    let mut made: Vec<ObjectHandle> = Vec::new();
    for folder in &folders {
        cancel.check()?;
        let at = folder.inside.map(|f| made[f]).or(handle(parent));
        made.push(match folder.known {
            Some(known) => known,
            None => session.patient(STALL, storage.create_folder(at, &folder.name)).await??,
        });
    }

    let total = files.iter().map(|f| f.size).sum();
    let meter = Meter::new(hub, id, total, files.len());
    let (mut before, mut copied) = (0, 0);
    for (i, file) in files.iter().enumerate() {
        cancel.check()?;
        cancel.hold(hub, session, id).await?;
        meter.file(i + 1, &file.name);
        let at = file.folder.map(|f| made[f]).or(handle(parent));
        match send(session, &storage, at, file, before, &meter, cancel).await {
            Ok(()) => copied += 1,
            Err(e) if e.ends_batch() => return Err(e),
            Err(e) => failed.push(json!({"name": file.name, "why": e.text()})),
        }
        before += file.size;
    }
    meter.at(total);
    Ok(outcome(vec![], copied, there, 0, failed))
}

async fn send(
    session: &Session,
    storage: &Storage,
    parent: Option<ObjectHandle>,
    file: &Push,
    before: u64,
    meter: &Meter<'_>,
    cancel: &Cancel,
) -> Res<()> {
    let mut source = tokio::fs::File::open(&file.path).await?;
    let modified = source.metadata().await?.modified().ok();
    let mut info = NewObjectInfo::file(&file.name, file.size);
    if let Some(date) = modified
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .and_then(|d| clock::from_unix(d.as_secs() as i64))
    {
        info = info.with_modified(date);
    }
    let new = if file.size < ONE_PIECE {
        send_whole(session, storage, parent, info, source, file.size, before, meter, cancel).await?
    } else {
        send_in_bursts(session, storage, parent, info, &mut source, file.size, before, meter, cancel).await?
    };
    // Trust, but check: the phone must report the size that was sent.
    let mut stored = 0;
    for _ in 0..3 {
        stored = session.patient(STALL, storage.get_object_info(new)).await??.size;
        if stored == file.size {
            return Ok(());
        }
        tokio::time::sleep(Duration::from_millis(300)).await;
    }
    let _ = session.patient(STALL, storage.delete(new)).await;
    Err(Fault::Said(format!("Only {stored} of {} bytes were stored.", file.size)))
}

/// Remove what a failed upload left on the phone.
async fn undo(session: &Session, storage: &Storage, e: UploadError, cancel: &Cancel) -> Fault {
    if let Some(partial) = e.partial {
        let _ = session.patient(STALL, storage.delete(partial)).await;
    }
    if cancel.token.is_cancelled() { Fault::Cancelled } else { e.source.into() }
}

/// Wait for the phone to take something, but not for long once cancelled. Dropping it cleans up too.
async fn unless_cancelled<T>(session: &Session, cancel: &Cancel, work: impl Future<Output = T>) -> Res<T> {
    let mut work = pin!(session.patient(STORING, work));
    tokio::select! {
        done = &mut work => done,
        () = cancel.wait() => tokio::time::timeout(Duration::from_secs(8), &mut work).await.unwrap_or(Err(Fault::Cancelled)),
    }
}

/// Between bursts the phone is free, so that's when a copy can be paused or cancelled, and when
/// folders being opened get their turn.
#[expect(clippy::too_many_arguments)]
async fn send_in_bursts(
    session: &Session,
    storage: &Storage,
    parent: Option<ObjectHandle>,
    info: NewObjectInfo,
    source: &mut tokio::fs::File,
    size: u64,
    before: u64,
    meter: &Meter<'_>,
    cancel: &Cancel,
) -> Res<ObjectHandle> {
    let mut upload = match unless_cancelled(session, cancel, storage.start_upload(parent, info, upload_pacing())).await? {
        Ok(upload) => upload,
        Err(e) => return Err(undo(session, storage, e, cancel).await),
    };
    let mut sent = 0;
    let trouble = loop {
        if !upload.holds_session() {
            if let Err(e) = cancel.hold(meter.hub, session, meter.id).await {
                break e;
            }
            tokio::select! {
                turn = session.browsing.write() => drop(turn),
                () = cancel.wait() => break Fault::Cancelled,
            }
        }
        if cancel.token.is_cancelled() {
            break Fault::Cancelled;
        }
        // Bursts are whole megabytes, so pieces of this size end exactly where a burst does. A
        // piece crossing into the next burst would leave no moment to pause.
        // Never send more than was promised, even if the file is still growing.
        let mut buffer = vec![0; (size - sent).min(256 << 10) as usize];
        match source.read(&mut buffer).await {
            Ok(0) => break Fault::Said("The file changed while it was being copied.".into()),
            Ok(n) => buffer.truncate(n),
            Err(e) => break e.into(),
        }
        sent += buffer.len() as u64;
        match unless_cancelled(session, cancel, upload.write_chunk(Bytes::from(buffer))).await? {
            Ok(()) => meter.at(before + sent),
            Err(e) => return Err(undo(session, storage, e, cancel).await),
        }
        if sent == size {
            return match unless_cancelled(session, cancel, upload.finish()).await? {
                Ok(new) => Ok(new),
                Err(e) => Err(undo(session, storage, e, cancel).await),
            };
        }
    };
    if !trouble.ends_session()
        && let Ok(Some(partial)) = session.patient(STALL, upload.cancel()).await
    {
        let _ = session.patient(STALL, storage.delete(partial)).await;
    }
    Err(trouble)
}

/// Small files go in one piece, which lets phones keep their original date.
#[expect(clippy::too_many_arguments)]
async fn send_whole(
    session: &Session,
    storage: &Storage,
    parent: Option<ObjectHandle>,
    info: NewObjectInfo,
    source: tokio::fs::File,
    size: u64,
    before: u64,
    meter: &Meter<'_>,
    cancel: &Cancel,
) -> Res<ObjectHandle> {
    // Never send more than was promised, even if the file is still growing.
    let data = Box::pin(futures::stream::try_unfold(source.take(size), |mut source| async move {
        let mut buffer = vec![0; 256 << 10];
        let n = source.read(&mut buffer).await?;
        buffer.truncate(n);
        Ok::<_, std::io::Error>((n > 0).then(|| (Bytes::from(buffer), source)))
    }));
    let work = storage.upload_with_pacing(parent, info, data, UploadPacing::HeldOpen, |p| {
        session.touch();
        meter.at(before + p.bytes_transferred);
        if cancel.token.is_cancelled() { ControlFlow::Break(()) } else { ControlFlow::Continue(()) }
    });
    match unless_cancelled(session, cancel, work).await? {
        Ok(new) => Ok(new),
        Err(e) => Err(undo(session, storage, e, cancel).await),
    }
}

// MARK: Edits

pub async fn make_dir(
    session: &Session,
    storage: u64,
    parent: Option<u64>,
    name: &str,
    cancel: &Cancel,
) -> Res<Value> {
    let storage = session.storage(storage).await?;
    let mut taken = HashSet::new();
    children(session, &storage, handle(parent), cancel, |o, _| {
        taken.insert(o.filename.to_lowercase());
    })
    .await?;
    let name = names::unused(&names::for_phone(name), |n| taken.contains(&n.to_lowercase()));
    let new = session.patient(STALL, storage.create_folder(handle(parent), &name)).await??;
    Ok(json!({"item": new.0, "name": name}))
}

pub async fn rename(
    session: &Session,
    storage: u64,
    parent: Option<u64>,
    id: u64,
    name: &str,
    cancel: &Cancel,
) -> Res<Value> {
    if !session.device.supports_rename() {
        return Err(Fault::Mtp(Error::Unsupported));
    }
    let storage = session.storage(storage).await?;
    let name = names::for_phone(name);
    let mut clash = false;
    children(session, &storage, handle(parent), cancel, |o, _| {
        clash |= o.handle.0 != id && o.filename.to_lowercase() == name.to_lowercase();
    })
    .await?;
    if clash {
        return Err(Fault::Said(format!("“{name}” is already used in this folder.")));
    }
    session.patient(STALL, storage.rename(ObjectHandle(id), &name)).await??;
    Ok(json!({"name": name}))
}

pub async fn delete(session: &Session, storage: u64, ids: &[u64], cancel: &Cancel) -> Res<Value> {
    let storage = session.storage(storage).await?;
    let mut failed = Vec::new();
    for &id in ids {
        cancel.check()?;
        match session.patient(STORING, storage.delete(ObjectHandle(id))).await? {
            Ok(()) | Err(Error::NotFound | Error::StaleHandle) => {}
            Err(e) => {
                let e = Fault::from(e);
                if e.ends_batch() {
                    return Err(e);
                }
                failed.push(json!({"name": "", "why": e.text()}));
            }
        }
    }
    Ok(json!({"failed": failed}))
}
