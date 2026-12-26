//! What is plugged in, including phones that aren't sharing files yet.
use mtp_rs::mtp::MtpDevice;
use nusb::MaybeFuture;
use std::process::Command;

#[derive(Debug, Clone, PartialEq)]
pub struct Seen {
    pub key: String,
    /// Where to open it. `None` means it is a phone that isn't offering its files.
    pub location: Option<u64>,
    pub vendor: u16,
    pub product: u16,
    pub name: String,
    /// The phone is set to "PTP" (photos), which hides everything but the camera folders.
    pub photos_only: bool,
}

/// USB vendor IDs of Android phone and tablet makers. Only used to say "this phone needs
/// File Transfer turned on"; anything that already speaks MTP is found without this list.
const PHONE_MAKERS: &[u16] = &[
    0x18d1, // Google
    0x04e8, // Samsung
    0x2717, // Xiaomi, Redmi, POCO
    0x22d9, // OPPO, realme
    0x2a70, // OnePlus
    0x2d95, // vivo
    0x12d1, // Huawei
    0x339b, // Honor
    0x22b8, // Motorola
    0x0fce, // Sony
    0x0bb4, // HTC
    0x1004, // LG
    0x0b05, // ASUS
    0x17ef, // Lenovo
    0x19d2, // ZTE
    0x1bbb, // TCL, Alcatel
    0x2ae5, // Fairphone
    0x2e04, // Nokia (HMD)
    0x2a45, // Meizu
    0x0e8d, // MediaTek-based phones
    0x1782, // Unisoc-based phones
    0x05c6, // Qualcomm-based phones
];

/// Interface classes that mean "accessory", since some phone makers also sell those:
/// audio, keyboard or mouse, printer, disk, hub, card reader, webcam.
const ACCESSORY: &[u8] = &[0x01, 0x03, 0x07, 0x08, 0x09, 0x0b, 0x0e];

/// With a pretend phone in use, real ones are left alone. Tests kill the engine on purpose, which
/// would leave a real phone not answering.
fn may_use(_serial: Option<&str>) -> bool {
    #[cfg(feature = "virtual-device")]
    if std::env::var_os("MTP_PRETEND_PHONE").is_some() {
        return _serial == Some(crate::PRETEND_SERIAL);
    }
    true
}

pub fn scan() -> Vec<Seen> {
    let mut usb: Vec<nusb::DeviceInfo> = nusb::list_devices().wait().map(Iterator::collect).unwrap_or_default();
    usb.retain(|u| may_use(u.serial_number()));
    let mut seen: Vec<Seen> = MtpDevice::list_devices()
        .unwrap_or_default()
        .into_iter()
        .filter(|d| may_use(d.serial_number.as_deref()))
        .map(|d| {
            let photos_only = usb
                .iter()
                .filter(|u| {
                    u.vendor_id() == d.vendor_id
                        && u.product_id() == d.product_id
                        && u.serial_number() == d.serial_number.as_deref()
                })
                .flat_map(|u| u.interfaces())
                .any(|i| i.interface_string() == Some("PTP"));
            Seen {
                key: format!("{:x}", d.location_id),
                location: Some(d.location_id),
                vendor: d.vendor_id,
                product: d.product_id,
                name: d.product.clone().unwrap_or_else(|| "Android Phone".into()),
                photos_only,
            }
        })
        .collect();

    for u in &usb {
        let accessory = u.interfaces().any(|i| ACCESSORY.contains(&i.class()));
        let sharing = seen
            .iter()
            .any(|s| s.vendor == u.vendor_id() && s.product == u.product_id());
        if PHONE_MAKERS.contains(&u.vendor_id()) && u.class() != 0x09 && !accessory && !sharing {
            seen.push(Seen {
                key: format!("{:?}", u.id()),
                location: None,
                vendor: u.vendor_id(),
                product: u.product_id(),
                name: u.product_string().unwrap_or("Android Phone").into(),
                photos_only: false,
            });
        }
    }
    seen
}

/// The process holding this phone's USB connection, as (pid, name).
pub fn holder(vendor: u16) -> Option<(u32, String)> {
    let out = Command::new("/usr/sbin/ioreg")
        .args(["-r", "-c", "IOUSBHostInterface", "-l", "-w", "0"])
        .output()
        .ok()?;
    parse_holder(&String::from_utf8_lossy(&out.stdout), vendor)
}

fn parse_holder(ioreg: &str, vendor: u16) -> Option<(u32, String)> {
    let wanted = format!("\"idVendor\" = {vendor}");
    ioreg
        .split("+-o ")
        .filter(|block| block.lines().any(|l| l.trim_start_matches([' ', '|']).trim_end() == wanted))
        .find_map(|block| {
            let owner = block.split("\"UsbExclusiveOwner\" = \"pid ").nth(1)?.split('"').next()?;
            let (pid, name) = owner.split_once(", ")?;
            Some((pid.parse().ok()?, name.to_string()))
        })
}

/// macOS starts `ptpcamerad` for anything that looks like a camera, and it takes the phone
/// first. macOS starts it again by itself when a camera needs it.
pub fn release_from_camera_helper() {
    let _ = Command::new("/usr/bin/killall").args(["-9", "ptpcamerad"]).output();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_who_holds_the_phone() {
        let text = "+-o Keyboard\n  | \"idVendor\" = 12815\n  | \"UsbExclusiveOwner\" = \"pid 9, hidd\"\n\
                    +-o MTP@0\n  | \"UsbExclusiveOwner\" = \"pid 812, ptpcamerad\"\n  | \"idVendor\" = 6353\n";
        assert_eq!(parse_holder(text, 6353), Some((812, "ptpcamerad".into())));
        assert_eq!(parse_holder(text, 1), None);
    }
}
