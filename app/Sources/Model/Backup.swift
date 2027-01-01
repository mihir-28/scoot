import AppKit
import SwiftUI

/// Remembers which photos and videos are already on the Mac, so a backup copies only new ones.
///
/// The record is a plain list kept inside the backup folder. If that folder is thrown away the record
/// goes with it, and if photos are moved out of it afterwards they aren't copied again.
@Observable final class Backup {
    static var store = UserDefaults.standard
    static let recordName = ".scoot-backup"

    private(set) var folder: URL?
    private(set) var fresh: [Item] = []
    private(set) var freshBytes = 0
    private(set) var counted = false
    private(set) var last: Date?
    @ObservationIgnored private var record: FileHandle?

    init() { folder = Self.store.string(forKey: "backupFolder").map { URL(filePath: $0, directoryHint: .isDirectory) } }

    /// False when it is on a drive that isn't connected.
    var reachable: Bool { folder.map { FileManager.default.fileExists(atPath: $0.path) } ?? true }

    func use(_ url: URL) {
        folder = url
        counted = false
        Self.store.set(url.path, forKey: "backupFolder")
    }

    /// Each phone gets its own folder.
    func home(for phone: String) -> URL? {
        folder?.appending(path: phone.replacing("/", with: "_").replacing(":", with: "_"), directoryHint: .isDirectory)
    }

    // MARK: Folders to keep besides photos and videos

    private static let foldersKey = "backupFolders"

    /// Paths on this phone, such as Documents/Work.
    func folders(for phone: String) -> [String] {
        (Self.store.dictionary(forKey: Self.foldersKey) as? [String: [String]])?[phone] ?? []
    }

    func include(_ path: String, _ on: Bool, for phone: String) {
        var all = Self.store.dictionary(forKey: Self.foldersKey) as? [String: [String]] ?? [:]
        // Adding a folder covers those inside it.
        let others = (all[phone] ?? []).filter { !Self.isInside($0, path) }
        all[phone] = on ? (others + [path]).sorted() : others
        Self.store.set(all, forKey: Self.foldersKey)
    }

    /// Whether a path is this folder, or something in it. Android ignores letter case.
    static func isInside(_ path: String, _ folder: String) -> Bool {
        (path + "/").lowercased().hasPrefix(folder.lowercased() + "/")
    }

    /// Dates are left out, because phones don't say which time zone theirs are in.
    static func key(_ item: Item) -> String {
        "\(item.path ?? "")/\(item.name)|\(item.size)".replacing("\n", with: " ")
    }

    static func month(_ item: Item) -> String {
        guard let modified = item.modified else { return "No Date" }
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: Date(timeIntervalSince1970: modified))
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    func count(_ items: [Item], phone: String) {
        let record = home(for: phone)?.appending(path: Self.recordName)
        var known: Set<String> = []
        if let record, FileManager.default.fileExists(atPath: record.path) {
            // A record that can't be opened doesn't mean nothing was saved. Copying it all again would be wrong.
            guard let data = try? Data(contentsOf: record) else { return forget() }
            known = Set(String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init))
        }
        fresh = known.isEmpty ? items : items.filter { !known.contains(Self.key($0)) }
        freshBytes = fresh.reduce(0) { $0 + $1.size }
        last = record.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
        counted = true
    }

    func forget() {
        fresh = []
        freshBytes = 0
        counted = false
        last = nil
    }

    func begin(for phone: String) throws -> URL {
        guard let home = home(for: phone) else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let file = home.appending(path: Self.recordName)
        if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
        record = try FileHandle(forWritingTo: file)
        try record?.seekToEnd()
        return home
    }

    /// Written as each file lands, so stopping half-way loses nothing.
    func saved(_ item: Item) { try? record?.write(contentsOf: Data((Self.key(item) + "\n").utf8)) }

    /// A file that was backed up stays backed up under its new name.
    func renamed(_ item: Item, to name: String, in folder: String, phone: String) {
        var (old, new) = (item, item)
        (old.path, new.path, new.name) = (folder, folder, name)
        guard let file = home(for: phone)?.appending(path: Self.recordName), let data = try? Data(contentsOf: file),
              String(decoding: data, as: UTF8.self).split(separator: "\n").contains(Self.key(old)[...]) else { return }
        // A backup that's running has the list open, and writes where it left off.
        if record != nil { return saved(new) }
        guard let list = try? FileHandle(forWritingTo: file) else { return }
        defer { try? list.close() }
        _ = try? list.seekToEnd()
        try? list.write(contentsOf: Data((Self.key(new) + "\n").utf8))
    }

    func end() {
        try? record?.close()
        record = nil
    }

    /// The newest items that fit, leaving the Mac some room to breathe.
    static func fitting(_ items: [Item], in space: Int) -> [Item] {
        var left = space - 5_000_000_000
        return items.prefix { left -= $0.size; return left >= 0 }.map(\.self)
    }
}

extension Browser {
    var backingUp: Bool { active.contains { $0.isBackup } }

    func recount() {
        guard let device, !unsure, !gathering else { return backup.forget() }
        backup.count(photos + videos + others, phone: device.name)
    }

    /// The path on the phone of a folder in the list.
    func path(of item: Item) -> String {
        let parent = item.path ?? path.map(\.name).joined(separator: "/")
        return parent.isEmpty ? item.name : parent + "/" + item.name
    }

    func include(_ path: String, _ on: Bool) {
        guard let device else { return }
        backup.include(path, on, for: device.name)
        backup.forget()
        gather()
    }

    func chooseBackupFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = backup.folder ?? .picturesDirectory
        panel.prompt = "Back Up Here"
        panel.message = "Choose where to keep your phone’s photos and videos. Scoot sorts them into folders by month."
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        backup.use(url)
        recount()
        return true
    }

    func showBackup() {
        guard let device, let home = backup.home(for: device.name) else { return }
        let there = FileManager.default.fileExists(atPath: home.path)
        NSWorkspace.shared.open(there ? home : backup.folder ?? home)
    }

    func backUp() {
        guard place != nil, !backingUp else { return }
        if backup.folder == nil || !backup.reachable, !chooseBackupFolder() { return }
        guard let folder = backup.folder, !backup.fresh.isEmpty else { return }
        var items = backup.fresh.sorted { ($0.modified ?? 0) > ($1.modified ?? 0) }

        let space = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity) ?? .max
        let fitting = Backup.fitting(items, in: space)
        if fitting.count < items.count {
            let size = { (list: [Item]) in list.reduce(0) { $0 + $1.size }.formatted(.byteCount(style: .file)) }
            let alert = NSAlert()
            alert.messageText = "Not everything fits"
            alert.informativeText = "The new items take up \(size(items)), and this drive has \(space.formatted(.byteCount(style: .file))) free."
            if !fitting.isEmpty { alert.addButton(withTitle: "Back Up Newest \(size(fitting))") }
            alert.addButton(withTitle: "Choose Another Folder…")
            alert.addButton(withTitle: "Cancel")
            let answer = alert.runModal().rawValue - (fitting.isEmpty ? 0 : 1) - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            if answer == 0 { if chooseBackupFolder() { backUp() }; return }
            guard answer < 0 else { return }
            items = fitting
        }
        runBackup(items)
    }

    func runBackup(_ items: [Item]) {
        guard let place, let device else { return }
        let home: URL
        do { home = try backup.begin(for: device.name) } catch { return alert = error.localizedDescription }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Photos and videos go by month. Everything else keeps the folders it was in.
        let kept = Set(others.map(\.id))
        let picks = items.map { item -> [String: Any] in
            ["id": item.id, "to": kept.contains(item.id) ? item.path ?? "" : Backup.month(item), "known": item.known ?? [:]]
        }
        let transfer = Transfer(toMac: true, label: items.count == 1 ? "1 item" : "\(items.count.formatted()) items", isBackup: true)
        begin(transfer, "get", place, ["items": picks, "dest": home.path], reveal: home) { [weak self] id in
            if let item = byID[id] { self?.backup.saved(item) }
        } _: { [weak self] _ in
            self?.backup.end()
            self?.recount()
        }
    }
}

/// The one button most people will come back for.
struct BackupButton: View {
    let browser: Browser
    private var backup: Backup { browser.backup }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            controls
            if let note { Text(note).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).truncationMode(.middle) }
        }
    }

    /// The phone or the record couldn't be read. Never guess what's backed up.
    private var troubled: Bool { !backup.counted && !browser.gathering && !browser.backingUp && browser.place != nil }

    private var controls: some View {
        HStack(spacing: 10) {
            if troubled {
                Button { browser.gather() } label: { Label("Check Again", systemImage: "arrow.clockwise").font(.system(size: 14)) }
                    .buttonStyle(MainAction(wide: true))
            } else if backup.counted, backup.fresh.isEmpty, !browser.backingUp, backup.reachable {
                Label(browser.photos.isEmpty && browser.videos.isEmpty && browser.others.isEmpty ? "No photos to back up" : "Everything is backed up", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            } else {
                Button { if let paused { paused.pause(false) } else { browser.backUp() } } label: {
                    Label(title, systemImage: paused == nil ? "arrow.down.to.line" : "play.fill")
                        .font(.system(size: 14)).monospacedDigit()
                        .contentTransition(.numericText())
                }
                .buttonStyle(MainAction(wide: true))
                .disabled((!backup.counted || browser.backingUp) && paused == nil)
            }
            Menu {
                Button("Show Backup in Finder", systemImage: "folder") { browser.showBackup() }.disabled(backup.folder == nil || !backup.reachable)
                Button("Change Backup Folder…", systemImage: "folder.badge.gearshape") { _ = browser.chooseBackupFolder() }.disabled(browser.backingUp)
                Section("Besides photos and videos") {
                    let folders = browser.device.map { backup.folders(for: $0.name) } ?? []
                    ForEach(folders, id: \.self) { folder in
                        Button("Stop Backing Up “\(folder)”", systemImage: "minus.circle") { browser.include(folder, false) }.disabled(browser.backingUp)
                    }
                    Button(folders.isEmpty ? "Right-click a folder in All Files to add it" : "Add More in All Files", systemImage: "plus") { browser.show(.files) }
                }
            } label: { Image(systemName: "ellipsis").frame(width: 20, height: 26) }
                .buttonStyle(.glass).controlSize(.large).menuIndicator(.hidden).fixedSize()
                .help("Backup options")
                .accessibilityLabel("Backup options")
        }
    }

    private var paused: Transfer? { browser.active.first { $0.isBackup && $0.wantsPause } }

    private var title: String {
        if paused != nil { return "Resume Backup" }
        if browser.backingUp { return "Backing up…" }
        if !backup.counted { return "Looking for what’s new…" }
        if !backup.reachable { return "Backup drive isn’t connected" }
        let count = backup.fresh.count
        return "Back Up \(count.formatted()) New \(count == 1 ? "Item" : "Items")"
    }

    private var note: String? {
        if troubled { return browser.unsure ? "Scoot couldn’t read everything just now" : "Scoot couldn’t open the list of what’s backed up" }
        // Always a line here, so the page doesn't shift when a backup starts.
        if browser.backingUp { return "You can keep using Scoot meanwhile" }
        guard backup.counted else { return " " }
        if backup.fresh.isEmpty, browser.unreadableMedia > 0 { return "Except \(browser.unreadableMedia) the phone couldn’t read" }
        guard let folder = backup.folder else {
            return backup.fresh.isEmpty ? nil : "\(backup.freshBytes.formatted(.byteCount(style: .file))) \(browser.others.isEmpty ? "of photos and videos" : "to back up")"
        }
        if !backup.reachable { return "Connect it, or click to choose another folder" }
        if !backup.fresh.isEmpty { return "\(backup.freshBytes.formatted(.byteCount(style: .file))), saved to “\(folder.lastPathComponent)”" }
        return backup.last.map { "Last backup " + $0.formatted(.relative(presentation: .named)) }
    }
}
