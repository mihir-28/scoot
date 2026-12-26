//! File names: safe on each side, never overwriting what is already there.

/// A name from the phone, made safe to create inside a Mac folder.
/// The phone controls this text, so it must never be able to leave that folder.
pub fn for_mac(name: &str) -> String {
    let clean: String = name
        .chars()
        .map(|c| if c == '/' || c == '\0' { '_' } else { c })
        .collect();
    match clean.as_str() {
        "" | "." | ".." => "_".into(),
        _ => clean,
    }
}

/// A Mac name, made acceptable to Android's shared storage.
pub fn for_phone(name: &str) -> String {
    let clean: String = name
        .chars()
        .map(|c| if c.is_control() || r#""*/:<>?\|"#.contains(c) { '_' } else { c })
        .collect();
    match clean.as_str() {
        "" | "." | ".." => "_".into(),
        _ => clean,
    }
}

/// `photo.jpg`, then `photo 2.jpg`, `photo 3.jpg`, the way Finder keeps both.
pub fn unused(name: &str, taken: impl Fn(&str) -> bool) -> String {
    if !taken(name) {
        return name.into();
    }
    let (stem, ext) = match name.rfind('.') {
        Some(i) if i > 0 => name.split_at(i),
        _ => (name, ""),
    };
    (2..)
        .map(|n| format!("{stem} {n}{ext}"))
        .find(|candidate| !taken(candidate))
        .expect("the counter never runs out")
}

/// macOS bookkeeping files that have no use on a phone.
pub fn is_mac_clutter(name: &str) -> bool {
    name == ".DS_Store" || name == ".localized" || name.starts_with("._")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn phone_names_cannot_escape_the_folder() {
        assert_eq!(for_mac("../../etc/passwd"), ".._.._etc_passwd");
        assert_eq!(for_mac(".."), "_");
        assert_eq!(for_mac(""), "_");
        assert_eq!(for_mac("été 🎉.jpg"), "été 🎉.jpg");
    }

    #[test]
    fn mac_names_are_valid_on_android() {
        assert_eq!(for_phone("Screenshot 10:42?.png"), "Screenshot 10_42_.png");
    }

    #[test]
    fn existing_names_are_kept() {
        let have = ["a.jpg", "a 2.jpg", ".env", "Trip"];
        let taken = |n: &str| have.contains(&n);
        assert_eq!(unused("b.jpg", taken), "b.jpg");
        assert_eq!(unused("a.jpg", taken), "a 3.jpg");
        assert_eq!(unused(".env", taken), ".env 2");
        assert_eq!(unused("Trip", taken), "Trip 2");
    }
}
