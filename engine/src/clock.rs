//! Phones send local time without a zone. Read it as this Mac's local time.
use mtp_rs::mtp::{DateTime, UtcOffset};

fn offset_seconds(at: i64) -> i64 {
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    // SAFETY: both pointers are valid for the call and `localtime_r` keeps neither.
    let ok = unsafe { !libc::localtime_r(&at, &mut tm).is_null() };
    if ok { tm.tm_gmtoff } else { 0 }
}

pub fn to_unix(date: &DateTime) -> Option<i64> {
    if date.offset.is_some() {
        return date.to_unix_seconds();
    }
    let naive = date.to_unix_seconds_with_fallback(UtcOffset::UTC)?;
    Some(naive - offset_seconds(naive))
}

pub fn from_unix(secs: i64) -> Option<DateTime> {
    let offset = UtcOffset::from_minutes((offset_seconds(secs) / 60) as i16)?;
    DateTime::from_unix_seconds(secs, offset)
}

#[cfg(feature = "virtual-device")]
pub fn here() -> UtcOffset {
    let now = std::time::UNIX_EPOCH.elapsed().map_or(0, |d| d.as_secs() as i64);
    UtcOffset::from_minutes((offset_seconds(now) / 60) as i16).unwrap_or(UtcOffset::UTC)
}

#[cfg(test)]
mod tests {
    #[test]
    fn dates_survive_a_round_trip() {
        let now = 1_780_000_000;
        assert_eq!(super::to_unix(&super::from_unix(now).unwrap()), Some(now));
    }
}
