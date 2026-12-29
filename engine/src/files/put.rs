//! Mac to phone.
use super::*;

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
