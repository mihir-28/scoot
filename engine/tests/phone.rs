//! Drives the real engine program against a pretend phone, the way the Mac app does.
use serde_json::{Value, json};
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{Receiver, channel};
use std::time::{Duration, Instant, UNIX_EPOCH};

struct Rig {
    child: Child,
    stdin: ChildStdin,
    events: Receiver<Value>,
    device: String,
    storage: u64,
    next: u64,
    phone: tempfile::TempDir,
    mac: tempfile::TempDir,
}

impl Drop for Rig {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

impl Rig {
    fn new(fill: impl FnOnce(&Path)) -> Self {
        Self::with(fill, None)
    }

    fn with(fill: impl FnOnce(&Path), unreadable: Option<&str>) -> Self {
        let (phone, mac) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());
        fill(phone.path());
        let mut command = Command::new(env!("CARGO_BIN_EXE_mtp-engine"));
        command.env("MTP_PRETEND_PHONE", phone.path()).stdin(Stdio::piped()).stdout(Stdio::piped());
        if let Some(name) = unreadable {
            command.env("MTP_PRETEND_UNREADABLE", name);
        }
        let mut child = command.spawn().unwrap();
        let (tx, events) = channel();
        let out = child.stdout.take().unwrap();
        std::thread::spawn(move || {
            for line in BufReader::new(out).lines().map_while(Result::ok) {
                let _ = tx.send(serde_json::from_str(&line).unwrap());
            }
        });
        let stdin = child.stdin.take().unwrap();
        let mut rig = Rig { child, stdin, events, device: String::new(), storage: 0, next: 0, phone, mac };
        loop {
            let event = rig.event();
            let ready = event["devices"]
                .as_array()
                .and_then(|d| d.iter().find(|d| d["state"] == "ready" && d["name"] == "Pixel 9 Pro").cloned());
            if let Some(d) = ready {
                rig.device = d["id"].as_str().unwrap().into();
                rig.storage = d["storages"][0]["id"].as_u64().unwrap();
                return rig;
            }
        }
    }

    fn event(&self) -> Value {
        // Long enough for a busy build machine writing gigabytes.
        self.events.recv_timeout(Duration::from_secs(90)).expect("the engine went quiet")
    }

    fn ask(&mut self, mut request: Value) -> u64 {
        self.next += 1;
        request["id"] = json!(self.next);
        request["device"] = json!(self.device);
        request["storage"] = json!(self.storage);
        writeln!(self.stdin, "{request}").unwrap();
        self.next
    }

    fn answer(&self, id: u64) -> (Value, Vec<Value>) {
        let mut before = Vec::new();
        loop {
            let event = self.event();
            if event["id"] == id && (event["type"] == "done" || event["type"] == "error") {
                return (event, before);
            }
            before.push(event);
        }
    }

    fn done(&mut self, request: Value) -> Value {
        let id = self.ask(request);
        let (answer, _) = self.answer(id);
        assert_eq!(answer["type"], "done", "{answer}");
        answer["result"].clone()
    }

    fn list(&mut self, parent: Option<u64>) -> Vec<Value> {
        let id = self.ask(json!({"cmd": "list", "parent": parent}));
        let (answer, events) = self.answer(id);
        assert_eq!(answer["type"], "done", "{answer}");
        events
            .iter()
            .filter(|e| e["id"] == id && e["type"] == "items")
            .flat_map(|e| e["items"].as_array().unwrap().clone())
            .collect()
    }

    fn find(&mut self, name: &str) -> u64 {
        let items = self.list(None);
        items.iter().find(|i| i["name"] == name).unwrap_or_else(|| panic!("no {name}"))["id"].as_u64().unwrap()
    }

    /// Pull the cable, or put it back.
    fn cable(&self, plugged: bool) {
        let signal = if plugged { "-USR2" } else { "-USR1" };
        assert!(Command::new("kill").args([signal, &self.child.id().to_string()]).status().unwrap().success());
    }

    fn wait_for_progress(&self, id: u64) {
        while { let e = self.event(); !(e["id"] == id && e["type"] == "progress" && e["bytes"].as_u64() > Some(0)) } {}
    }
}

fn tree(dir: &Path) -> Vec<String> {
    fn walk(at: &Path, base: &Path, out: &mut Vec<String>) {
        for e in fs::read_dir(at).unwrap().flatten() {
            out.push(e.path().strip_prefix(base).unwrap().to_string_lossy().into_owned());
            if e.path().is_dir() {
                walk(&e.path(), base, out);
            }
        }
    }
    let mut out = Vec::new();
    walk(dir, dir, &mut out);
    out.sort();
    out
}

fn sparse(path: PathBuf, size: u64) {
    let mut f = fs::File::create(path).unwrap();
    f.write_all(b"start").unwrap();
    f.set_len(size).unwrap();
}

/// A big file with something different in every part, so a piece lost or sent twice would show.
fn landmarks(path: &Path, size: u64) {
    use std::os::unix::fs::FileExt;
    let f = fs::File::create(path).unwrap();
    f.set_len(size).unwrap();
    for at in (0..size - 8).step_by(1_000_003) {
        f.write_all_at(&at.to_le_bytes(), at).unwrap();
    }
}

fn same(a: &Path, b: &Path) -> bool {
    use std::io::Read;
    let (mut a, mut b) = (fs::File::open(a).unwrap(), fs::File::open(b).unwrap());
    let (mut x, mut y) = (vec![0; 4 << 20], vec![0; 4 << 20]);
    let mut left = a.metadata().unwrap().len();
    while left > 0 {
        let n = left.min(x.len() as u64) as usize;
        if b.read_exact(&mut y[..n]).is_err() || a.read_exact(&mut x[..n]).is_err() || x[..n] != y[..n] {
            return false;
        }
        left -= n as u64;
    }
    b.read(&mut y).unwrap() == 0
}

#[test]
fn shows_every_file() {
    let mut rig = Rig::new(|p| {
        for i in 0..3000 {
            fs::write(p.join(format!("IMG_{i:04}.jpg")), b"x").unwrap();
        }
        for name in [".hidden", "日本語 🎉.txt", "no extension", "weird.xyz123"] {
            fs::write(p.join(name), b"x").unwrap();
        }
        fs::create_dir(p.join("DCIM")).unwrap();
    });
    let items = rig.list(None);
    assert_eq!(items.len(), 3005);
    for name in [".hidden", "日本語 🎉.txt", "no extension", "weird.xyz123", "DCIM"] {
        assert!(items.iter().any(|i| i["name"] == name), "{name} is missing");
    }
}

#[test]
fn says_when_the_phone_hides_something() {
    let fill = |p: &Path| {
        fs::write(p.join("good.jpg"), b"x").unwrap();
        fs::write(p.join("bad.jpg"), b"x").unwrap();
    };
    let mut rig = Rig::with(fill, Some("bad.jpg"));
    let id = rig.ask(json!({"cmd": "list"}));
    let (answer, events) = rig.answer(id);
    assert_eq!(answer["result"]["skipped"], 1, "{answer}");
    let shown: usize = events.iter().filter_map(|e| e["items"].as_array()).map(Vec::len).sum();
    assert_eq!(shown, 1);
}

#[test]
fn copies_folders_to_the_mac_and_keeps_both() {
    let photo: Vec<u8> = (0..3_000_000u32).map(|i| (i * 7) as u8).collect();
    let when = UNIX_EPOCH + Duration::from_secs(1_700_000_000);
    let mut rig = Rig::new(|p| {
        fs::create_dir_all(p.join("Trip/Day 1/empty")).unwrap();
        fs::write(p.join("Trip/Day 1/a.jpg"), &photo).unwrap();
        fs::write(p.join("Trip/zero.txt"), b"").unwrap();
        fs::write(p.join("note.txt"), b"from phone").unwrap();
        fs::File::options().write(true).open(p.join("note.txt")).unwrap().set_modified(when).unwrap();
    });
    let dest = rig.mac.path().to_path_buf();
    fs::write(dest.join("note.txt"), b"already here").unwrap();
    let ids = json!([{"id": rig.find("Trip")}, {"id": rig.find("note.txt")}, {"id": rig.find("note.txt"), "name": "Chosen.txt"}]);
    let result = rig.done(json!({"cmd": "get", "items": ids, "dest": dest}));
    assert_eq!((&result["copied"], &result["failed"]), (&json!(4), &json!([])));
    assert_eq!(fs::read(dest.join("Trip/Day 1/a.jpg")).unwrap(), photo);
    assert_eq!(fs::read(dest.join("note.txt")).unwrap(), b"already here");
    assert_eq!(fs::read(dest.join("note 2.txt")).unwrap(), b"from phone");
    assert_eq!(fs::metadata(dest.join("note 2.txt")).unwrap().modified().unwrap(), when, "the date survives");
    assert_eq!(
        tree(&dest),
        ["Chosen.txt", "Trip", "Trip/Day 1", "Trip/Day 1/a.jpg", "Trip/Day 1/empty", "Trip/zero.txt", "note 2.txt", "note.txt"]
    );
}

#[test]
fn copies_folders_to_the_phone_and_keeps_both() {
    let mut rig = Rig::new(|p| fs::write(p.join("NOTE.txt"), b"on phone").unwrap());
    let mac = rig.mac.path().to_path_buf();
    let movie: Vec<u8> = (0..5_000_000u32).map(|i| (i / 3) as u8).collect();
    fs::create_dir_all(mac.join("Album/Inner")).unwrap();
    fs::write(mac.join("Album/Inner/movie.mp4"), &movie).unwrap();
    fs::write(mac.join("Album/.DS_Store"), b"x").unwrap();
    fs::write(mac.join("Album/10:42.png"), b"shot").unwrap();
    fs::write(mac.join("Album/empty.txt"), b"").unwrap();
    fs::write(mac.join("note.txt"), b"from mac").unwrap();
    std::os::unix::fs::symlink("/etc/hosts", mac.join("link")).unwrap();
    let paths = [mac.join("Album"), mac.join("note.txt"), mac.join("link")];
    let result = rig.done(json!({"cmd": "put", "paths": paths}));
    assert_eq!(result["copied"], 4, "{result}");
    assert_eq!(result["failed"][0]["name"], "link");
    let phone = rig.phone.path();
    assert_eq!(fs::read(phone.join("Album/Inner/movie.mp4")).unwrap(), movie);
    assert_eq!(fs::read(phone.join("NOTE.txt")).unwrap(), b"on phone");
    assert_eq!(fs::read(phone.join("note 2.txt")).unwrap(), b"from mac");
    assert_eq!(
        tree(phone),
        ["Album", "Album/10_42.png", "Album/Inner", "Album/Inner/movie.mp4", "Album/empty.txt", "NOTE.txt", "note 2.txt"]
    );
}

#[test]
fn copying_again_can_skip_what_is_there() {
    let mut rig = Rig::new(|p| {
        fs::create_dir_all(p.join("Trip/Day 1")).unwrap();
        for (name, text) in [("Trip/a.jpg", "same"), ("Trip/Day 1/b.jpg", "changed!"), ("Trip/Day 1/new.jpg", "new")] {
            fs::write(p.join(name), text).unwrap();
        }
    });
    let (mac, phone) = (rig.mac.path().to_path_buf(), rig.phone.path().to_path_buf());
    fs::create_dir_all(mac.join("Trip/Day 1")).unwrap();
    fs::write(mac.join("Trip/a.jpg"), b"SAME").unwrap();
    fs::write(mac.join("Trip/Day 1/b.jpg"), b"old").unwrap();
    let get = json!({"cmd": "get", "items": [{"id": rig.find("Trip")}], "dest": mac, "skip": true});
    let result = rig.done(get.clone());
    assert_eq!((&result["copied"], &result["there"]), (&json!(2), &json!(1)), "{result}");
    assert_eq!(fs::read(mac.join("Trip/a.jpg")).unwrap(), b"SAME", "it was left alone");
    assert_eq!(fs::read(mac.join("Trip/Day 1/b.jpg")).unwrap(), b"old", "a different file is never replaced");
    assert_eq!(fs::read(mac.join("Trip/Day 1/b 2.jpg")).unwrap(), b"changed!");
    assert_eq!(tree(&mac), ["Trip", "Trip/Day 1", "Trip/Day 1/b 2.jpg", "Trip/Day 1/b.jpg", "Trip/Day 1/new.jpg", "Trip/a.jpg"]);

    // And back: the phone has everything but b 2.jpg, and its b.jpg is another size.
    let put = json!({"cmd": "put", "paths": [mac.join("Trip")], "skip": true});
    let result = rig.done(put.clone());
    assert_eq!((&result["copied"], &result["there"]), (&json!(2), &json!(2)), "{result}");
    assert_eq!(tree(&phone).len(), 7, "one folder, with both versions: {:?}", tree(&phone));
    assert_eq!(fs::read(phone.join("Trip/Day 1/b.jpg")).unwrap(), b"changed!", "the phone's own file is never replaced");
}

#[test]
fn syncing_again_sends_only_what_is_new() {
    let mut rig = Rig::new(|p| {
        fs::create_dir_all(p.join("Music/Mine")).unwrap();
        fs::write(p.join("Music/Mine/edited.mp3"), b"as it was").unwrap();
        fs::write(p.join("Music/Mine/only here.mp3"), b"phone").unwrap();
    });
    let (mac, phone) = (rig.mac.path().join("Mine"), rig.phone.path().join("Music/Mine"));
    fs::create_dir_all(mac.join("Album")).unwrap();
    fs::write(mac.join("edited.mp3"), b"changed on the Mac").unwrap();
    fs::write(mac.join("Album/a.mp3"), b"a").unwrap();
    let sync = json!({"cmd": "put", "into": "music", "paths": [mac], "skip": true});
    let counts = |r: Value| (r["copied"].as_u64().unwrap(), r["there"].as_u64().unwrap());
    assert_eq!(counts(rig.done(sync.clone())), (2, 0));
    assert_eq!(counts(rig.done(sync.clone())), (0, 2), "the changed one isn't sent again and again");
    let all = ["Album", "Album/a.mp3", "edited 2.mp3", "edited.mp3", "only here.mp3"];
    assert_eq!(tree(&phone), all);
    assert_eq!(fs::read(phone.join("edited.mp3")).unwrap(), b"as it was", "nothing is replaced");
    // Leaving the Mac is no reason to leave the phone.
    fs::remove_file(mac.join("Album/a.mp3")).unwrap();
    fs::write(mac.join("edited.mp3"), b"and changed once more").unwrap();
    assert_eq!(counts(rig.done(sync)), (1, 0));
    assert_eq!(tree(&phone), ["Album", "Album/a.mp3", "edited 2.mp3", "edited 3.mp3", "edited.mp3", "only here.mp3"]);
    // Two files on the Mac with the same size stay two files.
    fs::write(mac.join("x.mp3"), b"first").unwrap();
    fs::write(phone.join("x.mp3"), b"something else").unwrap();
    fs::write(mac.join("x 2.mp3"), b"other").unwrap();
    fs::write(phone.join("x 2.mp3"), b"other").unwrap();
    std::thread::sleep(Duration::from_millis(500));
    assert_eq!(counts(rig.done(json!({"cmd": "put", "into": "Music", "paths": [mac], "skip": true}))), (1, 2));
    assert_eq!(fs::read(phone.join("x 3.mp3")).unwrap(), b"first");
    let id = rig.ask(json!({"cmd": "put", "into": "Gone/Away", "paths": [mac], "skip": true}));
    assert_eq!(rig.answer(id).0["type"], "error", "a missing folder isn't made up");
}

#[test]
fn moving_deletes_only_what_arrived() {
    let fill = |p: &Path| {
        for name in ["Trip/Day 1/a.jpg", "Trip/Day 2/b.jpg", "Trip/Day 2/bad.jpg", "Whole/In/c.jpg", "Android/data/d.txt", "one.txt", "stays.txt"] {
            fs::create_dir_all(p.join(name).parent().unwrap()).unwrap();
            fs::write(p.join(name), name).unwrap();
        }
    };
    let mut rig = Rig::with(fill, Some("Trip/Day 2/bad.jpg"));
    let (mac, phone) = (rig.mac.path().to_path_buf(), rig.phone.path().to_path_buf());
    fs::write(mac.join("one.txt"), "one.txt").unwrap();
    let items: Vec<_> = ["Trip", "Whole", "Android", "one.txt"].map(|n| json!({"id": rig.find(n)})).into();
    // Even when asked to skip: what was on the Mac already proves nothing.
    let result = rig.done(json!({"cmd": "get", "items": items, "dest": mac, "remove": true, "skip": true}));
    assert_eq!((&result["copied"], &result["there"], &result["skipped"], &result["failed"]), (&json!(5), &json!(0), &json!(1), &json!([])), "{result}");
    assert_eq!(tree(&phone), ["Android", "Android/data", "Trip", "Trip/Day 2", "Trip/Day 2/bad.jpg", "stays.txt"]);
    for (copy, text) in [("Trip/Day 1/a.jpg", "Trip/Day 1/a.jpg"), ("Trip/Day 2/b.jpg", "Trip/Day 2/b.jpg"), ("Whole/In/c.jpg", "Whole/In/c.jpg"), ("one 2.txt", "one.txt")] {
        assert_eq!(fs::read_to_string(mac.join(copy)).unwrap(), text);
    }
}

#[test]
fn cancelling_a_move_keeps_the_rest_on_the_phone() {
    let mut rig = Rig::new(|p| {
        fs::create_dir(p.join("Trip")).unwrap();
        sparse(p.join("Trip/big.mov"), 6 << 30);
        fs::write(p.join("first.txt"), b"first").unwrap();
    });
    let mac = rig.mac.path().to_path_buf();
    let items = json!([{"id": rig.find("first.txt")}, {"id": rig.find("Trip")}]);
    let id = rig.ask(json!({"cmd": "get", "items": items, "dest": mac, "remove": true}));
    while { let e = rig.event(); !(e["id"] == id && e["type"] == "progress" && e["bytes"].as_u64() > Some(1 << 20)) } {}
    writeln!(rig.stdin, "{}", json!({"cancel": id})).unwrap();
    assert_eq!(rig.answer(id).0["cancelled"], true);
    assert_eq!(tree(rig.phone.path()), ["Trip", "Trip/big.mov"]);
    assert_eq!(tree(&mac), ["Trip", "first.txt"]);
}

#[test]
fn cancelling_a_copy_to_the_mac_leaves_nothing_and_browsing_still_works() {
    let mut rig = Rig::new(|p| {
        sparse(p.join("big.mov"), 6 << 30);
        fs::write(p.join("small.txt"), b"x").unwrap();
    });
    let big = rig.find("big.mov");
    let dest = rig.mac.path().to_path_buf();
    let get = rig.ask(json!({"cmd": "get", "items": [{"id": big}], "dest": dest}));
    rig.wait_for_progress(get);

    for _ in 0..3 {
        let start = Instant::now();
        assert_eq!(rig.list(None).len(), 2, "browsing during a copy");
        println!("browsing waited {:?}", start.elapsed());
        assert!(start.elapsed() < Duration::from_secs(4), "browsing waited {:?}", start.elapsed());
    }

    let start = Instant::now();
    writeln!(rig.stdin, "{}", json!({"cancel": get})).unwrap();
    let (answer, _) = rig.answer(get);
    assert_eq!(answer["cancelled"], true, "{answer}");
    assert!(start.elapsed() < Duration::from_secs(6), "cancel took {:?}", start.elapsed());
    assert_eq!(tree(&dest), Vec::<String>::new());
    assert_eq!(rig.list(None).len(), 2, "the phone still works");
}

#[test]
fn cancelling_a_copy_to_the_phone_leaves_nothing() {
    let mut rig = Rig::new(|_| {});
    let file = rig.mac.path().join("big.mov");
    sparse(file.clone(), 6 << 30);
    let put = rig.ask(json!({"cmd": "put", "paths": [file]}));
    rig.wait_for_progress(put);
    let start = Instant::now();
    assert_eq!(rig.list(None).len(), 1, "browsing during a copy");
    println!("browsing waited {:?}", start.elapsed());
    assert!(start.elapsed() < Duration::from_secs(4), "browsing waited {:?}", start.elapsed());
    writeln!(rig.stdin, "{}", json!({"cancel": put})).unwrap();
    let (answer, _) = rig.answer(put);
    assert_eq!(answer["cancelled"], true, "{answer}");
    assert_eq!(rig.list(None).len(), 0);
    assert_eq!(tree(rig.phone.path()), Vec::<String>::new());
}

#[test]
fn files_over_4_gb_reach_the_mac_whole() {
    let size = (4u64 << 30) + 12_345;
    let mut rig = Rig::new(|p| sparse(p.join("huge.mkv"), size));
    let id = rig.find("huge.mkv");
    assert_eq!(rig.list(None)[0]["size"], size);
    let dest = rig.mac.path().to_path_buf();
    let result = rig.done(json!({"cmd": "get", "items": [{"id": id}], "dest": dest}));
    assert_eq!(result["copied"], 1, "{result}");
    assert_eq!(fs::metadata(dest.join("huge.mkv")).unwrap().len(), size);
}

#[test]
fn makes_renames_and_deletes() {
    let mut rig = Rig::new(|p| {
        fs::create_dir(p.join("New Folder")).unwrap();
        fs::write(p.join("a.txt"), b"a").unwrap();
        fs::write(p.join("b.txt"), b"b").unwrap();
    });
    let made = rig.done(json!({"cmd": "mkdir", "name": "New Folder"}));
    assert_eq!(made["name"], "New Folder 2");
    let a = rig.find("a.txt");
    let id = rig.ask(json!({"cmd": "rename", "item": a, "name": "B.TXT"}));
    assert_eq!(rig.answer(id).0["type"], "error", "a rename must not land on another file");
    rig.done(json!({"cmd": "rename", "item": a, "name": "c.txt"}));
    let gone = [rig.find("New Folder"), rig.find("b.txt")];
    rig.done(json!({"cmd": "delete", "items": gone}));
    assert_eq!(tree(rig.phone.path()), ["New Folder 2", "c.txt"]);
    assert_eq!(fs::read(rig.phone.path().join("c.txt")).unwrap(), b"a");
}

#[test]
fn renames_many_without_landing_on_another_file() {
    let mut rig = Rig::new(|p| {
        fs::create_dir(p.join("Trip")).unwrap();
        for name in ["1.jpg", "2.jpg", "3.jpg", "Taken.jpg", "x.jpg", "Trip/1.jpg"] {
            fs::write(p.join(name), name).unwrap();
        }
    });
    let id = |rig: &mut Rig, name: &str| rig.find(name);
    let (one, two, three, x) = (id(&mut rig, "1.jpg"), id(&mut rig, "2.jpg"), id(&mut rig, "3.jpg"), id(&mut rig, "x.jpg"));
    let trip = rig.find("Trip");
    let inner = rig.list(Some(trip))[0]["id"].as_u64().unwrap();
    // Each wants the name of the next one. One wants a name that's taken, and one isn't what the Mac thinks it is.
    let items = json!([
        {"id": one, "was": "1.jpg", "name": "2.jpg"}, {"id": two, "was": "2.jpg", "name": "3.jpg"}, {"id": three, "was": "3.jpg", "name": "4?.jpg"},
        {"id": x, "was": "x.jpg", "name": "TAKEN.jpg"}, {"id": inner, "was": "other.jpg", "name": "y.jpg"}, {"id": 999_999, "was": "gone.jpg", "name": "z.jpg"},
    ]);
    let ask = rig.ask(json!({"cmd": "rename_all", "items": items}));
    let (answer, events) = rig.answer(ask);
    assert_eq!((&answer["result"]["copied"], answer["result"]["failed"].as_array().unwrap().len()), (&json!(3), 3), "{answer}");
    let saved: Vec<_> = events.iter().filter(|e| e["type"] == "saved").map(|e| e["item"].as_u64().unwrap()).collect();
    assert_eq!(saved, [three, two, one]);
    let read = |name: &str| fs::read_to_string(rig.phone.path().join(name)).unwrap();
    assert_eq!([read("2.jpg"), read("3.jpg"), read("4_.jpg"), read("Taken.jpg"), read("x.jpg"), read("Trip/1.jpg")], ["1.jpg", "2.jpg", "3.jpg", "Taken.jpg", "x.jpg", "Trip/1.jpg"]);
    // Two that want each other's names stay as they are.
    let items = json!([{"id": one, "was": "2.jpg", "name": "3.jpg"}, {"id": two, "was": "3.jpg", "name": "2.jpg"}]);
    let result = rig.done(json!({"cmd": "rename_all", "items": items}));
    assert_eq!((&result["copied"], result["failed"].as_array().unwrap().len()), (&json!(0), 2), "{result}");
}

#[test]
fn finds_photos_wherever_they_are_and_makes_previews() {
    let mut rig = Rig::new(|p| {
        for dir in ["DCIM/Camera", "DCIM/.thumbnails", "Pictures/Instagram", "Android/media/chat/Media/Chat Stickers", "Music"] {
            fs::create_dir_all(p.join(dir)).unwrap();
        }
        for file in ["DCIM/Camera/a.jpg", "Pictures/Instagram/b.png", "Android/media/chat/Media/c.jpg"] {
            fs::write(p.join(file), b"picture").unwrap();
        }
        fs::write(p.join("DCIM/.thumbnails/hidden.jpg"), b"x").unwrap();
        fs::write(p.join("Music/song.mp3"), b"x").unwrap();
        fs::write(p.join("Android/media/chat/Media/Chat Stickers/s.webp"), b"x").unwrap();
    });
    let id = rig.ask(json!({"cmd": "gather", "roots": ["dcim", "Pictures", "Missing/Folder", "Android/media/chat/Media"]}));
    let (answer, events) = rig.answer(id);
    assert_eq!(answer["type"], "done", "{answer}");
    let found: Vec<Value> = events
        .iter()
        .filter(|e| e["id"] == id)
        .flat_map(|e| e["items"].as_array().unwrap().clone())
        .collect();
    let from: Vec<_> = events.iter().filter(|e| e["id"] == id).map(|e| e["folder"].as_str().unwrap()).collect();
    assert!(from.contains(&"Pictures/Instagram") && from.contains(&"dcim/Camera"), "{from:?}");
    let mut names: Vec<_> = found.iter().map(|i| i["name"].as_str().unwrap()).collect();
    names.sort();
    assert_eq!(names, ["a.jpg", "b.png", "c.jpg"]);
    let dest = rig.mac.path().join("preview");
    rig.done(json!({"cmd": "thumb", "item": found[0]["id"], "dest": dest}));
    assert!(fs::metadata(&dest).unwrap().len() > 0);
}

#[test]
fn reads_chosen_folders_whole_and_keeps_their_shape() {
    let mut rig = Rig::new(|p| {
        for file in ["Pictures/.trash/x.jpg", "Pictures/a.jpg", "Work/.notes/n.txt", "Work/Stickers/s.webp", "Work/plan.pdf", "Pictures/Raw/.r/r.dng"] {
            fs::create_dir_all(p.join(file).parent().unwrap()).unwrap();
            fs::write(p.join(file), file).unwrap();
        }
    });
    let id = rig.ask(json!({"cmd": "gather", "roots": ["Pictures"], "whole": ["Work", "Pictures/Raw", "Gone"]}));
    let (answer, events) = rig.answer(id);
    assert_eq!((&answer["result"]["missed"], &answer["result"]["skipped"]), (&json!(false), &json!(0)), "{answer}");
    let mut found = Vec::new();
    for e in events.iter().filter(|e| e["id"] == id) {
        for i in e["items"].as_array().unwrap() {
            found.push((format!("{}/{}", e["folder"].as_str().unwrap(), i["name"].as_str().unwrap()), i["id"].as_u64().unwrap()));
        }
    }
    found.sort();
    let names: Vec<_> = found.iter().map(|f| f.0.as_str()).collect();
    assert_eq!(names, ["Pictures/Raw/.r/r.dng", "Pictures/a.jpg", "Work/.notes/n.txt", "Work/Stickers/s.webp", "Work/plan.pdf"]);
    let dest = rig.mac.path().join("Backup");
    let items = json!([{"id": found[2].1, "to": "Work/.notes"}, {"id": found[4].1, "to": "Work/../.."}]);
    rig.done(json!({"cmd": "get", "items": items, "dest": dest}));
    assert_eq!(tree(rig.mac.path()), ["Backup", "Backup/Work", "Backup/Work/.notes", "Backup/Work/.notes/n.txt", "Backup/Work/_", "Backup/Work/_/_", "Backup/Work/_/_/plan.pdf"]);
}

#[test]
fn previews_a_long_video_without_reading_it_all() {
    let size = 2u64 << 30;
    let index: Vec<u8> = [&(5_000_008u32.to_be_bytes())[..], b"moov", &vec![7u8; 5_000_000]].concat();
    let at = size - index.len() as u64;
    let mut rig = Rig::new(|p| {
        let path = p.join("film.mp4");
        sparse(path.clone(), size);
        let f = fs::File::options().write(true).open(path).unwrap();
        use std::os::unix::fs::FileExt;
        f.write_all_at(b"\0\0\0\x20ftyp", 0).unwrap();
        f.write_all_at(&((at - 32) as u32).to_be_bytes(), 32).unwrap();
        f.write_all_at(b"mdatfirst frame", 36).unwrap();
        f.write_all_at(&index, at).unwrap();
    });
    let film = rig.find("film.mp4");
    let dest = rig.mac.path().join("preview");
    let result = rig.done(json!({"cmd": "thumb", "item": film, "dest": dest}));
    assert_eq!(result["video"], true);
    use std::os::unix::fs::{FileExt, MetadataExt};
    let (f, mut end, mut start) = (fs::File::open(&dest).unwrap(), vec![0; index.len()], [0; 15]);
    f.read_exact_at(&mut end, at).unwrap();
    f.read_exact_at(&mut start, 36).unwrap();
    assert_eq!((end == index, &start), (true, b"mdatfirst frame"));
    let meta = f.metadata().unwrap();
    assert!(meta.len() == size && meta.blocks() * 512 < 40 << 20, "only the needed parts are stored");
}

#[test]
fn backs_up_into_folders_and_reports_each_file() {
    let mut rig = Rig::new(|p| {
        fs::create_dir_all(p.join("Pics/In")).unwrap();
        fs::write(p.join("a.jpg"), b"first").unwrap();
        fs::write(p.join("Pics/In/b.jpg"), b"second").unwrap();
    });
    // As if the phone had renumbered b.jpg since it was listed.
    let (a, b) = (rig.find("a.jpg"), 888_888);
    let dest = rig.mac.path().join("Backup/Pixel");
    let pick = |id: u64, name: &str, size: u64, to: &str| json!({"id": id, "to": to, "known": {"name": name, "size": size, "modified": 1_700_000_000, "path": "Pics/In"}});
    let id = rig.ask(json!({"cmd": "get", "dest": dest, "items": [pick(a, "a.jpg", 5, "2026-11"), pick(b, "b.jpg", 6, "2026-12"), pick(999_999, "gone.jpg", 5, "2026-12")]}));
    let (answer, events) = rig.answer(id);
    assert_eq!((&answer["result"]["copied"], answer["result"]["failed"].as_array().unwrap().len()), (&json!(2), 1), "{answer}");
    let saved: Vec<_> = events.iter().filter(|e| e["type"] == "saved").map(|e| e["item"].as_u64().unwrap()).collect();
    assert_eq!(saved, [a, b], "only files that really arrived");
    assert_eq!(tree(&dest), ["2026-11", "2026-11/a.jpg", "2026-12", "2026-12/b.jpg"]);
    assert_eq!(fs::read(dest.join("2026-12/b.jpg")).unwrap(), b"second");
    assert_eq!(fs::metadata(dest.join("2026-11/a.jpg")).unwrap().modified().unwrap(), UNIX_EPOCH + Duration::from_secs(1_700_000_000));
}

#[test]
fn a_changing_phone_never_passes_for_an_empty_one() {
    use std::sync::{Arc, atomic::{AtomicU64, Ordering}};
    const STOP: u64 = 0;
    let mut rig = Rig::new(|p| {
        for dir in ["DCIM/Camera", "DCIM/Busy"] {
            fs::create_dir_all(p.join(dir)).unwrap();
            for i in 0..150 {
                fs::write(p.join(format!("{dir}/keep{i}.jpg")), b"x").unwrap();
            }
        }
    });
    let (busy, pause) = (rig.phone.path().join("DCIM/Busy"), Arc::new(AtomicU64::new(1)));
    let pace = pause.clone();
    let churn = std::thread::spawn(move || {
        for i in 0.. {
            let path = busy.join(format!("tmp{}.jpg", i % 40));
            let _ = fs::remove_file(&path);
            let _ = fs::write(&path, b"y");
            match pace.load(Ordering::Relaxed) {
                STOP => break,
                wait => std::thread::sleep(Duration::from_millis(wait)),
            }
        }
    });
    let mut whole = 0;
    // First far busier than any phone, where honesty is all that's asked. Then busy but believable.
    for search in 0..40 {
        if search == 8 {
            pause.store(250, Ordering::Relaxed);
            whole = 0;
        }
        let id = rig.ask(json!({"cmd": "gather", "roots": ["DCIM"]}));
        let (answer, events) = rig.answer(id);
        assert_eq!(answer["type"], "done", "{answer}");
        let kept = events
            .iter()
            .filter(|e| e["id"] == id && e["type"] == "items")
            .flat_map(|e| e["items"].as_array().unwrap())
            .filter(|i| i["name"].as_str().unwrap().starts_with("keep"))
            .count();
        if answer["result"]["missed"] == false {
            assert_eq!(kept, 300, "photos went missing without a word");
            whole += 1;
        }
    }
    pause.store(STOP, Ordering::Relaxed);
    churn.join().unwrap();
    assert!(whole >= 26, "only {whole} of 32 searches finished");
}

/// Everything from now on until this kind of event for this request.
fn wait_for(rig: &Rig, id: u64, kind: &str) -> Vec<Value> {
    let mut seen = Vec::new();
    loop {
        let e = rig.event();
        let found = e["id"] == id && e["type"] == kind;
        assert!(found || e["id"] != id || (e["type"] != "error" && e["type"] != "done"), "no {kind}: {e}");
        seen.push(e);
        if found {
            return seen;
        }
    }
}

#[test]
fn a_paused_copy_to_the_mac_waits_lets_others_go_and_finishes_whole() {
    let mut rig = Rig::new(|p| {
        landmarks(&p.join("big.mov"), 1 << 30);
        fs::write(p.join("small.txt"), b"small").unwrap();
    });
    let (big, small, mac) = (rig.find("big.mov"), rig.find("small.txt"), rig.mac.path().to_path_buf());
    let copy = rig.ask(json!({"cmd": "get", "items": [{"id": big}], "dest": mac}));
    rig.wait_for_progress(copy);
    writeln!(rig.stdin, "{}", json!({"pause": copy})).unwrap();
    wait_for(&rig, copy, "paused");
    std::thread::sleep(Duration::from_millis(300));
    assert!(rig.events.try_iter().all(|e| e["id"] != copy), "it moved while paused");
    // Another copy doesn't have to wait behind it, and folders still open.
    rig.done(json!({"cmd": "get", "items": [{"id": small}], "dest": mac}));
    assert_eq!(rig.list(None).len(), 2);
    writeln!(rig.stdin, "{}", json!({"resume": copy})).unwrap();
    let (answer, _) = rig.answer(copy);
    assert_eq!(answer["result"]["copied"], 1, "{answer}");
    assert!(same(&mac.join("big.mov"), &rig.phone.path().join("big.mov")));
}

#[test]
fn a_paused_copy_to_the_phone_can_be_resumed_or_cancelled() {
    let mut rig = Rig::new(|_| {});
    let from = rig.mac.path().join("film.mp4");
    landmarks(&from, 2 << 30);
    for finish in [true, false] {
        let copy = rig.ask(json!({"cmd": "put", "paths": [from]}));
        rig.wait_for_progress(copy);
        writeln!(rig.stdin, "{}", json!({"pause": copy})).unwrap();
        wait_for(&rig, copy, "paused");
        writeln!(rig.stdin, "{}", json!({if finish { "resume" } else { "cancel" }: copy})).unwrap();
        let (answer, _) = rig.answer(copy);
        assert_eq!(answer["type"], if finish { "done" } else { "error" }, "{answer}");
    }
    assert_eq!(tree(rig.phone.path()), ["film.mp4"], "the cancelled one leaves nothing");
    assert!(same(&from, &rig.phone.path().join("film.mp4")));
}

#[test]
fn a_waiting_copy_can_go_first_or_be_dropped() {
    let mut rig = Rig::new(|p| {
        sparse(p.join("big.mov"), 6 << 30);
        for name in ["a", "b", "c"] {
            fs::write(p.join(name), name).unwrap();
        }
    });
    let mac = rig.mac.path().to_path_buf();
    let ids = ["big.mov", "a", "b", "c"].map(|name| rig.find(name));
    let [big, a, b, c] = ids.map(|item| rig.ask(json!({"cmd": "get", "items": [{"id": item}], "dest": mac})));
    rig.wait_for_progress(big);
    std::thread::sleep(Duration::from_millis(200));
    writeln!(rig.stdin, "{}", json!({"front": c})).unwrap();
    writeln!(rig.stdin, "{}", json!({"cancel": b})).unwrap();
    let (answer, before) = rig.answer(b);
    assert_eq!(answer["cancelled"], true, "{answer}");
    assert!(before.iter().all(|e| e["type"] != "done"), "the big copy ended too soon to tell");
    writeln!(rig.stdin, "{}", json!({"cancel": big})).unwrap();
    let (answer, before) = rig.answer(a);
    assert_eq!(answer["type"], "done", "{answer}");
    assert!(before.iter().any(|e| e["id"] == c && e["type"] == "done"), "c goes before a");
    assert_eq!(tree(&mac), ["a", "c"]);
}

#[test]
fn reads_the_whole_phone_and_says_what_it_could_not() {
    let fill = |p: &Path| {
        fs::create_dir_all(p.join("A/B/.hidden")).unwrap();
        for name in ["top.txt", "A/a.txt", "A/B/b.txt", "A/B/.hidden/c.txt", "A/B/bad.jpg"] {
            fs::write(p.join(name), name).unwrap();
        }
    };
    let mut rig = Rig::with(fill, Some("A/B/bad.jpg"));
    let id = rig.ask(json!({"cmd": "walk"}));
    let (answer, events) = rig.answer(id);
    assert_eq!(answer["type"], "done", "{answer}");
    let mut found: Vec<_> = events
        .iter()
        .filter(|e| e["id"] == id)
        .map(|e| {
            let names: Vec<_> = e["items"].as_array().unwrap().iter().map(|i| i["name"].as_str().unwrap()).collect();
            (e["folder"].as_str().unwrap(), e["parent"].is_null(), names.len(), e["missed"] == true)
        })
        .collect();
    found.sort();
    // The pretend phone lists the top folder by listing everything, so that one is unsure as well.
    found[0].3 = false;
    assert_eq!(found, [("", true, 2, false), ("A", false, 2, false), ("A/B", false, 2, true), ("A/B/.hidden", false, 1, false)]);
}

#[test]
fn reading_the_phone_waits_for_a_copy() {
    let mut rig = Rig::new(|p| {
        sparse(p.join("big.mov"), 6 << 30);
        fs::create_dir(p.join("A")).unwrap();
    });
    let (big, mac) = (rig.find("big.mov"), rig.mac.path().to_path_buf());
    let copy = rig.ask(json!({"cmd": "get", "items": [{"id": big}], "dest": mac}));
    rig.wait_for_progress(copy);
    let walk = rig.ask(json!({"cmd": "walk"}));
    let start = Instant::now();
    while start.elapsed() < Duration::from_millis(400) {
        let e = rig.event();
        assert!(e["id"] != walk, "it read while copying: {e}");
        assert!(e["type"] != "done", "the copy ended too soon to tell");
    }
    writeln!(rig.stdin, "{}", json!({"cancel": copy})).unwrap();
    wait_for(&rig, walk, "done");
}

#[test]
fn a_copy_to_the_mac_goes_on_after_the_cable_was_pulled() {
    let mut rig = Rig::new(|p| {
        fs::create_dir_all(p.join("Trip/Day 1")).unwrap();
        landmarks(&p.join("Trip/Day 1/big.mov"), 2 << 30);
        fs::write(p.join("Trip/after.txt"), b"after").unwrap();
        fs::write(p.join("last.txt"), b"last").unwrap();
    });
    let mac = rig.mac.path().to_path_buf();
    let items = json!([{"id": rig.find("Trip")}, {"id": rig.find("last.txt")}]);
    let copy = rig.ask(json!({"cmd": "get", "items": items, "dest": mac}));
    let behind = rig.ask(json!({"cmd": "get", "items": [items[1]], "dest": mac}));
    while { let e = rig.event(); !(e["id"] == copy && e["type"] == "progress" && e["bytes"].as_u64() > Some(100 << 20)) } {}
    rig.cable(false);
    let before = wait_for(&rig, copy, "waiting");
    let reached = before.iter().filter(|e| e["id"] == copy).filter_map(|e| e["bytes"].as_u64()).max().unwrap_or(0);
    rig.cable(true);
    wait_for(&rig, copy, "back");
    let (answer, events) = rig.answer(copy);
    assert_eq!((&answer["result"]["copied"], &answer["result"]["failed"]), (&json!(3), &json!([])), "{answer}");
    let first = events.iter().filter(|e| e["id"] == copy).find_map(|e| e["bytes"].as_u64()).unwrap();
    assert!(first >= reached, "it started over: {first} after {reached}");
    assert!(same(&mac.join("Trip/Day 1/big.mov"), &rig.phone.path().join("Trip/Day 1/big.mov")));
    assert_eq!(fs::read(mac.join("last.txt")).unwrap(), b"last");
    // What it asked for was numbered by a phone that has numbered everything again since.
    assert_eq!(rig.answer(behind).0["type"], "error");
    assert_eq!(tree(&mac), ["Trip", "Trip/Day 1", "Trip/Day 1/big.mov", "Trip/after.txt", "last.txt"]);
}

#[test]
fn a_move_goes_on_after_the_cable_was_pulled() {
    let mut rig = Rig::new(|p| {
        fs::create_dir(p.join("Trip")).unwrap();
        landmarks(&p.join("Trip/big.mov"), 1 << 30);
        fs::write(p.join("other.txt"), b"other").unwrap();
    });
    let keep = rig.mac.path().join("keep.mov");
    landmarks(&keep, 1 << 30);
    let mac = rig.mac.path().join("to");
    let trip = rig.find("Trip");
    let copy = rig.ask(json!({"cmd": "get", "items": [{"id": trip}], "dest": mac, "remove": true}));
    rig.wait_for_progress(copy);
    rig.cable(false);
    wait_for(&rig, copy, "waiting");
    rig.cable(true);
    let (answer, _) = rig.answer(copy);
    assert_eq!((&answer["result"]["copied"], &answer["result"]["failed"]), (&json!(1), &json!([])), "{answer}");
    assert!(same(&mac.join("Trip/big.mov"), &keep));
    assert_eq!(tree(rig.phone.path()), ["other.txt"]);
}

#[test]
fn a_copy_to_the_phone_goes_on_after_the_cable_was_pulled() {
    let mut rig = Rig::new(|p| fs::create_dir(p.join("Movies")).unwrap());
    let from = rig.mac.path().join("New");
    fs::create_dir(&from).unwrap();
    landmarks(&from.join("film.mp4"), 2 << 30);
    fs::write(from.join("note.txt"), b"note").unwrap();
    let parent = rig.find("Movies");
    let copy = rig.ask(json!({"cmd": "put", "paths": [from], "parent": parent}));
    while { let e = rig.event(); !(e["id"] == copy && e["type"] == "progress" && e["file"] == "film.mp4" && e["bytes"].as_u64() > Some(100 << 20)) } {}
    rig.cable(false);
    wait_for(&rig, copy, "waiting");
    rig.cable(true);
    let (answer, _) = rig.answer(copy);
    assert_eq!((&answer["result"]["copied"], &answer["result"]["failed"]), (&json!(2), &json!([])), "{answer}");
    assert_eq!(tree(rig.phone.path()), ["Movies", "Movies/New", "Movies/New/film.mp4", "Movies/New/note.txt"], "with nothing half-finished");
    assert!(same(&from.join("film.mp4"), &rig.phone.path().join("Movies/New/film.mp4")));
}

#[test]
fn a_file_someone_else_put_there_meanwhile_is_left_alone() {
    let mut rig = Rig::new(|_| {});
    let (from, phone) = (rig.mac.path().join("film.mp4"), rig.phone.path().to_path_buf());
    landmarks(&from, 2 << 30);
    let copy = rig.ask(json!({"cmd": "put", "paths": [from]}));
    rig.wait_for_progress(copy);
    rig.cable(false);
    wait_for(&rig, copy, "waiting");
    fs::write(phone.join("film.mp4"), b"not Scoot's").unwrap();
    rig.cable(true);
    let (answer, _) = rig.answer(copy);
    assert_eq!(answer["result"]["copied"], 1, "{answer}");
    assert_eq!(fs::read(phone.join("film.mp4")).unwrap(), b"not Scoot's");
    assert!(same(&from, &phone.join("film 2.mp4")));
}

#[test]
fn a_copy_waiting_for_the_phone_can_be_paused_cancelled_or_quit() {
    let mut rig = Rig::new(|p| landmarks(&p.join("big.mov"), 1 << 30));
    let mac = rig.mac.path().to_path_buf();
    let start = |rig: &mut Rig| {
        let copy = json!({"cmd": "get", "items": [{"id": rig.find("big.mov")}], "dest": mac});
        let copy = rig.ask(copy);
        rig.wait_for_progress(copy);
        copy
    };
    let reconnect = |rig: &mut Rig| {
        rig.cable(true);
        loop {
            let e = rig.event();
            if let Some(d) = e["devices"].as_array().and_then(|d| d.iter().find(|d| d["state"] == "ready")) {
                rig.device = d["id"].as_str().unwrap().into();
                break;
            }
        }
    };
    let copy = start(&mut rig);
    rig.cable(false);
    wait_for(&rig, copy, "waiting");
    writeln!(rig.stdin, "{}", json!({"cancel": copy})).unwrap();
    assert_eq!(rig.answer(copy).0["cancelled"], true);
    assert_eq!(tree(&mac), Vec::<String>::new());
    reconnect(&mut rig);

    // Paused first, then unplugged: still paused once the phone is back.
    let copy = start(&mut rig);
    writeln!(rig.stdin, "{}", json!({"pause": copy})).unwrap();
    wait_for(&rig, copy, "paused");
    rig.cable(false);
    wait_for(&rig, copy, "waiting");
    rig.cable(true);
    wait_for(&rig, copy, "paused");
    writeln!(rig.stdin, "{}", json!({"resume": copy})).unwrap();
    assert_eq!(rig.answer(copy).0["result"]["copied"], 1);
    assert!(same(&mac.join("big.mov"), &rig.phone.path().join("big.mov")));
    fs::remove_file(mac.join("big.mov")).unwrap();
    let devices = rig.ask(json!({"cmd": "list", "parent": null}));
    if rig.answer(devices).0["type"] == "error" {
        rig.cable(false);
        std::thread::sleep(Duration::from_secs(2));
        rig.events.try_iter().for_each(drop);
        reconnect(&mut rig);
    }

    // Closing the engine's input is how the app quits.
    let copy = start(&mut rig);
    rig.cable(false);
    wait_for(&rig, copy, "waiting");
    let mut other = Command::new("true").stdin(Stdio::piped()).spawn().unwrap();
    rig.stdin = other.stdin.take().unwrap();
    other.wait().unwrap();
    assert!(rig.child.wait().unwrap().success());
    assert_eq!(tree(&mac), Vec::<String>::new());
}
