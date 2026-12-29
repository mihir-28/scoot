//! Previews, reading as little as possible.
use super::*;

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
