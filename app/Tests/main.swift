// Exercises the app's real code against a pretend phone, without showing a window. Run with ./test.sh
import AppKit
import CoreImage
import CryptoKit
import Network

let files = FileManager.default
let phone = URL(filePath: ProcessInfo.processInfo.environment["MTP_PRETEND_PHONE"]!)
let mac = phone.deletingLastPathComponent().appending(path: "mac", directoryHint: .isDirectory)
var failures = 0

func check(_ passed: Bool, _ what: String) {
    print(passed ? "ok    \(what)" : "FAIL  \(what)")
    if !passed { failures += 1 }
}
func until(_ what: String, seconds: Double = 15, _ done: () -> Bool) async {
    let end = Date().addingTimeInterval(seconds)
    while !done(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
    check(done(), what)
}
func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

/// Everything under a folder, except hidden files.
func tree(_ folder: URL) -> [String] {
    let all = files.enumerator(atPath: folder.path)?.compactMap { $0 as? String } ?? []
    return all.filter { !($0 as NSString).lastPathComponent.hasPrefix(".") && !$0.hasSuffix("-01") && !$0.hasSuffix("-02") }.sorted()
}

/// Reads a code back the way a phone would.
func read(_ image: CIImage) -> String? {
    let found = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])?.features(in: image)
    return (found?.first as? CIQRCodeFeature)?.messageString
}

/// The code has an icon over its middle. It must still scan when small, blurred, tilted or dim.
func codesScan() {
    var missed: [String] = []
    for _ in 0..<12 {
        let link = Ticket().link, icon = NSWorkspace.shared.icon(for: .application)
        icon.size = NSSize(width: 512, height: 512)
        guard let drawn = Wireless.draw(link, icon: icon)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return check(false, "a code can be drawn") }
        let white = CIImage(color: .white), code = CIImage(cgImage: drawn), wide = code.extent.insetBy(dx: -60, dy: -60)
        let clean = code.composited(over: white).cropped(to: wide)
        let shrink = CGAffineTransform(scaleX: 170 / wide.width, y: 170 / wide.width)
        let tilt = clean.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(x: 90, y: 860), "inputTopRight": CIVector(x: 800, y: 780), "inputBottomRight": CIVector(x: 840, y: 60), "inputBottomLeft": CIVector(x: 30, y: 0)])
        let views: [(String, CIImage)] = [
            ("plain", clean), ("small", clean.transformed(by: shrink)), ("blurred", clean.clampedToExtent().applyingGaussianBlur(sigma: 6).cropped(to: wide)),
            ("turned", clean.transformed(by: .init(rotationAngle: 0.5)).composited(over: white).cropped(to: CGRect(x: -900, y: -300, width: 2400, height: 2400))),
            ("tilted", tilt.composited(over: white).cropped(to: CGRect(x: -80, y: -80, width: 1050, height: 1050))),
            ("dim", clean.applyingFilter("CIColorControls", parameters: ["inputContrast": 0.35, "inputBrightness": -0.25])),
        ]
        for (name, view) in views where read(view) != link { missed.append(name) }
    }
    check(missed.isEmpty, "the code scans with the icon on it, even in poor conditions \(missed.isEmpty ? "" : "\(missed)")")
}

func smallThings() {
    codesScan()
    let albums = ["DCIM/Camera": "Camera", "DCIM": "Camera", "DCIM/100ANDRO": "Camera", "DCIM/Screenshots": "Screenshots",
                  "Pictures/Instagram": "Instagram", "pictures/reddit/saved": "Reddit", "Download/x": "Downloads", "Movies": "Movies", "DCIM/MyAlbums/Goa Trip": "Goa Trip",
                  "Android/media/com.whatsapp/WhatsApp/Media/WhatsApp Images/Sent": "WhatsApp"]
    for (path, name) in albums where Browser.album(path) != name { check(false, "\(path) is \(Browser.album(path)), not \(name)") }
    check(Pattern(seed: 7, kind: .tiles) == Pattern(seed: 7, kind: .tiles), "a pattern stays the same between drawings")
    var shown = [Pattern.random()]
    for _ in 0..<400 { shown.append(.random(after: shown.last)) }
    check(Set(shown.map(\.seed)).count == shown.count, "and none ever comes back")
    check(zip(shown, shown.dropFirst()).allSatisfy { abs(remainder($0.hue - $1.hue, 360)) >= 50 }, "with new colours each time")
    check(shown.indices.dropFirst(4).allSatisfy { i in !shown[i - 4..<i].contains { $0.kind == shown[i].kind } }, "and a design not seen in the last four")
    // Pour in bursts, as real copies arrive, and watch the surface.
    let water = Liquid.Water()
    var levels: [Double] = [], poured = 0.0
    for frame in 0..<1200 {
        if frame.isMultiple(of: 60) { poured = min(1, poured + 0.0625) }
        levels.append(water.flow(to: poured, at: Double(frame) / 60).level)
    }
    let steps = zip(levels, levels.dropFirst()).map { $1 - $0 }
    check(steps.allSatisfy { $0 > -1e-9 && $0 < 0.01 }, "the liquid only rises, without jumps")
    check(abs(levels.last! - 1) < 0.001, "and fills right to the top")
    let big = (1...4).map { Item(id: $0, name: "\($0)", folder: false, size: 3_000_000_000, modified: 0) }
    check(Backup.fitting(big, in: 12_000_000_000).count == 2, "a backup leaves the Mac 5 GB of room")
    check(Backup.fitting(big, in: 1_000).isEmpty, "and doesn't start without it")
    let launch = Arrival.job["LaunchEvents"] as? [String: Any]
    check(PropertyListSerialization.propertyList(Arrival.job, isValidFor: .xml) && launch != nil, "the auto-open setting is valid")
}

/// A pretend phone sends over the network, honestly and not.
func overWiFi(_ browser: Browser) async throws {
    check(Channel.d2dSalt.first == 0x82 && Channel.d2dSalt.last == 0x10 && Channel.messageSalt.first == 0xBF, "Quick Share constants match the published ones")
    for _ in 0..<2000 { _ = try? Fields(randomData(.random(in: 0...60))) }
    let inbox = mac.appending(path: "inbox", directoryHint: .isDirectory)
    try files.createDirectory(at: inbox, withIntermediateDirectories: true)
    let wireless = Wireless(browser, folder: inbox)
    wireless.start()
    await until("shows up on the network") { wireless.visible && wireless.receiver.port != 0 }
    let here = NWEndpoint.hostPort(host: "127.0.0.1", port: .init(rawValue: wireless.receiver.port)!)
    func contents() -> [String] { ((try? files.contentsOfDirectory(atPath: inbox.path)) ?? []).sorted() }
    /// Sends, answers the question, and waits for it all to settle.
    func send(_ list: [(String, Data)], text: String? = nil, _ trick: PretendPhone.Trick = .none, answer: Bool? = true) async -> (done: Bool, matched: Bool) {
        let phone = PretendPhone(here)
        var done: Bool?, matched = false
        Task { let ok = (try? await phone.send(list, text: text, trick: trick)) ?? false; done = ok }
        let end = Date().addingTimeInterval(15)
        while done == nil, Date() < end {
            if let request = wireless.request, let answer { matched = request.offer.pin == phone.pin && request.offer.from == "Test phone 📱"; wireless.reply(answer) }
            try? await Task.sleep(for: .milliseconds(10))
        }
        while !browser.active.isEmpty, Date() < end { try? await Task.sleep(for: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(100))
        return (done ?? false, matched)
    }
    let photo = randomData(9_000_001)
    let first = await send([("photo.jpg", photo), ("empty.txt", Data())])
    check(first.done && (try? Data(contentsOf: inbox.appending(path: "photo.jpg"))) == photo, "a photo sent over Wi-Fi arrives whole")
    check(first.matched, "with the same PIN on both sides")
    check((try? inbox.appending(path: "photo.jpg").resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties) != nil, "and is marked as a download")
    check(browser.transfers.last?.outcome.paths?.count == 2, "and shows in the progress bar")
    _ = await send([("photo.jpg", Data("two".utf8)), ("../../../evil.txt", Data("x".utf8))])
    let before = contents()
    check(before == ["_.._.._evil.txt", "empty.txt", "photo 2.jpg", "photo.jpg"], "nothing is replaced and names can't escape: \(before)")
    var fooled = false
    for trick in [PretendPhone.Trick.tooBig, .tampered, .unasked, .endless] { if await send([("bad.bin", randomData(2_000_000))], trick).done { fooled = true } }
    check(!fooled && contents() == before, "a dishonest sender gets nowhere")
    let no = await send([("no.jpg", photo)], answer: false)
    check(!no.done && contents() == before, "declining saves nothing")
    // Never the real clipboard.
    Wireless.clipboard = .withUniqueName()
    let text = await send([], text: "https://example.com/é")
    check(text.done && Wireless.clipboard.string(forType: .string) == "https://example.com/é" && contents() == before, "a shared link goes to the clipboard")
    // Cancel part-way with the X button.
    let big = PretendPhone(here)
    Task { _ = try? await big.send([("huge.bin", Data(count: 60_000_000))]) }
    await until("a big one asks") { wireless.request != nil }
    wireless.reply(true)
    browser.active.first?.cancel()
    await until("cancelling stops it") { browser.active.isEmpty }
    try? await Task.sleep(for: .milliseconds(200))
    check(contents() == before, "and leaves nothing behind")
    let again = await send([("after.jpg", photo)])
    check(again.done, "and the next one still works")
    wireless.stop()
    browser.transfers = []
}

/// Sends to pretend phones that scanned the code: visible, hidden, unwilling, or someone else's.
func toAPhone(_ browser: Browser) async throws {
    let box = mac.appending(path: "send"), inside = box.appending(path: "Folder/Deep"), far = mac.appending(path: "far")
    try files.createDirectory(at: inside, withIntermediateDirectories: true)
    let photo = randomData(3_000_001)
    try photo.write(to: box.appending(path: "photo é.jpg")); try Data().write(to: box.appending(path: "empty.txt"))
    try Data(count: 40_000_000).write(to: inside.appending(path: "film.mp4")); try Data("x".utf8).write(to: inside.appending(path: ".hidden"))
    let wireless = Wireless(browser)
    /// What a phone announces after scanning a link.
    func scan(_ link: String, hidden: Bool) -> (Data, P256.Signing.PublicKey) {
        var text = String(link.split(separator: "=")[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        let raw = Data(base64Encoded: text)!, key = SymmetricKey(data: raw)
        let token = HKDF<SHA256>.deriveKey(inputKeyMaterial: key, salt: Data(), info: Data("advertisingContext".utf8), outputByteCount: 16).withUnsafeBytes { Data($0) }
        let nameKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: key, salt: Data(), info: Data("encryptionKey".utf8), outputByteCount: 16)
        let plain = endpointInfo("Seen phone", type: 1)
        let secret = try! AES.GCM.seal(Data("Hidden phone".utf8), using: nameKey, authenticating: token).combined!
        let info = hidden ? Data([plain[0] | 0x10]) + plain[1..<17] + Data([1, UInt8(secret.count)]) + secret : plain + Data([1, 16]) + token
        return (info, try! P256.Signing.PublicKey(compressedRepresentation: raw.dropFirst(2)))
    }
    func phone(_ info: Data, _ key: P256.Signing.PublicKey, says yes: Bool) throws -> (Receiver, () -> Bool) {
        let receiver = Receiver(folder: far), signed = Flag()
        receiver.proof = { signature, auth in if let s = try? P256.Signing.ECDSASignature(rawRepresentation: signature), key.isValidSignature(s, for: auth) { signed.on = true } }
        receiver.ask = { _, answer in answer(yes) }
        try receiver.start(name: "x", announcing: info)
        return (receiver, { signed.on })
    }
    for hidden in [false, true] {
        try? files.removeItem(at: far)
        try files.createDirectory(at: far, withIntermediateDirectories: true)
        wireless.send([box.appending(path: "photo é.jpg"), box.appending(path: "empty.txt"), box.appending(path: "Folder")])
        check(wireless.outbox?.files.count == 3 && wireless.outbox?.code != nil, "shows a code for the files, and those inside folders")
        let (info, key) = scan(wireless.link!, hidden: hidden), (receiver, signed) = try phone(info, key, says: true)
        await until("a \(hidden ? "hidden" : "visible") phone that scans it gets them") { browser.transfers.last?.state == .finished }
        check(wireless.outbox == nil && browser.transfers.last?.headline?.hasSuffix(hidden ? "Hidden phone" : "Seen phone") == true && signed(), "by name, and with proof of who sent them")
        check((try? Data(contentsOf: far.appending(path: "photo é.jpg"))) == photo && (try? Data(contentsOf: far.appending(path: "film.mp4")).count) == 40_000_000, "and they arrive whole")
        receiver.stop(); browser.transfers = []
    }
    wireless.send([box.appending(path: "photo é.jpg")])
    let (other, otherKey) = scan(Ticket().link, hidden: true), (stranger, _) = try phone(other, otherKey, says: true)
    try await Task.sleep(for: .seconds(2))
    check(wireless.outbox?.stage == .scan && browser.active.isEmpty, "a phone that scanned another code is left alone")
    stranger.stop()
    let (info, key) = scan(wireless.link!, hidden: false), (grumpy, _) = try phone(info, key, says: false)
    await until("a phone that declines is reported") { if case .failed = wireless.outbox?.stage { true } else { false } }
    grumpy.stop(); wireless.closeOutbox()
    check(wireless.outbox == nil && browser.active.isEmpty, "and the panel closes")
}
nonisolated final class Flag: @unchecked Sendable { var on = false }

func run() async throws {
    let settings = "local.scoot.tests"
    Backup.store = UserDefaults(suiteName: settings)!
    smallThings()
    try files.createDirectory(at: phone.appending(path: "DCIM/Best"), withIntermediateDirectories: true)
    try files.createDirectory(at: mac.appending(path: "Album"), withIntermediateDirectories: true)
    try "one".write(to: phone.appending(path: "one.txt"), atomically: false, encoding: .utf8)
    try "two".write(to: phone.appending(path: "two.txt"), atomically: false, encoding: .utf8)
    try "best".write(to: phone.appending(path: "DCIM/Best/b.jpg"), atomically: false, encoding: .utf8)
    try "more".write(to: phone.appending(path: "DCIM/Best/c.jpg"), atomically: false, encoding: .utf8)
    try "song".write(to: mac.appending(path: "Album/song.mp3"), atomically: false, encoding: .utf8)
    files.createFile(atPath: phone.appending(path: "big.mov").path, contents: nil)
    try FileHandle(forWritingTo: phone.appending(path: "big.mov")).truncate(atOffset: 8 << 30)

    let browser = Browser()
    let table = FileTable.Coordinator(browser)
    func item(_ name: String) -> Item { browser.items.first { $0.name == name }! }
    await until("connects and lists the phone") { browser.items.count == 4 }
    check(browser.screen == .home, "and starts on the home screen")
    browser.show(.files)
    let view = FileTable.Table()
    table.table = view
    view.dataSource = table
    table.show(browser.visible, selecting: [], renaming: nil)

    // Drag two files and a folder to Finder: it asks for each one on its own.
    var finished = 0, problems = 0
    for name in ["one.txt", "two.txt", "DCIM"] {
        let row = browser.visible.firstIndex { $0.name == name }!
        let promise = table.tableView(view, pasteboardWriterForRow: row) as! NSFilePromiseProvider
        let given = table.promises.filePromiseProvider(promise, fileNameForType: promise.fileType)
        table.promises.filePromiseProvider(promise, writePromiseTo: mac.appending(path: given)) { error in
            finished += 1
            if error != nil { problems += 1 }
        }
    }
    await until("dragging to Finder finishes") { finished == 3 }
    check(problems == 0, "with no errors")
    check(browser.transfers.count == 1, "as a single transfer")
    check(text(mac.appending(path: "one.txt")) == "one" && text(mac.appending(path: "DCIM/Best/b.jpg")) == "best", "with the right contents")

    // Drop a folder from Finder onto a folder on the phone.
    let board = NSPasteboard.withUniqueName()
    board.writeObjects([mac.appending(path: "Album") as NSURL])
    check(browser.receive(board, into: item("DCIM")), "accepts a drop from Finder")
    await until("and copies it into that folder") { text(phone.appending(path: "DCIM/Album/song.mp3")) == "song" }
    await until("then finishes") { browser.active.isEmpty }

    // Cancel a copy part-way, as the X button does.
    let big = browser.copyToMac([item("big.mov")], to: mac)!
    await until("a big copy makes progress") { big.bytes > 0 }
    big.task?.cancel()
    await until("cancelling ends it") { browser.active.isEmpty }
    let left = try files.contentsOfDirectory(atPath: mac.path).filter { $0.hasPrefix(".mtp") || $0.hasPrefix("big") }
    check(left.isEmpty, "and leaves nothing behind")

    // Move around.
    browser.open(item("DCIM"))
    await until("opens a folder") { Set(browser.items.map(\.name)) == ["Best", "Album"] }
    browser.back()
    check(browser.items.contains { $0.name == "one.txt" }, "going back is instant")

    // Photos are found, and anything added while looking at them goes to Download.
    browser.gather()
    await until("finds the photo") { !browser.gathering && Set(browser.photos.map(\.name)) == ["b.jpg", "c.jpg"] }

    // Pick photos by their circles, with no keys held.
    browser.show(.photos)
    let coordinator = PhotoGrid.Coordinator(browser)
    let scroll = PhotoGrid.make(browser, coordinator), grid = scroll.documentView as! PhotoGrid.Grid
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500), styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = scroll
    coordinator.show(browser.shown, selecting: [])
    window.layoutIfNeeded()
    func tick(_ i: Int) {
        let zone = PhotoGrid.Grid.checkZone(in: grid.layoutAttributesForItem(at: IndexPath(item: i, section: 0))!.frame)
        grid.mouseDown(with: NSEvent.mouseEvent(
            with: .leftMouseDown, location: grid.convert(NSPoint(x: zone.midX, y: zone.midY), to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    }
    tick(0); tick(1)
    check(browser.selected.count == 2, "circles select several photos")
    tick(0)
    check(browser.selected.map(\.id) == [browser.photos[1].id], "and take one back out")
    coordinator.toggleMonth(0)
    check(browser.selection.count == 2, "a month can be selected at once")
    coordinator.show(browser.shown.reversed(), selecting: browser.selection)
    check(grid.selectionIndexPaths.count == 2, "and a refresh keeps the selection")
    coordinator.toggleMonth(0)
    check(browser.selection.isEmpty, "and cleared again")

    // Back up, stop half-way, carry on, and find nothing left to do.
    func add(_ name: String, _ size: Int, _ date: String) throws {
        let url = phone.appending(path: name)
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        files.createFile(atPath: url.path, contents: nil)
        try FileHandle(forWritingTo: url).truncate(atOffset: UInt64(size))
        let when = try Date(date + "T12:00:00Z", strategy: .iso8601)
        try files.setAttributes([.modificationDate: when], ofItemAtPath: url.path)
    }
    try add("DCIM/Camera/new.jpg", 10, "2026-02-03")
    try add("DCIM/Camera/same.jpg", 20, "2026-01-05")
    try add("Pictures/Screenshots/same.jpg", 30, "2026-01-06")
    try add("DCIM/Camera/long.mp4", 6 << 30, "2026-01-02")
    try files.removeItem(at: phone.appending(path: "DCIM/Best"))
    browser.show(.home)
    let vault = mac.deletingLastPathComponent().appending(path: "vault", directoryHint: .isDirectory)
    try files.createDirectory(at: vault, withIntermediateDirectories: true)
    browser.backup.use(vault)
    browser.gather()
    await until("counts what is new") { !browser.gathering && browser.backup.counted && browser.backup.fresh.count == 4 }
    check(browser.albums[.photos]?.map(\.name) == ["Camera", "Screenshots"], "groups photos into albums")
    browser.show(.photos); browser.album = "Screenshots"
    check(browser.shown.map(\.size) == [30], "and shows one album at a time")
    browser.show(.home)
    let home = browser.backup.home(for: browser.device!.name)!
    browser.runBackup(browser.backup.fresh.sorted { $0.size < $1.size })
    let half = browser.active[0]
    await until("a backup gets to the long video") { half.bytes > 100_000_000 }
    half.task?.cancel()
    await until("and can be stopped") { !browser.backingUp && browser.backup.fresh.count == 1 }
    check(tree(home) == ["2026-01/same 2.jpg", "2026-01/same.jpg", "2026-02/new.jpg"], "keeping what was done, by month: \(tree(home))")
    try files.removeItem(at: phone.appending(path: "DCIM/Camera/long.mp4"))
    try add("DCIM/Camera/long.mp4", 500, "2026-01-02")
    // Moving a photo out of the backup must not bring it back.
    try files.removeItem(at: home.appending(path: "2026-02/new.jpg"))
    browser.gather()
    await until("only the rest is new") { !browser.gathering && browser.backup.fresh.map(\.name) == ["long.mp4"] }
    browser.backUp()
    await until("the next backup finishes it") { !browser.backingUp && browser.backup.fresh.isEmpty }
    check(tree(home) == ["2026-01/long.mp4", "2026-01/same 2.jpg", "2026-01/same.jpg"], "without copying anything twice: \(tree(home))")
    // A record that can't be opened must not look like a fresh start, or like a finished backup.
    let record = home.appending(path: Backup.recordName).path
    try files.setAttributes([.posixPermissions: 0], ofItemAtPath: record)
    browser.recount()
    check(!browser.backup.counted && browser.backup.fresh.isEmpty, "an unreadable record is never taken for an answer")
    try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: record)
    browser.recount()
    check(browser.backup.counted && browser.backup.fresh.isEmpty, "and is fine again once it can be read")
    browser.selection = [browser.root.first { $0.name == "one.txt" }!.id]
    browser.show(.files); browser.selection = Set(browser.items.filter { !$0.folder }.map(\.id))
    check(browser.selectedSize == browser.items.filter { !$0.folder }.reduce(0) { $0 + $1.size }, "the selection shows its size")
    browser.show(.home)

    try await overWiFi(browser)
    try await toAPhone(browser)

    // Lose the helper, as when a phone crashes it.
    let copy = browser.copyToMac([item("big.mov")], to: mac)!
    await until("copies again") { copy.bytes > 0 }
    let kill = Process()
    kill.executableURL = URL(filePath: "/usr/bin/pkill")
    kill.arguments = ["-9", "-P", "\(ProcessInfo.processInfo.processIdentifier)", "mtp-engine"]
    try kill.run()
    await until("a crash is reported") { if case .failed = copy.state { true } else { false } }
    check(try files.contentsOfDirectory(atPath: mac.path).allSatisfy { !$0.hasPrefix(".mtp") }, "and leaves nothing behind")
    await until("and the phone comes back by itself") { browser.items.contains { $0.name == "one.txt" } }
}

Task { @MainActor in
    do { try await run() } catch { check(false, "\(error)") }
    Backup.store.removeObject(forKey: "backupFolder")
    print(failures == 0 ? "All passed" : "\(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
NSApplication.shared.setActivationPolicy(.prohibited)
RunLoop.main.run()
