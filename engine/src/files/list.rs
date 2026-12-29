//! Looking: one folder, the photos and videos, or the whole phone.
use super::*;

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
