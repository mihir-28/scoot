import AppKit
import SwiftUI

@Observable final class Transfer: Identifiable {
    enum State: Equatable { case active, finished, failed(String) }
    let id = UUID()
    let toMac: Bool
    let label: String
    let isBackup: Bool
    var state = State.active
    var bytes = 0
    var total = 0
    var file = ""
    var index = 0
    var files = 0
    var outcome = Outcome()
    var secondsLeft: Double?
    @ObservationIgnored var task: Task<Void, Never>?
    /// Says something other than the usual "Copied …".
    var headline: String?
    /// For copies that don't run in `task`.
    @ObservationIgnored var stop: (() -> Void)?
    func cancel() { if let stop { stop() } else { task?.cancel() } }
    /// Set for copies that can be paused, which are the ones over the cable.
    @ObservationIgnored var hold: ((Bool) -> Void)?
    /// What the person asked for. The phone finishes the bit it's on first.
    private(set) var wantsPause = false
    var held = false
    var canPause: Bool { state == .active && hold != nil }
    var paused: Bool { wantsPause && (held || !started) }
    func pause(_ on: Bool) {
        guard canPause, on != wantsPause else { return }
        wantsPause = on
        secondsLeft = nil
        hold?(on)
    }
    @ObservationIgnored private var rate: Double?
    @ObservationIgnored private var sample: (time: Date, bytes: Int)?
    @ObservationIgnored private var began: Date?

    init(toMac: Bool, label: String, isBackup: Bool = false) {
        self.toMac = toMac
        self.label = label
        self.isBackup = isBackup
    }

    var fraction: Double? { total > 0 ? min(1, Double(bytes) / Double(total)) : nil }
    var started: Bool { files > 0 }

    func update(_ m: Message) {
        if m.type == "paused" || m.type == "resumed" {
            held = m.type == "paused"
            // The time spent waiting says nothing about the speed.
            (rate, sample, began, secondsLeft) = (nil, nil, nil, nil)
            return
        }
        file = m.file ?? file
        index = m.index ?? index
        files = m.files ?? files
        moved(m.bytes ?? bytes, of: m.total ?? total)
    }

    func moved(_ now: Int, of all: Int) {
        bytes = now
        total = all
        measure()
    }

    private func measure() {
        let now = Date()
        began = began ?? now
        guard let last = sample else { return sample = (now, bytes) }
        let time = now.timeIntervalSince(last.time)
        guard time >= 0.5 else { return }
        let speed = Double(bytes - last.bytes) / time
        rate = rate.map { $0 * 0.8 + speed * 0.2 } ?? speed
        sample = (now, bytes)
        // An early guess would be wrong, so wait until the speed has settled.
        if let rate, rate > 0, now.timeIntervalSince(began!) > 3 {
            secondsLeft = Double(total - bytes) / rate
        }
    }
}

/// What the window shows: which phone, which folder, what's in it, and what's being copied.
@Observable final class Browser {
    enum Screen { case home, photos, videos, files }
    struct Folder: Hashable { let id: Int?, name: String }
    struct Place: Hashable { let device: String, storage: Int, folder: Int? }

    private(set) var devices: [Device] = []
    private(set) var device: Device?
    private(set) var storageID: Int?
    private(set) var screen = Screen.home
    private(set) var path: [Folder] = []
    /// How deep the path was when the file list was opened from the home screen.
    @ObservationIgnored private var entry = 0
    /// The phone's top folder, for the home screen's shortcuts.
    private(set) var root: [Item] = []
    private(set) var photos: [Item] = []
    private(set) var videos: [Item] = []
    /// What's in the folders chosen for the backup, apart from the photos and videos above.
    private(set) var others: [Item] = []
    private(set) var gathering = false
    /// The last search for photos couldn't be completed, so nothing may be concluded from it.
    private(set) var unsure = false
    /// Photos and videos the phone listed but wouldn't describe.
    private(set) var unreadableMedia = 0
    /// The album being shown, or everything.
    var album: String? { didSet { if album != oldValue { selection = [] } } }
    private(set) var albums: [Screen: [(name: String, count: Int)]] = [:]
    /// What's on the drawing of the phone.
    var pattern = Pattern.random()
    let backup = Backup()
    let index = Index()
    let updater = Updater()
    @ObservationIgnored private(set) lazy var wireless = Wireless(self)
    private(set) var forward: [Folder] = []
    private(set) var items: [Item] = []
    private(set) var loading = false
    private(set) var unreadable = 0
    private(set) var problem: String?
    var transfers: [Transfer] = []
    var selection: Set<Int> = []
    var search = "" { didSet { if search != oldValue { find() } } }
    /// Where to look: the whole phone, or only inside the folder that's open.
    enum Scope { case phone, folder }
    var scope = Scope.phone { didSet { if scope != oldValue { find() } } }
    /// The search field is ready to type in.
    var isSearching = false
    var alert: String?
    var confirmingDelete: [Item] = []
    /// Set to start typing a name for this item in the list.
    var renaming: Int?
    var showHidden = UserDefaults.standard.object(forKey: "showHidden") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showHidden, forKey: "showHidden"); find() }
    }
    var order = [KeyPathComparator(\Item.name, comparator: .localizedStandard)]

    @ObservationIgnored let engine = Engine()
    @ObservationIgnored private var cache: [Place: [Item]] = [:]
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var gatherTask: Task<Void, Never>?
    @ObservationIgnored private var indexTask: Task<Void, Never>?
    @ObservationIgnored private var findTask: Task<Void, Never>?
    @ObservationIgnored private(set) lazy var thumbs = Thumbs(self)
    @ObservationIgnored let scratch = FileManager.default.temporaryDirectory
        .appending(path: "Scoot-\(UUID().uuidString)", directoryHint: .isDirectory)

    init() {
        engine.onDevices = { [weak self] in self?.devicesChanged($0) }
        engine.start()
        updater.isBusy = { [weak self] in self?.active.isEmpty == false }
    }

    // MARK: Where we are

    var storage: Device.Storage? { device?.storages.first { $0.id == storageID } }
    var place: Place? {
        guard let device, device.state == .ready, let storageID else { return nil }
        return Place(device: device.id, storage: storageID, folder: path.last?.id)
    }
    var title: String {
        switch screen {
        case .home: device?.name ?? "Scoot"
        case .photos: "Photos"
        case .videos: "Videos"
        case .files: path.last?.name ?? "All Files"
        }
    }
    var canWrite: Bool { place != nil && storage?.writable == true }
    var canEditFolder: Bool { screen == .files && canWrite && !showsResults }
    /// The list shows what was found on the phone, not what's in the folder.
    var showsResults: Bool { screen == .files && !search.isEmpty && index.usable }
    /// What the current screen lists.
    var shown: [Item] {
        switch screen {
        case .home: []
        case .photos: inAlbum(photos)
        case .videos: inAlbum(videos)
        case .files: visible
        }
    }
    var visible: [Item] {
        if showsResults { return index.results }
        return items.filter {
            (showHidden || !$0.name.hasPrefix(".")) && (search.isEmpty || $0.name.localizedStandardContains(search))
        }
    }
    var selected: [Item] { selection.isEmpty ? [] : shown.filter { selection.contains($0.id) } }
    var active: [Transfer] { transfers.filter { $0.state == .active } }
    /// The copy to show: one that's moving, then one about to, and a paused one last.
    var current: Transfer? { active.first { $0.started && !$0.wantsPause } ?? active.first { !$0.wantsPause } ?? active.first }

    private func devicesChanged(_ new: [Device]) {
        let before = device
        devices = new
        device = new.first { $0.id == before?.id && $0.state == .ready }
            ?? new.first { $0.state == .ready }
            ?? new.first { $0.id == before?.id } ?? new.first
        guard let device, device.state == .ready else {
            loadTask?.cancel()
            gatherTask?.cancel()
            indexTask?.cancel()
            index.stop()
            if device == nil { forget() }
            items = []
            return
        }
        if device.id != before?.id || !device.storages.contains(where: { $0.id == storageID }) {
            choose(device, device.storages.first)
        } else if before?.state != .ready {
            cache = [:]
            load()
            gather()
        }
    }

    private func forget() {
        screen = .home
        path = []
        forward = []
        cache = [:]
        root = []
        photos = []
        videos = []
        others = []
        album = nil
        albums = [:]
        unsure = false
        unreadableMedia = 0
        search = ""
        indexTask?.cancel()
        index.forget()
        backup.forget()
        thumbs.forget()
    }

    func choose(_ device: Device, _ storage: Device.Storage?) {
        self.device = device
        storageID = storage?.id
        forget()
        load()
        gather()
    }

    // MARK: Screens

    func show(_ new: Screen) {
        screen = new
        album = nil
        selection = []
        forward = []
        if new == .files, !path.isEmpty { path = []; load() }
        entry = 0
    }

    func openShortcut(_ item: Item) {
        screen = .files
        path = [Folder(id: item.id, name: item.name)]
        forward = []
        entry = 1
        load()
    }

    func shortcut(_ name: String) -> Item? {
        root.first { $0.folder && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    private static let mediaFolders = [
        "DCIM", "Pictures", "Movies", "Download", "Android/media/com.whatsapp/WhatsApp/Media", "WhatsApp/Media",
    ]
    private static let photoTypes: Set = ["jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "dng", "avif", "bmp"]
    private static let videoTypes: Set = ["mp4", "mov", "mkv", "webm", "3gp", "m4v", "avi"]

    /// Whether this is where photos and videos live, by the engine's own rules. If so, the path is
    /// spelled the usual way, because the backup knows files by their path.
    static func mediaPath(_ path: String) -> String? {
        guard let root = mediaFolders.first(where: { Backup.isInside(path, $0) }) else { return nil }
        let rest = path.dropFirst(root.count)
        guard !rest.split(separator: "/").contains(where: { $0.hasPrefix(".") || $0.lowercased().contains("sticker") }) else { return nil }
        return root + rest
    }

    private func inAlbum(_ items: [Item]) -> [Item] {
        guard let album else { return items }
        return items.filter { Self.album($0.path) == album }
    }

    /// The name people know a phone folder by.
    static func album(_ path: String?) -> String {
        let parts = (path ?? "").split(separator: "/").map(String.init)
        guard let root = parts.first?.lowercased() else { return "Other" }
        if path!.localizedCaseInsensitiveContains("whatsapp") { return "WhatsApp" }
        if root == "download" { return "Downloads" }
        guard parts.count > 1 else { return root == "dcim" ? "Camera" : parts[0] }
        // Cameras number their folders: 100ANDRO, 101MEDIA.
        if root == "dcim", parts[1].prefix(3).allSatisfy(\.isNumber) { return "Camera" }
        // Some phones, realme and OPPO among them, keep the albums people make one folder deeper.
        let name = parts.count > 2 && parts[1].lowercased() == "myalbums" ? parts[2] : parts[1]
        return name == name.lowercased() ? name.capitalized : name
    }

    private static func albums(in items: [Item]) -> [(name: String, count: Int)] {
        Dictionary(grouping: items) { album($0.path) }.map { ($0.key, $0.value.count) }
            .sorted { ($0.1, $1.0) > ($1.1, $0.0) }
    }

    /// Find every photo and video on the phone, newest first.
    func gather() {
        gatherTask?.cancel()
        guard let device, device.state == .ready, let storageID else { return }
        gathering = true
        let chosen = backup.folders(for: device.name)
        gatherTask = Task {
            var found: [Item] = [], complete = false
            for wait in [0.0, 1, 3] where !complete {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                found = []
                let outcome = try? await engine.run("gather", device: device.id, storage: storageID, ["roots": Self.mediaFolders, "whole": chosen]) {
                    let folder = $0.folder.map { Self.mediaPath($0) ?? $0 }
                    found += ($0.items ?? []).map { var item = $0; item.path = folder; return item }
                }
                guard !Task.isCancelled else { return }
                complete = outcome != nil && outcome?.missed != true
                unreadableMedia = outcome?.skipped ?? 0
            }
            unsure = !complete
            guard complete else {
                // Keep showing what was known. A failed search is not an empty phone.
                gathering = false
                backup.forget()
                readPhone()
                return
            }
            let newest = found.sorted { ($0.modified ?? 0, $0.id) > ($1.modified ?? 0, $1.id) }
            func only(_ types: Set<String>) -> [Item] {
                newest.filter {
                    types.contains(($0.name as NSString).pathExtension.lowercased())
                        && (chosen.isEmpty || !$0.name.hasPrefix(".") && Self.mediaPath($0.path ?? "") != nil)
                }
            }
            photos = only(Self.photoTypes)
            videos = only(Self.videoTypes)
            let media = Set((photos + videos).map(\.id))
            others = chosen.isEmpty ? [] : newest.filter { item in
                !media.contains(item.id) && chosen.contains { Backup.isInside(item.path ?? "", $0) }
            }
            gathering = false
            albums = [.photos: Self.albums(in: photos), .videos: Self.albums(in: videos)]
            if let album, !(albums[screen] ?? []).contains(where: { $0.name == album }) { self.album = nil }
            if !backingUp { recount() }
            readPhone()
        }
    }

    // MARK: The whole phone

    /// Read every folder in the background, for searching and folder sizes.
    private func readPhone() {
        indexTask?.cancel()
        guard let place else { return }
        indexTask = Task {
            var found: [Int: [Item]] = [:], missed: Set<Int> = [], shown = Date()
            let first = !index.usable
            index.begin()
            let outcome = try? await engine.run("walk", device: place.device, storage: place.storage) { [self] message in
                guard let items = message.items, !Task.isCancelled else { return }
                let folder = message.parent ?? Index.top, path = message.folder ?? ""
                found[folder, default: []] += items.map { Index.place($0, folder, path) }
                if message.missed == true { missed.insert(folder) }
                guard first, Date().timeIntervalSince(shown) > 1 else { return }
                shown = Date()
                index.preview(found)
                find()
            }
            guard !Task.isCancelled else { return }
            guard outcome != nil else { return index.stop() }
            await index.finish(found, missed: missed)
            guard !Task.isCancelled else { return }
            items = sorted(items)
            find()
        }
    }

    /// Look for what's typed in the search field.
    func find() {
        findTask?.cancel()
        guard showsResults else { return index.clear() }
        findTask = Task {
            // Wait for a pause in the typing.
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            await index.search(search, under: scope == .folder ? path.last?.id : nil, hidden: showHidden, order: order)
            guard !Task.isCancelled else { return }
            selection.formIntersection(index.results.map(\.id))
        }
    }

    /// Search from anywhere.
    func startSearch() {
        guard place != nil else { return }
        if screen != .files { show(.files) }
        isSearching = true
    }

    /// Open the folder something was found in, with it selected.
    func reveal(_ item: Item) {
        go(to: item.parent)
        selection = [item.id]
    }

    private func go(to folder: Int?) {
        path = folder.map { index.chain(to: $0).map { Folder(id: $0.id, name: $0.name) } } ?? []
        entry = 0
        forward = []
        isSearching = false
        load()
    }

    func open(_ item: Item) {
        guard item.folder else { return preview(item) }
        if showsResults { return go(to: item.id) }
        path.append(Folder(id: item.id, name: item.name))
        forward = []
        load()
    }

    var canGoBack: Bool { place != nil && screen != .home }

    func back() {
        guard canGoBack else { return }
        guard screen == .files, path.count > entry, let last = path.popLast() else { return show(.home) }
        forward.append(last)
        load()
        if let id = last.id { selection = [id] }
    }

    func goForward() {
        guard let next = forward.popLast() else { return }
        path.append(next)
        load()
    }

    /// Show what we know at once, then bring it up to date.
    func load() {
        loadTask?.cancel()
        guard let place else { return }
        search = ""
        selection = []
        problem = nil
        unreadable = 0
        let known = cache[place]
        items = sorted(known ?? [])
        refresh(quietly: known != nil)
    }

    func refresh(quietly: Bool = true) {
        loadTask?.cancel()
        guard let place else { return }
        loading = !quietly
        loadTask = Task {
            var found: [Item] = [], shown = Date.distantPast
            do {
                let outcome = try await engine.run(
                    "list", device: place.device, storage: place.storage, ["parent": place.folder as Any? ?? NSNull()]
                ) { message in
                    found += message.items ?? []
                    guard !quietly, self.place == place, Date().timeIntervalSince(shown) > 0.5 else { return }
                    shown = Date()
                    self.items = self.sorted(found)
                }
                guard self.place == place, !Task.isCancelled else { return }
                cache[place] = found
                let folders = path.map(\.name).joined(separator: "/")
                Task { await index.update(place.folder, path: folders, found) }
                if place.folder == nil { root = found }
                let fresh = sorted(found)
                if fresh != items { items = fresh }
                selection.formIntersection(found.map(\.id))
                unreadable = outcome.skipped ?? 0
                problem = nil
            } catch {
                guard self.place == place, !Task.isCancelled else { return }
                problem = error.localizedDescription
            }
            loading = false
        }
    }

    private func sorted(_ list: [Item]) -> [Item] {
        list.map { item in
            guard item.folder else { return item }
            var item = item
            item.size = index.sizes[item.id] ?? 0
            return item
        }
        .sorted(using: order)
    }
    func sort(by comparator: KeyPathComparator<Item>) {
        order = [comparator, KeyPathComparator(\Item.name, comparator: .localizedStandard)]
        items = sorted(items)
        find()
    }

    // MARK: Copying

    private static func describe(_ names: [String]) -> String {
        names.count == 1 ? "“\(names[0])”" : "\(names.count) items"
    }

    enum Clash { case skip, keepBoth }
    /// Asks what to do about names that are taken. Nil means don't copy.
    @ObservationIgnored var askAboutClash: ([String]) -> Clash? = { names in
        let alert = NSAlert()
        alert.messageText = names.count == 1 ? "“\(names[0])” is already there" : "\(names.count) of these are already there"
        alert.informativeText = "You can skip files with the same name and size, and copy only what’s missing or different. Nothing is replaced either way."
        alert.addButton(withTitle: "Skip What’s There")
        alert.addButton(withTitle: "Keep Both")
        alert.addButton(withTitle: "Cancel")
        return switch alert.runModal() {
        case .alertFirstButtonReturn: .skip
        case .alertSecondButtonReturn: .keepBoth
        default: nil
        }
    }

    /// Copy to a folder the person chose, asking first if some of it is there already.
    func save(_ list: [Item], to folder: URL) {
        let taken = list.map(\.name).filter {
            FileManager.default.fileExists(atPath: folder.appending(path: $0.replacing("/", with: "_")).path)
        }
        if taken.isEmpty { copyToMac(list, to: folder) }
        else if let answer = askAboutClash(taken) { copyToMac(list, to: folder, skip: answer == .skip) }
    }

    @discardableResult
    func copyToMac(_ list: [Item], to folder: URL, names: [Int: String] = [:], skip: Bool = false,
                   then finish: @escaping (Result<[URL], any Error>) -> Void = { _ in }) -> Transfer? {
        guard let place, !list.isEmpty else { return nil }
        let picks = list.map { item -> [String: Any] in
            var pick: [String: Any] = ["id": item.id]
            pick["name"] = names[item.id]
            pick["known"] = item.known
            return pick
        }
        let transfer = Transfer(toMac: true, label: Self.describe(list.map(\.name)))
        begin(transfer, "get", place, ["items": picks, "dest": folder.path, "skip": skip], finish)
        return transfer
    }

    /// Into the given folder, or the one on screen. Anywhere else, new files belong in Download.
    func copyToPhone(_ urls: [URL], into folder: Item? = nil) {
        guard let place, canWrite, !urls.isEmpty else { return }
        let parent = folder?.id ?? (screen == .files && !showsResults ? place.folder : shortcut("Download")?.id)
        let there = cache[Place(device: place.device, storage: place.storage, folder: parent)] ?? index.contents(of: parent) ?? []
        let names = Set(there.map { $0.name.lowercased() })
        let taken = urls.map(\.lastPathComponent).filter { names.contains($0.lowercased()) }
        guard !taken.isEmpty else { return put(urls, into: parent, place) }
        // Finder waits for a drop to end, so answer it before asking.
        DispatchQueue.main.async { [self] in
            if let answer = askAboutClash(taken) { put(urls, into: parent, place, skip: answer == .skip) }
        }
    }

    private func put(_ urls: [URL], into parent: Int?, _ place: Place, skip: Bool = false) {
        let transfer = Transfer(toMac: false, label: Self.describe(urls.map(\.lastPathComponent)))
        begin(transfer, "put", place, ["paths": urls.map(\.path), "parent": parent as Any? ?? NSNull(), "skip": skip]) { [weak self] _ in
            guard let self else { return }
            cache[Place(device: place.device, storage: place.storage, folder: parent)] = nil
            if self.place == place { refresh() }
            gather()
        }
    }

    func begin(_ transfer: Transfer, _ command: String, _ place: Place, _ fields: [String: Any], reveal: URL? = nil,
               saved: @escaping (Int) -> Void = { _ in }, _ finish: @escaping (Result<[URL], any Error>) -> Void) {
        transfers.removeAll { $0.state == .finished }
        transfers.append(transfer)
        transfer.task = Task {
            let awake = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Copying files")
            defer { ProcessInfo.processInfo.endActivity(awake) }
            do {
                let outcome = try await engine.run(command, device: place.device, storage: place.storage, fields) {
                    if $0.type == "saved" { $0.item.map(saved) } else { transfer.update($0) }
                } started: { id in
                    transfer.hold = { [engine] in engine.pause(id, $0) }
                }
                transfer.outcome = outcome
                if let reveal { transfer.outcome.paths = [reveal.path] }
                transfer.state = .finished
                finish(.success((outcome.paths ?? []).map { URL(filePath: $0) }))
                if (outcome.failed ?? []).isEmpty, (outcome.skipped ?? 0) == 0 {
                    try? await Task.sleep(for: .seconds(5))
                    dismiss(transfer)
                }
            } catch {
                if (error as? EngineError)?.cancelled == true {
                    dismiss(transfer)
                } else {
                    transfer.state = .failed(error.localizedDescription)
                }
                if transfer.toMac, let folder = fields["dest"] as? String { removeLeftovers(in: folder, deep: transfer.isBackup) }
                finish(.failure(error))
            }
        }
    }

    /// The helper cleans up after itself, unless it was the helper that failed.
    private func removeLeftovers(in folder: String, deep: Bool) {
        guard let crashed = engine.crashed else { return }
        let inside = { (path: String) in ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).map { path + "/" + $0 } }
        let everything = { (FileManager.default.enumerator(atPath: folder)?.allObjects as? [String] ?? []).map { folder + "/" + $0 } }
        for path in deep ? everything() : inside(folder)
        where (path as NSString).lastPathComponent.hasPrefix(".mtp-\(crashed)-") {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    /// Add one that is run from elsewhere, such as a phone sending over Wi-Fi.
    func show(_ transfer: Transfer) {
        transfers.removeAll { $0.state == .finished }
        transfers.append(transfer)
    }

    func dismissSoon(_ transfer: Transfer) {
        Task {
            try? await Task.sleep(for: .seconds(8))
            dismiss(transfer)
        }
    }

    func dismiss(_ transfer: Transfer) { transfers.removeAll { $0.id == transfer.id } }

    func saveToDownloads() {
        save(selected, to: .downloadsDirectory)
    }

    /// The total, unless a folder is included whose size isn't known.
    var selectedSize: Int? {
        let list = selected
        return list.contains { $0.folder && index.sizes[$0.id] == nil } ? nil : list.reduce(0) { $0 + ($1.folder ? index.sizes[$1.id] ?? 0 : $1.size) }
    }

    func saveToFolder() {
        let list = selected
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Save"
        panel.message = "Choose where to save \(Self.describe(list.map(\.name)))."
        if panel.runModal() == .OK, let url = panel.url { save(list, to: url) }
    }

    func addFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Copy to Phone"
        if panel.runModal() == .OK { copyToPhone(panel.urls) }
    }

    func paste() {
        copyToPhone(NSPasteboard.general.fileURLs)
    }

    func preview(_ item: Item) {
        guard !item.folder else { return }
        let folder = scratch.appending(path: "\(item.id)-\(Int(item.modified ?? 0))", directoryHint: .isDirectory)
        if let ready = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first(where: { !$0.lastPathComponent.hasPrefix(".mtp-") }) {
            return Preview.shared.show(ready)
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var transfer: Transfer?
        transfer = copyToMac([item], to: folder) { [weak self] result in
            if let transfer { self?.dismiss(transfer) }
            if case .success(let urls) = result, let url = urls.first { Preview.shared.show(url) }
        }
    }

    // MARK: Edits

    private func edit(_ command: String, _ fields: [String: Any], then finish: @escaping (Outcome) -> Void = { _ in }) {
        guard let place else { return }
        Task {
            do {
                let outcome = try await engine.run(command, device: place.device, storage: place.storage, fields)
                if let failure = outcome.failed?.first { alert = failure.why }
                finish(outcome)
            } catch { alert = error.localizedDescription }
            if self.place == place { refresh() }
        }
    }

    func newFolder() {
        guard let place else { return }
        edit("mkdir", ["name": "New Folder", "parent": place.folder as Any? ?? NSNull()]) { [weak self] outcome in
            guard let self, let id = outcome.item, let name = outcome.name, self.place == place else { return }
            items = sorted(items + [Item(id: id, name: name, folder: true, size: 0, modified: Date().timeIntervalSince1970)])
            selection = [id]
            renaming = id
        }
    }

    func rename(_ item: Item, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != item.name, let place else { return }
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i].name = name }
        // Something found by searching is usually in another folder.
        let parent = item.parent.map { $0 == Index.top ? nil : $0 } ?? place.folder
        edit("rename", ["item": item.id, "name": name, "parent": parent as Any? ?? NSNull()]) { [weak self] outcome in
            guard let self else { return }
            index.rename(item, to: outcome.name ?? name)
            cache[Place(device: place.device, storage: place.storage, folder: parent)] = nil
            find()
        }
    }

    func delete(_ list: [Item]) {
        let gone = Set(list.map(\.id))
        edit("delete", ["items": list.map(\.id)]) { [weak self] outcome in
            guard let self, (outcome.failed ?? []).isEmpty else { return }
            photos.removeAll { gone.contains($0.id) }
            videos.removeAll { gone.contains($0.id) }
            others.removeAll { gone.contains($0.id) }
            selection.subtract(gone)
            cache = [:]
            Task { await self.index.remove(gone); self.find() }
            albums = [.photos: Self.albums(in: photos), .videos: Self.albums(in: videos)]
            if !backingUp { recount() }
        }
    }
}

extension NSPasteboard {
    var fileURLs: [URL] {
        readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
}
