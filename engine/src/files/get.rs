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

struct Fetch {
    object: ObjectInfo,
    name: String,
    /// The folder it is in on the phone, to find it again. Unknown if the phone wouldn't say.
    path: Option<String>,
    folder: PathBuf,
    /// Set when this file was asked for itself, rather than found inside a folder.
    pick: Option<u64>,
}

#[expect(clippy::too_many_arguments)]
pub async fn get(
    hub: &Arc<Hub>,
    link: &mut Link,
    id: u64,
    storage: u64,
    picks: &[Pick],
    dest: &Path,
    skip: bool,
    remove: bool,
    cancel: &Cancel,
) -> Res<Value> {
    // What was there before might only look the same, which isn't enough to delete the original.
    let skip = skip && !remove;
    let (mut files, mut paths, mut failed) = (Vec::new(), Vec::new(), Vec::new());
    let (mut folders, mut known_paths) = (Vec::new(), HashMap::new());
    let (mut skipped, mut visited) = (0, HashSet::new());

    // Look through folders first, so progress is honest from the start.
    {
        let session = &*link.session()?;
        let storage = session.storage(storage).await?;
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
                files.push(Fetch { object, name, path: Some(known.path.clone()), folder: dest, pick: Some(pick.id) });
                continue;
            }
            let object = session.patient(STALL, storage.get_object_info(ObjectHandle(pick.id))).await??;
            let name = pick.name.clone().unwrap_or_else(|| object.filename.clone());
            if !object.is_folder() {
                let path = path_of(session, &storage, object.parent, &mut known_paths).await?;
                files.push(Fetch { object, name, path, folder: dest, pick: Some(pick.id) });
                continue;
            }
            let root = if skip { reuse_folder(&dest, &name)? } else { make_folder(&dest, &name)? };
            paths.push(json!(root));
            let path = path_of(session, &storage, object.handle, &mut known_paths).await?;
            let mut todo = vec![(object.handle, path, root)];
            while let Some((folder, path, at)) = todo.pop() {
                if !visited.insert(folder) {
                    continue;
                }
                // Android keeps what's in its own folder from being listed, so one that looks empty may not be.
                if let Some(path) = &path
                    && remove
                    && !path.split('/').next().is_some_and(|top| top.eq_ignore_ascii_case("Android"))
                {
                    folders.push((folder, path.clone()));
                }
                let mut inside = Vec::new();
                skipped += children(session, &storage, Some(folder), cancel, |o, _| inside.push(o)).await?;
                for object in inside {
                    if object.is_folder() {
                        let sub = if skip { reuse_folder(&at, &object.filename)? } else { make_folder(&at, &object.filename)? };
                        let path = path.as_ref().map(|p| format!("{p}/{}", object.filename));
                        todo.push((object.handle, path, sub));
                    } else {
                        let name = object.filename.clone();
                        files.push(Fetch { object, name, path: path.clone(), folder: at.clone(), pick: None });
                    }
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
    // Handles hold for one connection. After another, everything is looked up by its path.
    let (mut trusted, mut found) = (true, Found::new());
    for (i, file) in files.iter().enumerate() {
        meter.file(i + 1, &file.object.filename);
        // Kept while the phone is away, so the copy can go on from where it was.
        let partial = Partial(file.folder.join(format!(".mtp-{}-{}.partial", std::process::id(), file.object.handle.0)));
        let result = loop {
            let session = link.session()?;
            let result = receive(&session, storage, file, &partial, trusted, &mut found, before, &meter, cancel).await;
            drop(session);
            match result {
                Ok(done) => break Ok(done),
                Err(e) => match link.recover(hub, id, e, meter.bytes(), cancel).await {
                    Ok(()) => (trusted, found) = (false, Found::new()),
                    Err(e) => break Err(e),
                },
            }
        };
        match result {
            Ok((path, from)) => {
                copied += 1;
                if let Some(pick) = file.pick {
                    hub.send(json!({"type": "saved", "id": id, "item": pick}));
                }
                if remove {
                    let mut from = Some(from);
                    let kept = loop {
                        let session = link.session()?;
                        let result = take_off(&session, storage, file, from, &mut found, &path, cancel).await;
                        drop(session);
                        let Err(e) = result else { break None };
                        match link.recover(hub, id, e, meter.bytes(), cancel).await {
                            Ok(()) => (trusted, found, from) = (false, Found::new(), None),
                            Err(e) if e.ends_batch() => return Err(e),
                            Err(e) => break Some(e.text()),
                        }
                    };
                    if let Some(why) = kept {
                        let why = format!("It was copied, but it’s still on the phone. {why}");
                        failed.push(json!({"name": file.object.filename, "why": why}));
                    }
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
    // Each folder comes after the one it's in, so going backwards starts with the deepest.
    for (folder, path) in folders.iter().rev() {
        cancel.check()?;
        loop {
            let session = link.session()?;
            let result = drop_empty(&session, storage, trusted.then_some(*folder), path, cancel).await;
            drop(session);
            let Err(e) = result else { break };
            match link.recover(hub, id, e, meter.bytes(), cancel).await {
                Ok(()) => trusted = false,
                Err(e) if e.ends_batch() => return Err(e),
                // It's still there with what's in it, which does no harm.
                Err(_) => break,
            }
        }
    }
    meter.at(total);
    Ok(outcome(paths, copied, there, skipped, failed))
}

/// What's in the folders looked at since the phone came back, by path and name.
type Found = HashMap<String, HashMap<String, ObjectInfo>>;

async fn locate(session: &Session, storage: &Storage, file: &Fetch, found: &mut Found, cancel: &Cancel) -> Res<Option<ObjectInfo>> {
    let Some(path) = &file.path else { return Ok(None) };
    if !found.contains_key(path) {
        let mut inside = HashMap::new();
        if let Some(folder) = folder_at(session, storage, path, cancel).await? {
            children(session, storage, folder, cancel, |o, _| {
                inside.insert(o.filename.clone(), o);
            })
            .await?;
        }
        found.insert(path.clone(), inside);
    }
    Ok(found[path].get(&file.object.filename).filter(|o| !o.is_folder()).cloned())
}

/// Copy one file, going on from what's in `partial` if the phone was away meanwhile. Says which object it was.
#[expect(clippy::too_many_arguments)]
async fn receive(
    session: &Session,
    storage: u64,
    file: &Fetch,
    partial: &Partial,
    trusted: bool,
    found: &mut Found,
    before: u64,
    meter: &Meter<'_>,
    cancel: &Cancel,
) -> Res<(PathBuf, ObjectHandle)> {
    let storage = session.storage(storage).await?;
    let (mut from, mut start) = (file.object.handle, 0);
    if !trusted {
        let now = locate(session, &storage, file, found, cancel).await?.ok_or(Fault::Mtp(Error::NotFound))?;
        from = now.handle;
        let date = |o: &ObjectInfo| o.modified.as_ref().and_then(clock::to_unix);
        // Only the same file can be continued.
        if now.size == file.object.size && date(&now) == date(&file.object) {
            start = std::fs::metadata(&partial.0).map_or(0, |m| m.len());
        }
    }
    let mut result = fetch(session, &storage, file, from, start, partial, before, meter, cancel).await;
    if matches!(result, Err(Fault::Mtp(Error::StaleHandle | Error::NotFound))) {
        // Android renumbers files when it rescans. Find the file again by name, once.
        found.clear();
        if let Some(now) = locate(session, &storage, file, found, cancel).await? {
            from = now.handle;
            result = fetch(session, &storage, file, from, 0, partial, before, meter, cancel).await;
        }
    } else if start > 0 && matches!(&result, Err(e) if !e.ends_batch()) {
        // Not every phone can start in the middle of a file.
        result = fetch(session, &storage, file, from, 0, partial, before, meter, cancel).await;
    }
    Ok((result?, from))
}

/// Delete the original, but only once the copy is on the disk for good, and if this is still the
/// file that was copied.
async fn take_off(
    session: &Session,
    storage: u64,
    file: &Fetch,
    from: Option<ObjectHandle>,
    found: &mut Found,
    copy: &Path,
    cancel: &Cancel,
) -> Res<()> {
    let storage = session.storage(storage).await?;
    tokio::fs::File::open(copy).await?.sync_all().await?;
    if let Some(folder) = copy.parent() {
        tokio::fs::File::open(folder).await?.sync_all().await?;
    }
    let from = match from {
        Some(from) => from,
        None => match locate(session, &storage, file, found, cancel).await? {
            Some(now) => now.handle,
            // It went before the phone did.
            None if file.path.is_some() => return Ok(()),
            None => return Err(Fault::Said("It couldn’t be found again.".into())),
        },
    };
    let now = session.patient(STALL, storage.get_object_info(from)).await??;
    if now.is_folder() || now.filename != file.object.filename || !is_there(copy, now.size) {
        return Err(Fault::Said("It changed while it was being copied.".into()));
    }
    Ok(session.patient(STORING, storage.delete(from)).await??)
}

/// Deleting a folder takes everything in it along, so look first.
async fn drop_empty(session: &Session, storage: u64, folder: Option<ObjectHandle>, path: &str, cancel: &Cancel) -> Res<()> {
    let storage = session.storage(storage).await?;
    let folder = match folder {
        Some(folder) => folder,
        None => match find_folder(session, &storage, path, cancel).await? {
            Some(folder) => folder,
            None => return Ok(()),
        },
    };
    let now = session.patient(STALL, storage.get_object_info(folder)).await??;
    let mut inside = 0;
    let unreadable = children(session, &storage, Some(folder), cancel, |_, _| inside += 1).await?;
    if now.is_folder() && path.rsplit('/').next() == Some(&now.filename) && inside + unreadable == 0 {
        session.patient(STORING, storage.delete(folder)).await??;
    }
    Ok(())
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

/// Deletes an unfinished file in the end, unless it was completed.
struct Partial(PathBuf);
impl Drop for Partial {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.0);
    }
}

/// `start` is how much of the file `partial` holds already.
#[expect(clippy::too_many_arguments)]
async fn fetch(
    session: &Session,
    storage: &Storage,
    file: &Fetch,
    from: ObjectHandle,
    start: u64,
    partial: &Partial,
    before: u64,
    meter: &Meter<'_>,
    cancel: &Cancel,
) -> Res<PathBuf> {
    let range = if start > 0 { ByteRange::From(start) } else { ByteRange::Full };
    let mut download = session.patient(STALL, storage.download_with_pacing(from, range, download_pacing())).await??;
    let mut how = tokio::fs::OpenOptions::new();
    if start > 0 { how.append(true) } else { how.write(true).create(true).truncate(true) };
    let mut out = tokio::io::BufWriter::with_capacity(1 << 20, how.open(&partial.0).await?);
    let mut got = start;
    let result = async {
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
            let Some(chunk) = chunk else { return Ok(()) };
            let chunk = chunk?;
            out.write_all(&chunk).await?;
            got += chunk.len() as u64;
            meter.at(before + got);
        }
    }
    .await;
    // Also when it failed: the file's length has to be true if the copy is to go on from there.
    let flushed = out.flush().await;
    result?;
    flushed?;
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
