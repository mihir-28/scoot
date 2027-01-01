import AppKit

/// A folder on the Mac that is kept on the phone too. New files go to the phone. Nothing is ever deleted
/// or replaced there, and nothing comes back.
nonisolated struct SyncedFolder: Codable, Hashable, Identifiable, Sendable {
    let mac: String
    /// The storage and the folder it goes into, such as Music. Nothing for the top.
    let storage: Int, into: String
    var id: Self { self }
    var name: String { (mac as NSString).lastPathComponent }
    var place: String { into.isEmpty ? name : into + "/" + name }
}

/// Which folders each phone keeps.
@Observable final class Sync {
    private static let key = "syncedFolders"
    private var all: [String: [SyncedFolder]]
    /// The list is open.
    var isOpen = false

    init() {
        all = Backup.store.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: [SyncedFolder]].self, from: $0) } ?? [:]
    }

    func folders(for phone: String) -> [SyncedFolder] { all[phone] ?? [] }

    func add(_ folder: SyncedFolder, for phone: String) {
        guard !folders(for: phone).contains(folder) else { return }
        all[phone, default: []].append(folder)
        keep()
    }

    func remove(_ folder: SyncedFolder, for phone: String) {
        all[phone]?.removeAll { $0 == folder }
        keep()
    }

    private func keep() { Backup.store.set(try? JSONEncoder().encode(all), forKey: Self.key) }
}

extension Browser {
    var syncedFolders: [SyncedFolder] { device.map { sync.folders(for: $0.name) } ?? [] }

    func isSyncing(_ folder: SyncedFolder) -> Bool { active.contains { $0.synced == folder } }

    /// Choose a folder on the Mac to keep in this one on the phone, and send it right away.
    func chooseSync(into path: String) {
        guard canWrite, let storageID else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Keep on Phone"
        panel.message = "Choose a folder to keep in \(path.isEmpty ? "the top folder of the phone" : "“\(path)” on the phone"). Scoot sends what’s new each time you sync, and never deletes anything there."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        startSyncing(SyncedFolder(mac: url.path, storage: storageID, into: path))
    }

    func startSyncing(_ folder: SyncedFolder) {
        guard let device else { return }
        // The phone's own photos would go round in circles.
        if let backup = backup.folder?.path, Backup.isInside(folder.mac, backup) || Backup.isInside(backup, folder.mac) {
            alert = "“\(folder.name)” holds the phone’s backup, so it can’t be kept on the phone as well."
            return
        }
        sync.add(folder, for: device.name)
        send(folder)
    }

    /// Send what the phone doesn't have yet.
    func send(_ folder: SyncedFolder) {
        guard let device, let place, !isSyncing(folder) else { return }
        guard device.storages.contains(where: { $0.id == folder.storage && $0.writable }) else {
            alert = "The storage “\(folder.name)” goes to isn’t in the phone, or can’t be changed."
            return
        }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.mac, isDirectory: &isFolder), isFolder.boolValue else {
            alert = "“\(folder.name)” isn’t on the Mac right now. If it’s on another drive, connect that first."
            return
        }
        let transfer = Transfer(toMac: false, label: "“\(folder.name)”", synced: folder)
        begin(transfer, "put", Place(device: place.device, storage: folder.storage, folder: nil),
              ["paths": [folder.mac], "parent": NSNull(), "into": folder.into, "skip": true]) { [weak self] result in
            guard let self else { return }
            if case .success = result {
                let sent = transfer.outcome.copied ?? 0
                transfer.headline = sent == 0 ? "“\(folder.name)” has nothing new to send" : "Sent \(sent == 1 ? "1 new file" : "\(sent.formatted()) new files") from “\(folder.name)”"
                guard sent > 0 else { return }
            }
            cache = [:]
            refresh()
            gather()
        }
    }

    func sendAllSynced() { syncedFolders.forEach(send) }
}
