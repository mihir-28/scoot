//! Phone to Mac.
use super::*;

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
