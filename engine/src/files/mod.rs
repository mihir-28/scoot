//! Listing, copying both ways, and the small edits.
mod edit;
mod get;
mod list;
mod put;
mod thumb;

pub use edit::{NewName, delete, make_dir, rename, rename_all};
pub use get::{Pick, get};
pub use list::{gather, list, walk};
pub use put::put;
pub use thumb::thumb;

use crate::hub::{Cancel, Fault, Hub, Link, Res, STALL, Session};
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
use std::sync::{Arc, Mutex};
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

/// Like `find_folder`, but nothing is the path of the top, which has no handle.
async fn folder_at(session: &Session, storage: &Storage, path: &str, cancel: &Cancel) -> Res<Option<Option<ObjectHandle>>> {
    if path.is_empty() {
        return Ok(Some(None));
    }
    Ok(find_folder(session, storage, path, cancel).await?.map(Some))
}

/// The path of a folder, such as DCIM/Camera, or nothing for the top. `None` if the phone won't say.
async fn path_of(
    session: &Session,
    storage: &Storage,
    folder: ObjectHandle,
    known: &mut HashMap<ObjectHandle, String>,
) -> Res<Option<String>> {
    let (mut names, mut at) = (Vec::new(), folder);
    while at != ObjectHandle::ROOT {
        if let Some(path) = known.get(&at) {
            names.push(path.clone());
            break;
        }
        match session.patient(STALL, storage.get_object_info(at)).await? {
            Ok(o) if names.len() < 100 => {
                names.push(o.filename);
                at = o.parent;
            }
            Ok(_) => return Ok(None),
            Err(e) => {
                let e = Fault::from(e);
                return if e.ends_session() { Err(e) } else { Ok(None) };
            }
        }
    }
    names.retain(|n| !n.is_empty());
    names.reverse();
    let path = names.join("/");
    known.insert(folder, path.clone());
    Ok(Some(path))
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
    fn bytes(&self) -> u64 {
        self.state.lock().unwrap().0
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
