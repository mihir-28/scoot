// Exercises the app's real code against a pretend phone, without showing a window. Run with scripts/test.sh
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
    // The icon follows the system's theme, so try the hardest one too: solid black.
    let black = NSImage(size: NSSize(width: 512, height: 512), flipped: false) { NSColor.black.setFill(); NSBezierPath(roundedRect: $0.insetBy(dx: 50, dy: 50), xRadius: 90, yRadius: 90).fill(); return true }
    for round in 0..<12 {
        let link = Ticket().link, icon = round.isMultiple(of: 2) ? NSWorkspace.shared.icon(for: .application) : black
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
    // Help lists every shortcut there is, and no two do different things.
    let listed = Shortcut.sections.flatMap(\.rows).map { $0.caps.joined() }
    check(Shortcut.allCases.allSatisfy { s in listed.filter { $0 == s.caps.joined() }.count == 1 }, "every shortcut in the menus is in Help, once")
    check(Set(listed).count == listed.count, "and none is used twice")
    check(Topic.allCases.allSatisfy { $0 == .shortcuts || Notes.blocks($0.text).count > 3 }, "every page of Help has something to say")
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

/// Folder sizes and searching, on a phone that exists only here.
func findsThings() async throws {
    func item(_ id: Int, _ name: String, _ size: Int? = nil, in parent: Int = Index.top, at path: String = "") -> Item {
        Item(id: id, name: name, folder: size == nil, size: size ?? 0, modified: 0, path: path, parent: parent)
    }
    var folders = [Index.top: [item(1, "Trips"), item(2, "Locked"), item(3, ".cache"), item(4, "Notes.txt", 5)],
                   1: [item(11, "Goa 2024", in: 1, at: "Trips"), item(12, "map.pdf", 100, in: 1, at: "Trips")],
                   11: [item(111, "Plage é.jpg", 40, in: 11, at: "Trips/Goa 2024"), item(112, "beach.mp4", 60, in: 11, at: "Trips/Goa 2024")],
                   2: [item(21, "half.bin", 9, in: 2, at: "Locked")], 3: [item(31, "beach.tmp", 1, in: 3, at: ".cache")]]
    let sizes = Index.sizes(folders, [2])
    check(sizes == [1: 200, 11: 100, 3: 1], "folders add up, and ones that couldn't be read say nothing: \(sizes)")
    folders[11]!.append(item(1, "loop", in: 11)); check(Index.sizes(folders, [])[4] == nil, "a folder inside itself doesn't hang it"); folders[11]!.removeLast()
    func names(_ text: String, _ under: Int = Index.top, hidden: Bool = false) -> [String] { Index.find(text, in: folders, under: under, hidden: hidden).map(\.name).sorted() }
    check(names("BEACH") == ["beach.mp4"] && names("beach", hidden: true).count == 2, "search ignores case, and hidden folders unless they're shown")
    check(names("plage e") == ["Plage é.jpg"] && names("goa mp4") == ["beach.mp4"], "it ignores accents, and words can match the folder")
    check(names("notes", 1).isEmpty && names("map", 1) == ["map.pdf"] && names("  ").isEmpty, "and it can stay inside one folder")
    let now = Date().timeIntervalSince1970, day = 86_400.0
    func aged(_ id: Int, _ name: String, _ size: Int, _ days: Double?) -> Item { Item(id: id, name: name, folder: false, size: size, modified: days.map { now - $0 * day }, path: "", parent: Index.top) }
    let mixed = [Index.top: [aged(1, "Film.MP4", 2_000_000_000, 400), aged(2, "song.mp3", 20_000_000, 3), aged(3, "photo.heic", 5_000_000, 20), aged(4, "plan.pdf", 200_000_000, 100), aged(5, "undated.jpg", 0, nil), item(6, "Films")], 6: []]
    func passing(_ filter: Filter, _ text: String = "") -> [Int] { Index.find(text, filter: filter, in: mixed, under: Index.top, hidden: false).map(\.id).sorted() }
    check(Filter.Kind.allCases.map { passing(Filter(kind: $0)) } == [[3, 5], [1], [2], [4]], "files are told apart by kind")
    check(Filter.Size.allCases.map { passing(Filter(size: $0)) } == [[1, 2, 4], [1, 4], [1]], "and by size")
    check(Filter.Age.allCases.map { passing(Filter(age: $0)) } == [[2], [2, 3], [2, 3, 4], [1]], "and by date, except those without one")
    check(passing(Filter(), "film") == [1, 6] && passing(Filter(size: .tens), "film") == [1] && passing(Filter(kind: .audio, age: .older)).isEmpty, "filters and words work together, and leave out folders")
    var many: [Int: [Item]] = [:]
    for f in 0..<100 {
        let folder = f == 0 ? Index.top : f
        for n in 0..<600 { many[folder, default: []].append(item(f * 1000 + n + 1000, "IMG_\(f)_\(n).jpg", 1, in: folder)) }
        if f > 0 { many[Index.top]!.append(item(f, "Folder \(f)")) }
    }
    let start = Date(), hits = Index.find("img_42 7.jpg", in: many, under: Index.top, hidden: false).count
    check(hits == 60 && Date().timeIntervalSince(start) < 1, "60,000 files are searched in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
    let again = Date(), all = Index.find("", filter: Filter(kind: .photos, age: .older), in: many, under: Index.top, hidden: false).count
    check(all == 60_000 && Date().timeIntervalSince(again) < 1, "and filtered in \(Int(Date().timeIntervalSince(again) * 1000)) ms")
}

/// Blocks that are as big as what they stand for.
func drawsTheMap() {
    func item(_ id: Int, _ size: Int?) -> Item { Item(id: id, name: "\(id)", folder: size == nil, size: size ?? 0, modified: 0) }
    let many = (1...300).map { item($0, $0 * $0) } + [item(900, nil), item(901, nil), item(902, 0)]
    let shares = Treemap.shares(many, sizes: [900: 4_000_000])
    check(shares[0].item?.id == 900 && shares[1].item?.id == 300 && shares.last?.item == nil && shares.count <= 41, "the biggest come first, and the small ones share a block")
    check(shares.reduce(0) { $0 + $1.size } == 4_000_000 + (1...300).reduce(0) { $0 + $1 * $1 } && shares.reduce(0) { $0 + $1.count } == 301, "nothing is left out but what’s empty or unknown")
    let whole = CGRect(x: 10, y: 20, width: 700, height: 400), blocks = Treemap.layout(shares.map { Double($0.size) }, in: whole)
    let total = Double(shares.reduce(0) { $0 + $1.size })
    check(zip(shares, blocks).allSatisfy { abs($1.width * $1.height / (700 * 400) - Double($0.size) / total) < 1e-6 }, "each block has its share of the room")
    check(blocks.allSatisfy { whole.insetBy(dx: -0.01, dy: -0.01).contains($0) } && blocks.indices.allSatisfy { i in blocks[..<i].allSatisfy { let both = $0.intersection(blocks[i]); return both.isNull || both.width * both.height < 0.01 } }, "without leaving it or overlapping")
    let round = Treemap.bubbles(shares.map { Double($0.size) }, in: whole)
    check(round.allSatisfy { whole.insetBy(dx: -0.01, dy: -0.01).contains($0) } && round.indices.allSatisfy { i in round[..<i].allSatisfy { hypot($0.midX - round[i].midX, $0.midY - round[i].midY) >= ($0.width + round[i].width) / 2 - 0.01 } }, "bubbles fit, and none cover another")
    check(zip(shares, round).allSatisfy { abs($1.width * $1.width / (round[0].width * round[0].width) - Double($0.size) / Double(shares[0].size)) < 1e-6 }, "and are as big as they should be")
    let turns = Treemap.turns([1, 2, 1], from: 0.5, to: 1)
    check(turns == [0.5...0.625, 0.625...0.875, 0.875...1] && Treemap.turns([0]) == [0...0], "the parts of a ring follow each other")
    check(Treemap.layout([], in: whole).isEmpty && Treemap.layout([1, 2], in: .zero) == [.zero, .zero] && Treemap.shares([item(1, nil)], sizes: [:]).isEmpty, "and there may be nothing to draw")
}

/// New names for many files, and what would be wrong with them.
func namesManyFiles() {
    var way = Renaming()
    way.name = "Goa: 2024"; way.start = 9
    check(way.names(for: ["IMG_1.jpg", "b.tar.gz", "none"]) == ["Goa_ 2024 009.jpg", "Goa_ 2024 010.gz", "Goa_ 2024 011"], "files are numbered, and keep their endings")
    check(Renaming(name: "a", start: 1).names(for: .init(repeating: "x", count: 1200)).last == "a 1200" && Renaming(name: "a").names(for: .init(repeating: "x", count: 1200)).first == "a 0001", "with as many digits as it takes")
    way.way = .replace; way.find = "jpg"; way.with = "x"
    check(way.names(for: ["jpg of jpg.jpg", "é.png"]) == ["x of x.jpg", "é.png"], "text is replaced, but not in the ending")
    way.way = .add; way.before = "a "; way.after = " z"
    check(way.names(for: ["m.jpg", ".env"]) == ["a m z.jpg", "a .env z"], "or added around the name")
    let same = Renaming.problems(["1.jpg", "2.jpg", "3.jpg", "4.jpg"], ["2.jpg", "B.jpg", "b.jpg", "C.jpg"], folders: ["a", "a", "a", "a"], taken: ["a": ["1.jpg", "2.jpg", "3.jpg", "4.jpg", "c.jpg"]])
    check(Set(same.keys) == [1, 2, 3], "names used twice or taken are caught, and ones being given up are not: \(same)")
    check(Renaming.problems(["1.jpg", "1.jpg"], ["x.jpg", "x.jpg"], folders: ["a", "b"], taken: [:]).isEmpty && Renaming.problems(["1.jpg"], [".jpg"], folders: ["a"], taken: [:]).count == 1, "another folder is no trouble, and a name can’t be empty")
}

/// Answers in place of the relay.
nonisolated final class PretendRelay: URLProtocol {
    nonisolated(unsafe) static var bodies: [Data] = [], status = 201, answer = "{\"number\":12,\"url\":\"https://github.com/x/y/issues/12\"}"
    override static func canInit(with request: URLRequest) -> Bool { request.url?.host() == "relay.test" }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var piece = [UInt8](repeating: 0, count: 65536)
            while case let n = stream.read(&piece, maxLength: piece.count), n > 0 { body.append(contentsOf: piece[..<n]) }
        }
        Self.bodies.append(body)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.answer.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// Reports leave with what was agreed to, once, and nothing typed is lost.
func reports() async {
    URLProtocol.registerClass(PretendRelay.self)
    func field(_ body: Data, _ name: String) -> String? {
        guard let from = body.range(of: Data("\"\(name)\":\"".utf8)), let to = body[from.upperBound...].firstIndex(of: UInt8(ascii: "\"")) else { return nil }
        return String(decoding: body[from.upperBound..<to], as: UTF8.self)
    }
    let report = Report(), picture = Data([0xFF, 0xD8, 0xFF]) + randomData(5000) + Data([0xFF, 0xD9])
    report.relay = URL(string: "https://relay.test/report")
    report.open(picture, phone: "Pixel 9 Pro")
    report.title = "  "; report.what = "x"
    check(!report.canSend, "an empty report can't be sent")
    report.title = "It broke"; report.what = "I clicked é."
    check(!report.canSend, "nor a problem that doesn't say what it's about")
    report.area = .backup
    PretendRelay.status = 502; PretendRelay.answer = "{\"message\":\"Later.\"}"
    await report.send()
    check(report.stage == .failed("Later.") && report.title == "It broke" && report.canSend, "when it can't be sent it says why, and keeps what was written")
    PretendRelay.status = 201; PretendRelay.answer = "{\"number\":12,\"url\":\"https://evil.test/12\"}"
    await report.send()
    check(report.stage != .sent(12, URL(string: "https://evil.test/12")!), "only a link to GitHub is taken for an answer")
    PretendRelay.answer = "{\"number\":12,\"url\":\"https://github.com/x/y/issues/12\"}"
    await report.send()
    check(report.stage == .sent(12, URL(string: "https://github.com/x/y/issues/12")!), "then it goes through")
    let bodies = PretendRelay.bodies
    check(Set(bodies.map { field($0, "id") }).count == 1 && field(bodies[0], "phone") == "Pixel 9 Pro" && field(bodies[0], "what") == "I clicked é.", "as the same report each time, so it can't be sent twice")
    check(bodies.allSatisfy { $0.range(of: picture) == nil }, "without the picture, unless it was asked for")
    report.open(picture, phone: nil)
    check(report.stage == .writing && report.title.isEmpty && !report.addsShot, "the next one starts empty")
    report.kind = .idea; report.title = "Again"; report.what = "Look"; report.addsShot = true
    report.close(); report.open(picture, phone: nil)
    check(report.title == "Again" && report.kind == .idea, "and closing the page loses nothing")
    await report.send()
    check(PretendRelay.bodies.last!.range(of: picture) != nil && field(PretendRelay.bodies.last!, "id") != field(bodies[0], "id"), "with the picture when it was asked for")
    check(field(PretendRelay.bodies.last!, "email") == nil, "without an email unless there is one")
    // Hiding part of a picture changes the picture itself.
    let canvas = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    for x in 0..<200 { for y in 0..<100 { canvas.setColor(.white, atX: x, y: y) } }
    let white = canvas.representation(using: .jpeg, properties: [:])!
    func shade(_ x: Int, _ y: Int) -> CGFloat { NSBitmapImageRep(data: report.shot!)!.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!.brightnessComponent }
    report.open(white, phone: nil)
    let drag = Report.part(from: CGPoint(x: 90, y: 40), to: CGPoint(x: -20, y: 10), in: CGSize(width: 200, height: 100))!
    check(abs(drag.minX) < 1e-9 && abs(drag.minY - 0.1) < 1e-9 && abs(drag.maxX - 0.45) < 1e-9 && abs(drag.maxY - 0.4) < 1e-9 && Report.part(from: .zero, to: CGPoint(x: 90, y: 1), in: CGSize(width: 200, height: 100)) == nil, "a drag in any direction covers what it crossed")
    report.addsShot = true; report.covers = [drag]
    check(shade(10, 20) < 0.05 && shade(80, 30) < 0.05 && shade(150, 20) > 0.95 && shade(10, 80) > 0.95, "what's covered is black, and nothing else is")
    let covered = report.shot!
    report.close(); report.open(white, phone: nil)
    check(report.shot == covered, "and stays covered when the page is opened again")
    report.kind = .idea; report.title = "Hide"; report.what = "This"
    report.email = "someone@mail"
    check(!report.canSend, "a mistyped email is caught")
    report.email = " someone@mail.test "
    await report.send()
    check(field(PretendRelay.bodies.last!, "email") == "someone@mail.test" && PretendRelay.bodies.last!.range(of: covered) != nil && PretendRelay.bodies.last!.range(of: white) == nil, "only the covered picture is sent")
    report.open(white, phone: nil)
    check(report.email.isEmpty && report.covers.isEmpty && !report.addsShot, "and nothing is left for the next one")
    check(field(bodies[0], "kind") == "problem" && field(bodies[0], "area") == "backup" && field(PretendRelay.bodies.last!, "area") == nil && field(PretendRelay.bodies.last!, "kind") == "idea", "an idea says it is one")
}

/// An update is only installed when everything about it is right.
func updates() async throws {
    check(Updater.isNewer("0.10", than: "0.9") && Updater.isNewer("1.0", than: "0.9.9") && !Updater.isNewer("0.7.0", than: "0.7") && !Updater.isNewer("0.6", than: "0.7"), "knows which version is newer")
    func answer(_ digest: String, host: String = "github.com") -> Data {
        Data("""
        {"tag_name":"v0.8","html_url":"https://github.com/x/y/releases/tag/v0.8","draft":false,"prerelease":false,"assets":[
        {"name":"Scoot.zip","size":3,"digest":\(digest),"browser_download_url":"https://\(host)/x/y/Scoot.zip"}]}
        """.utf8)
    }
    check(Updater.read(answer("\"sha256:AB\""))?.version == "0.8" && Updater.read(answer("\"sha256:AB\""))?.digest == "ab", "reads a release")
    check(Updater.read(answer("null")) == nil && Updater.read(answer("\"sha256:AB\"", host: "github.com.evil.test")) == nil && Updater.read(Data("{}".utf8)) == nil, "but not one without a checksum, or from elsewhere")
    // Opening Scoot is enough to be told about a new version.
    let updater = Updater()
    var asked = 0, offline = true, latest = "v0.8"
    updater.ask = { _ in
        asked += 1
        if offline { throw URLError(.notConnectedToInternet) }
        return Data(String(decoding: answer("\"sha256:AB\""), as: UTF8.self).replacing("v0.8", with: latest).utf8)
    }
    func offered() -> String? { if case .available(let release) = updater.stage { release.version } else { nil } }
    let start = Date()
    await updater.look(now: start)?.value
    offline = false
    await updater.look(now: start)?.value
    check(asked == 2 && offered() == "0.8", "a new version is offered on opening, as soon as there's a connection")
    updater.dismiss()
    await updater.look(now: start.addingTimeInterval(60))?.value
    check(asked == 2 && offered() == nil, "coming back a minute later doesn't ask again")
    await updater.look(now: start.addingTimeInterval(4000))?.value
    check(asked == 3 && offered() == nil, "an hour later it does, and leaves alone what was turned down")
    latest = "v0.9"
    await updater.look(now: Date().addingTimeInterval(4000))?.value
    check(offered() == "0.9", "but offers anything newer")
    updater.dismiss()
    try await updater.check()
    check(offered() == "0.9", "and the menu always answers")
    // What changed can be read inside Scoot.
    let body = "Intro **bold**.\\r\\n\\r\\n## What's new\\r\\n\\r\\n- One\\r\\n- Two\\r\\n\\r\\n## Install\\r\\n\\r\\n1. Secret\\r\\n```\\r\\nbrew\\r\\n```\\r\\n\\r\\n## Good to know\\r\\n\\r\\n1. Step\\r\\n```sh\\r\\n# not a title\\r\\n  go\\r\\n```"
    func release(_ tag: String, draft: Bool = false) -> String { "{\"tag_name\":\"\(tag)\",\"body\":\"\(body)\",\"published_at\":\"2026-12-29T17:22:15Z\",\"draft\":\(draft),\"prerelease\":false}" }
    let list = "[" + [release("v0.7"), release("v0.13"), release("v0.13.1"), release("v0.20", draft: true)].joined(separator: ",") + "]"
    check(Notes.read(Data(list.utf8))?.map(\.version) == ["0.13.1", "0.13", "0.7"], "lists every version, newest first, without drafts")
    let read = Notes.read(Data(list.utf8))?.first?.blocks ?? []
    let expected: [Notes.Block] = [.text("Intro **bold**."), .item(mark: "•", "One"), .item(mark: "•", "Two"), .heading("Good to know"), .item(mark: "1.", "Step"), .code("# not a title\n  go")]
    check(read == expected, "and what changed, without how to install: \(read)")
    updater.ask = { _ in throw URLError(.notConnectedToInternet) }
    await updater.loadNotes()
    check(updater.notesFailed && updater.notes.isEmpty, "and says so when there's no connection")
    updater.ask = { _ in Data(list.utf8) }
    await updater.loadNotes()
    check(!updater.notesFailed && updater.notes.count == 3, "then works on trying again")
    let box = mac.appending(path: "updates"), app = box.appending(path: "Applications/Scoot.app"), zip = box.appending(path: "Scoot.zip")
    func run(_ tool: String, _ arguments: String...) throws { let p = Process(); p.executableURL = URL(filePath: tool); p.arguments = arguments; p.standardError = FileHandle.nullDevice; try p.run(); p.waitUntilExit() }
    func make(_ version: String, at app: URL, id: String = "local.scoot.app", needs: String = "26.0") throws {
        try files.createDirectory(at: app.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        try files.copyItem(atPath: "/usr/bin/true", toPath: app.appending(path: "Contents/MacOS/Scoot").path)
        let info: NSDictionary = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleExecutable": "Scoot", "CFBundlePackageType": "APPL", "LSMinimumSystemVersion": needs]
        try info.write(to: app.appending(path: "Contents/Info.plist"))
        try run("/usr/bin/codesign", "--force", "--sign", "-", app.path)
    }
    func version() -> String? { NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String }
    /// Packs a new version, perhaps spoiled, and tries to install it.
    func attempt(id: String = "local.scoot.app", needs: String = "26.0", says: String = "0.8", spoil: (URL) throws -> Void = { _ in }, digest: String? = nil) throws -> Bool {
        let new = box.appending(path: "new/Scoot.app")
        try? files.removeItem(at: new); try? files.removeItem(at: zip)
        try make("0.8", at: new, id: id, needs: needs); try spoil(new)
        try run("/usr/bin/ditto", "-c", "-k", "--keepParent", new.path, zip.path)
        let data = try Data(contentsOf: zip), page = URL(string: "https://github.com")!
        let release = Updater.Release(version: says, page: page, zip: page, size: data.count, digest: digest ?? SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        do { try Updater.replace(app, with: zip, release); return true } catch { return false }
    }
    try make("0.7", at: app)
    let refused = try [attempt(digest: "00"), attempt(id: "com.other.app"), attempt(needs: "99.0"), attempt(says: "0.9"),
                       attempt(spoil: { try Data("x".utf8).write(to: $0.appending(path: "Contents/MacOS/Scoot")) })]
    check(refused == [false, false, false, false, false] && version() == "0.7" && Updater.isIntact(app), "a damaged, foreign, too new, mislabelled or altered update changes nothing: \(refused)")
    check(try attempt() && version() == "0.8" && Updater.isIntact(app), "a proper one takes its place")
    check(try files.contentsOfDirectory(atPath: box.appending(path: "Applications").path) == ["Scoot.app"], "and leaves nothing behind")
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
    try await findsThings()
    drawsTheMap()
    namesManyFiles()
    try await updates()
    await reports()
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

    // Copy the same things again, and choose to skip them.
    var asked: [[String]] = []
    browser.askAboutClash = { asked.append($0); return .skip }
    browser.save([item("one.txt"), item("DCIM")], to: mac)
    await until("copying again finishes") { browser.transfers.last?.state == .finished }
    check(asked == [["one.txt", "DCIM"]] && browser.transfers.last?.outcome.copied == 1 && browser.transfers.last?.outcome.there == 3, "after asking, only what’s new is copied")
    check(!files.fileExists(atPath: mac.appending(path: "one 2.txt").path) && text(mac.appending(path: "DCIM/Album/song.mp3")) == "song", "into the folder that was there")
    browser.askAboutClash = { asked.append($0); return nil }
    browser.copyToPhone([mac.appending(path: "ONE.txt")])
    await until("the phone’s names are checked too") { asked.last == ["ONE.txt"] }
    check(browser.active.isEmpty, "and nothing is copied when the answer is no")

    // Move something, which takes it off the phone.
    try files.createDirectory(at: phone.appending(path: "Leaving/Now"), withIntermediateDirectories: true)
    try "bye".write(to: phone.appending(path: "Leaving/Now/bye.txt"), atomically: false, encoding: .utf8)
    browser.refresh()
    await until("a new folder appears") { browser.items.contains { $0.name == "Leaving" } }
    browser.move([item("Leaving")], to: mac)
    await until("and can be moved") { browser.transfers.last?.isMove == true && browser.transfers.last?.state == .finished }
    check(text(mac.appending(path: "Leaving/Now/bye.txt")) == "bye" && !files.fileExists(atPath: phone.appending(path: "Leaving").path), "so it’s on the Mac and no longer on the phone")
    await until("and gone from the list") { !browser.items.contains { $0.name == "Leaving" } }

    // Cancel a copy part-way, as the X button does.
    let big = browser.copyToMac([item("big.mov")], to: mac)!
    await until("a big copy makes progress") { big.bytes > 0 }
    big.task?.cancel()
    await until("cancelling ends it") { browser.active.isEmpty }
    let left = try files.contentsOfDirectory(atPath: mac.path).filter { $0.hasPrefix(".mtp") || $0.hasPrefix("big") }
    check(left.isEmpty, "and leaves nothing behind")

    // Pause, let another copy go first, and carry on.
    let long = browser.copyToMac([item("big.mov")], to: mac)!
    await until("another big copy moves") { long.bytes > 0 }
    long.pause(true)
    await until("it pauses") { long.paused && long.held }
    let there = long.bytes
    let quick = browser.copyToMac([item("two.txt")], to: mac)!
    check(browser.current === quick || quick.state == .finished, "the one that moves is the one on show")
    await until("a new copy doesn't wait for it") { quick.state == .finished }
    check(long.bytes == there && long.state == .active && browser.current === long, "and it stays where it was")
    long.pause(false)
    await until("it carries on") { !long.held && long.bytes > there }
    long.cancel()
    await until("and can still be cancelled") { browser.active.isEmpty }

    // Choose which of the waiting copies goes next.
    let slow = browser.copyToMac([item("big.mov")], to: mac)!
    await until("a third big copy moves") { slow.bytes > 0 }
    var order: [String] = []
    let later = browser.copyToMac([item("one.txt")], to: mac) { _ in order.append("later") }!
    let sooner = browser.copyToMac([item("two.txt")], to: mac) { _ in order.append("sooner") }!
    await until("two more wait") { later.waiting && sooner.waiting }
    try await Task.sleep(for: .milliseconds(200))
    browser.doNext(sooner)
    check(browser.active.map(\.id) == [slow.id, sooner.id, later.id], "one can be put before the other")
    slow.cancel()
    await until("and goes first") { order == ["sooner", "later"] }
    await until("then all is done") { browser.active.isEmpty }

    // Move around.
    browser.open(item("DCIM"))
    await until("opens a folder") { Set(browser.items.map(\.name)) == ["Best", "Album"] }
    browser.back()
    check(browser.items.contains { $0.name == "one.txt" }, "going back is instant")

    // Photos are found, and anything added while looking at them goes to Download.
    browser.gather()
    await until("finds the photo") { !browser.gathering && Set(browser.photos.map(\.name)) == ["b.jpg", "c.jpg"] }

    // Search the whole phone from anywhere, and go to what was found.
    await until("reads the whole phone") { browser.index.stage == .ready }
    let dcim = browser.root.first { $0.name == "DCIM" }!
    check(browser.index.sizes[dcim.id] == 12, "and knows how big folders are")
    browser.showMap()
    check(browser.screen == .files && browser.asMap && Treemap.shares(browser.visible, sizes: browser.index.sizes).contains { $0.item?.name == "big.mov" }, "the map shows what’s big")
    browser.open(dcim)
    check(browser.asMap && browser.path.map(\.name) == ["DCIM"], "and goes into a folder")
    browser.show(.home)
    browser.startSearch()
    check(browser.screen == .files && browser.isSearching && !browser.asMap, "search opens from the home screen")
    browser.search = "b.JPG"
    await until("finds a photo in another folder") { browser.shown.map(\.name) == ["b.jpg"] }
    check(!browser.canEditFolder && browser.shown[0].path == "DCIM/Best", "and says where it is")
    browser.rename(browser.shown[0], to: "beta.jpg")
    await until("it can be renamed right there") { files.fileExists(atPath: phone.appending(path: "DCIM/Best/beta.jpg").path) }
    browser.search = "beta"
    await until("and found by its new name") { browser.shown.map(\.name) == ["beta.jpg"] }
    let beta = browser.shown[0]
    browser.reveal(beta)
    await until("and shown in its folder") { browser.path.map(\.name) == ["DCIM", "Best"] && browser.selected.map(\.name) == ["beta.jpg"] }
    check(browser.search.isEmpty, "with the search cleared")
    browser.back()
    await until("back goes up one folder") { browser.path.map(\.name) == ["DCIM"] && browser.items.contains { $0.name == "Best" && $0.size == 8 } }
    browser.search = "best"
    await until("folders are found too") { browser.shown.contains { $0.name == "Best" } }
    browser.open(browser.shown.first { $0.name == "Best" }!)
    await until("and open") { browser.path.map(\.name) == ["DCIM", "Best"] && browser.items.count == 2 }
    browser.rename(browser.items.first { $0.name == "beta.jpg" }!, to: "b.jpg")
    await until("a name can be put back") { files.fileExists(atPath: phone.appending(path: "DCIM/Best/b.jpg").path) }

    // Find the biggest files without typing anything.
    browser.filter.size = .gigabytes
    await until("a filter alone finds big files") { browser.showsResults && browser.shown.map(\.name) == ["big.mov"] }
    check(browser.biggestFirst && !browser.canEditFolder, "biggest first")
    browser.filter = Filter()
    check(!browser.showsResults && browser.shown.count == 2, "clearing it shows the folder again")
    browser.filter.kind = .photos
    browser.back()
    check(!browser.filter.isActive, "and so does going back")

    // Help covers the page, keeps your place, and leaves nothing hidden to delete by accident.
    let was = (browser.screen, browser.path)
    browser.selection = Set(browser.items.map(\.id))
    let chosen = browser.selection
    browser.guide.toggle(.shortcuts)
    check(browser.guide.isOpen && browser.canGoBack && !browser.hasSelection && !browser.canEditFolder, "help opens over the page, out of reach of what's under it")
    browser.back()
    check(!browser.guide.isOpen && browser.screen == was.0 && browser.path == was.1 && browser.selection == chosen && browser.hasSelection, "and back returns to the same place, with the same selection")
    browser.guide.toggle(.connect); browser.guide.toggle(.shortcuts)
    check(browser.guide.isOpen && browser.guide.topic == .shortcuts, "one page of help leads to another")
    browser.guide.toggle(.shortcuts)
    check(!browser.guide.isOpen, "and asking twice closes it")
    browser.guide.toggle(.connect); browser.startSearch()
    check(!browser.guide.isOpen && browser.isSearching, "searching leaves help")
    browser.isSearching = false; browser.selection = []
    browser.help(.search); await browser.giveFeedback(from: nil)
    check(browser.report.isOpen && !browser.guide.isOpen && browser.canGoBack, "a problem can be reported from any page, help included")
    browser.back()
    check(!browser.isCovered && browser.screen == .files, "and back returns there too")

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
    // Rename the photos together. What's backed up stays that way.
    browser.show(.photos); browser.selection = Set(browser.photos.map(\.id))
    browser.startRenaming()
    check(browser.batch.map(\.size) == [20, 30, 10], "photos are counted from the oldest")
    await until("the whole phone has been read again") { browser.index.stage == .ready }
    check(browser.index.names(in: ["dcim/camera"])["dcim/camera"] == ["new.jpg", "same.jpg", "long.mp4"], "and the names in their folders are known")
    browser.rename(browser.batch, to: Renaming(name: "Goa").names(for: browser.batch.map(\.name)))
    await until("they get their new names") { browser.batch.isEmpty && !browser.gathering && Set(browser.photos.map(\.name)) == ["Goa 001.jpg", "Goa 002.jpg", "Goa 003.jpg"] }
    check(files.fileExists(atPath: phone.appending(path: "DCIM/Camera/Goa 001.jpg").path) && files.fileExists(atPath: phone.appending(path: "Pictures/Screenshots/Goa 002.jpg").path), "each in its own folder")
    await until("and aren’t backed up again") { browser.backup.counted && browser.backup.fresh.isEmpty }
    browser.show(.home)
    // Keep a Mac folder on the phone.
    let tunes = mac.appending(path: "Tunes")
    try files.createDirectory(at: tunes.appending(path: "Live"), withIntermediateDirectories: true)
    try "la".write(to: tunes.appending(path: "Live/la.mp3"), atomically: false, encoding: .utf8)
    try files.createDirectory(at: phone.appending(path: "Music"), withIntermediateDirectories: true)
    let kept = SyncedFolder(mac: tunes.path, storage: browser.storageID!, into: "Music")
    browser.startSyncing(kept)
    check(browser.isSyncing(kept), "a folder starts syncing when it's added")
    await until("and gets to the phone") { browser.active.isEmpty && text(phone.appending(path: "Music/Tunes/Live/la.mp3")) == "la" }
    try "di".write(to: tunes.appending(path: "di.mp3"), atomically: false, encoding: .utf8)
    try files.removeItem(at: tunes.appending(path: "Live/la.mp3"))
    browser.sendAllSynced()
    await until("the next time, only what's new is sent") { browser.transfers.last?.headline == "Sent 1 new file from “Tunes”" }
    check(tree(phone.appending(path: "Music")) == ["Tunes", "Tunes/Live", "Tunes/Live/la.mp3", "Tunes/di.mp3"], "and nothing is deleted")
    browser.send(kept)
    await until("or nothing at all") { browser.transfers.last?.headline == "“Tunes” has nothing new to send" }
    check(Sync().folders(for: browser.device!.name) == [kept], "the list is remembered")
    browser.sync.remove(kept, for: browser.device!.name)
    browser.startSyncing(SyncedFolder(mac: vault.path, storage: browser.storageID!, into: "Music"))
    check(browser.alert != nil && browser.syncedFolders.isEmpty && browser.active.isEmpty, "the backup itself can't be synced")
    browser.alert = nil
    browser.send(SyncedFolder(mac: mac.appending(path: "nowhere").path, storage: browser.storageID!, into: "Music"))
    check(browser.alert != nil && browser.active.isEmpty, "nor a folder that isn't there")
    browser.alert = nil
    // Folders of other things can come along, and keep their shape.
    try add("Documents/Work/plan.pdf", 70, "2026-01-07"); try add("Documents/Work/.old/scan.jpg", 80, "2026-01-07"); try add("Documents/other.txt", 5, "2026-01-07")
    browser.include("Documents/Work", true)
    await until("a chosen folder is counted, hidden files too") { !browser.gathering && Set(browser.backup.fresh.map(\.name)) == ["plan.pdf", "scan.jpg"] }
    check(!browser.photos.contains { $0.name == "scan.jpg" }, "without its pictures joining the photos")
    browser.backUp()
    await until("and backed up") { !browser.backingUp && browser.backup.fresh.isEmpty && browser.backup.counted }
    check(files.fileExists(atPath: home.appending(path: "Documents/Work/plan.pdf").path) && files.fileExists(atPath: home.appending(path: "Documents/Work/.old/scan.jpg").path), "in the same folders as on the phone")
    browser.backup.include("Documents", true, for: "x"); browser.backup.include("documents/a", false, for: "x")
    check(browser.backup.folders(for: "x") == ["Documents"] && browser.backup.folders(for: browser.device!.name) == ["Documents/Work"], "each phone has its own list")
    browser.include("Documents/Work", false)
    await until("it can be left out again") { !browser.gathering && browser.others.isEmpty && browser.backup.counted }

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

    // Pull the cable, and put it back.
    func signal(_ name: String) throws {
        let kill = Process()
        kill.executableURL = URL(filePath: "/usr/bin/pkill")
        kill.arguments = [name, "-P", "\(ProcessInfo.processInfo.processIdentifier)", "mtp-engine"]
        try kill.run()
    }
    let patient = browser.copyToMac([item("big.mov")], to: mac)!
    await until("a last big copy moves") { patient.bytes > 0 }
    try signal("-USR1")
    await until("without the phone, it waits") { patient.away && patient.state == .active && patient.secondsLeft == nil }
    await until("and the window says so") { browser.place == nil }
    try signal("-USR2")
    await until("it goes on once the phone is back") { !patient.away && patient.state == .active && browser.place != nil }
    patient.cancel()
    await until("and can be cancelled then") { browser.active.isEmpty }
    await until("the list is back too") { browser.items.contains { $0.name == "big.mov" } }

    // Lose the helper, as when a phone crashes it.
    let copy = browser.copyToMac([item("big.mov")], to: mac)!
    await until("copies again") { copy.bytes > 0 }
    try signal("-9")
    await until("a crash is reported") { if case .failed = copy.state { true } else { false } }
    check(try files.contentsOfDirectory(atPath: mac.path).allSatisfy { !$0.hasPrefix(".mtp") }, "and leaves nothing behind")
    await until("and the phone comes back by itself") { browser.items.contains { $0.name == "one.txt" } }
}

Task { @MainActor in
    do { try await run() } catch { check(false, "\(error)") }
    Backup.store.removeObject(forKey: "backupFolder"); Backup.store.removeObject(forKey: "backupFolders"); Backup.store.removeObject(forKey: "syncedFolders")
    print(failures == 0 ? "All passed" : "\(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
NSApplication.shared.setActivationPolicy(.prohibited)
RunLoop.main.run()
