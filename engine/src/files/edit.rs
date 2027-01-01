//! The small edits.
use super::*;
use std::collections::hash_map::Entry;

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

/// A file and its new name. `was` is the name the Mac side knows it by.
#[derive(serde::Deserialize)]
pub struct NewName {
    id: u64,
    was: String,
    name: String,
}

/// Rename many files, each in its own folder. A name that another of them is about to give up is fine:
/// that one goes first. Says `saved` for each one that's done.
pub async fn rename_all(hub: &Hub, session: &Session, id: u64, storage: u64, items: &[NewName], cancel: &Cancel) -> Res<Value> {
    if !session.device.supports_rename() {
        return Err(Fault::Mtp(Error::Unsupported));
    }
    let storage = session.storage(storage).await?;
    let mut failed = Vec::new();
    // What each folder holds, by name. Android ignores letter case.
    let mut folders: HashMap<ObjectHandle, HashMap<String, ObjectHandle>> = HashMap::new();
    let mut todo = Vec::new();
    for item in items {
        cancel.check()?;
        let parent = match session.patient(STALL, storage.get_object_info(ObjectHandle(item.id))).await? {
            // The phone renumbers its files now and then, so this could be another one by now.
            Ok(now) if now.filename != item.was => Err(Fault::Mtp(Error::NotFound)),
            Ok(now) => Ok(now.parent),
            Err(e) => Err(e.into()),
        };
        let parent = match parent {
            Ok(parent) => parent,
            Err(e) if e.ends_batch() => return Err(e),
            Err(e) => {
                failed.push(json!({"name": item.was, "why": e.text()}));
                continue;
            }
        };
        if let Entry::Vacant(folder) = folders.entry(parent) {
            let mut names = HashMap::new();
            children(session, &storage, Some(parent).filter(|p| *p != ObjectHandle::ROOT), cancel, |o, _| {
                names.insert(o.filename.to_lowercase(), o.handle);
            })
            .await?;
            folder.insert(names);
        }
        todo.push((item, parent, names::for_phone(&item.name)));
    }
    let mut done = 0;
    loop {
        let (before, mut waiting) = (todo.len(), Vec::new());
        for (item, parent, name) in todo {
            cancel.check()?;
            let names = folders.get_mut(&parent).expect("every folder was listed");
            if names.get(&name.to_lowercase()).is_some_and(|h| h.0 != item.id) {
                waiting.push((item, parent, name));
                continue;
            }
            match session.patient(STALL, storage.rename(ObjectHandle(item.id), &name)).await? {
                Ok(()) => {
                    names.remove(&item.was.to_lowercase());
                    names.insert(name.to_lowercase(), ObjectHandle(item.id));
                    done += 1;
                    hub.send(json!({"type": "saved", "id": id, "item": item.id, "index": done}));
                }
                Err(e) => {
                    let e = Fault::from(e);
                    if e.ends_batch() {
                        return Err(e);
                    }
                    failed.push(json!({"name": item.was, "why": e.text()}));
                }
            }
        }
        // Once nothing moves, what's left wants names that are really taken.
        if waiting.is_empty() || waiting.len() == before {
            for (item, _, name) in waiting {
                failed.push(json!({"name": item.was, "why": format!("“{name}” is already used in this folder.")}));
            }
            return Ok(json!({"copied": done, "failed": failed}));
        }
        todo = waiting;
    }
}
