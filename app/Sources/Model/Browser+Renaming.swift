import Foundation

/// Renaming many files at once.
extension Browser {
    /// What would be renamed: the files that are selected. Folders keep their names.
    var renameable: [Item] { canWrite && hasSelection ? selected.filter { !$0.folder } : [] }

    func startRenaming() {
        let list = renameable
        guard list.count > 1 else { return }
        // Photos are shown newest first, but people count from the first one taken.
        batch = screen == .files ? list : list.sorted { ($0.modified ?? 0, $0.id) < ($1.modified ?? 0, $1.id) }
    }

    /// The folder a file is in, spelled the way the backup knows it.
    func folder(of item: Item) -> String {
        let raw = item.path ?? path.map(\.name).joined(separator: "/")
        return Self.mediaPath(raw) ?? raw
    }

    func rename(_ list: [Item], to names: [String]) {
        guard let place, let phone = device?.name, batchTask == nil else { return }
        let pairs = zip(list, names).filter { $0.name != $1 }
        let places = Dictionary(pairs.map { ($0.0.id, folder(of: $0.0)) }, uniquingKeysWith: { a, _ in a })
        batchDone = 0
        batchTask = Task {
            var done: Set<Int> = [], trouble: String?
            do {
                let wanted = pairs.map { ["id": $0.id, "was": $0.name, "name": $1] as [String: Any] }
                let outcome = try await engine.run("rename_all", device: place.device, storage: place.storage, ["items": wanted]) { [self] message in
                    guard message.type == "saved", let id = message.item else { return }
                    done.insert(id)
                    batchDone = done.count
                }
                if let failed = outcome.failed, let first = failed.first {
                    trouble = failed.count == 1 ? "“\(first.name)” kept its name. \(first.why)"
                        : "\(failed.count) of \(pairs.count) files kept their names. “\(first.name)”: \(first.why)"
                }
            } catch {
                if (error as? EngineError)?.cancelled != true { trouble = error.localizedDescription + (done.isEmpty ? "" : " \(done.count) of \(pairs.count) files have their new names.") }
            }
            for (item, name) in pairs where done.contains(item.id) { backup.renamed(item, to: name, in: places[item.id] ?? "", phone: phone) }
            batchTask = nil
            batch = []
            cache = [:]
            refresh()
            gather()
            guard let trouble else { return }
            // Once the sheet is out of the way.
            try? await Task.sleep(for: .milliseconds(600))
            alert = trouble
        }
    }
}
