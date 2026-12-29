//! The small edits.
use super::*;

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
