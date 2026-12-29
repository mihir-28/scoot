import AppKit

/// Copying both ways, moving, and the line of copies.
extension Browser {
    static func describe(_ names: [String]) -> String {
        names.count == 1 ? "“\(names[0])”" : "\(names.count) items"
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
    func copyToMac(_ list: [Item], to folder: URL, names: [Int: String] = [:], skip: Bool = false, remove: Bool = false,
                   then finish: @escaping (Result<[URL], any Error>) -> Void = { _ in }) -> Transfer? {
        guard let place, !list.isEmpty else { return nil }
        let picks = list.map { item -> [String: Any] in
            var pick: [String: Any] = ["id": item.id]
            pick["name"] = names[item.id]
            // Before anything is deleted, the phone has to say itself what this is.
            if !remove { pick["known"] = item.known }
            return pick
        }
        let transfer = Transfer(toMac: true, label: Self.describe(list.map(\.name)), isMove: remove)
        begin(transfer, "get", place, ["items": picks, "dest": folder.path, "skip": skip, "remove": remove], finish)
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
            // The phone may have come back in another port, which makes it another place.
            refresh()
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
                    transfer.next = { [engine] in engine.front(id) }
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

    /// Put a waiting copy before the others that wait.
    func doNext(_ transfer: Transfer) {
        guard transfer.waiting, let from = transfers.firstIndex(where: { $0 === transfer }),
              let to = transfers.firstIndex(where: \.waiting) else { return }
        transfer.next?()
        transfers.insert(transfers.remove(at: from), at: to)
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

    func moveToFolder() {
        let list = selected
        guard canWrite, !list.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Move"
        panel.message = "Choose where to move \(Self.describe(list.map(\.name))). Each file is deleted from the phone once it’s on the Mac. You can’t undo that."
        if panel.runModal() == .OK, let url = panel.url { move(list, to: url) }
    }

    func move(_ list: [Item], to folder: URL) {
        copyToMac(list, to: folder, remove: true) { [weak self] _ in
            // However it ended, some of it may be gone from the phone.
            guard let self else { return }
            cache = [:]
            refresh()
            gather()
        }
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
}
