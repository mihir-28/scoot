import Foundation

/// Everything on the phone, remembered on the Mac, so searching is instant and folders can show their size.
@Observable final class Index {
    enum Stage { case empty, reading, ready }
    /// Stands for the top folder, which has no number of its own.
    nonisolated static let top = -1

    private(set) var stage = Stage.empty
    /// Only folders that were read completely are in here.
    private(set) var sizes: [Int: Int] = [:]
    private(set) var results: [Item] = []
    /// What's in each folder.
    @ObservationIgnored private var folders: [Int: [Item]] = [:]
    @ObservationIgnored private var missed: Set<Int> = []
    @ObservationIgnored private var change = 0

    var usable: Bool { !folders.isEmpty }

    func forget() {
        stage = .empty
        sizes = [:]
        results = []
        folders = [:]
        missed = []
        change += 1
    }

    func begin() { stage = .reading }

    /// Something to search while the first reading is still going on.
    func preview(_ found: [Int: [Item]]) { folders = found }

    /// The reading didn't finish. What was known before is still worth having.
    func stop() { stage = sizes.isEmpty ? .empty : .ready }

    func finish(_ found: [Int: [Item]], missed: Set<Int>) async {
        folders = found
        self.missed = missed
        await measure()
        stage = .ready
    }

    private func measure() async {
        change += 1
        let now = change, folders = folders, missed = missed
        let sizes = await Task.detached { Self.sizes(folders, missed) }.value
        if change == now { self.sizes = sizes }
    }

    nonisolated static func sizes(_ folders: [Int: [Item]], _ missed: Set<Int>) -> [Int: Int] {
        var known: [Int: Int] = [:], seen: Set<Int> = []
        /// Nil when anything inside couldn't be read. A size that is too small is worse than none.
        func size(_ id: Int) -> Int? {
            if let size = known[id] { return size }
            guard seen.insert(id).inserted, let inside = folders[id] else { return nil }
            var total = 0, whole = !missed.contains(id)
            for item in inside {
                if !item.folder { total += item.size } else if let size = size(item.id) { total += size } else { whole = false }
            }
            guard whole else { return nil }
            known[id] = total
            return total
        }
        _ = size(top)
        return known
    }

    // MARK: Keeping up with changes

    /// A folder was just opened, so what's in it is known for certain.
    func update(_ folder: Int?, path: String, _ items: [Item]) async {
        let id = folder ?? Self.top
        guard stage == .ready, folders[id] != nil else { return }
        let fresh = items.map { Self.place($0, id, path) }
        guard Set(fresh.map(\.id)) != Set(folders[id]!.map(\.id)) || fresh.contains(where: { !folders[id]!.contains($0) }) else { return }
        folders[id] = fresh
        await measure()
    }

    nonisolated static func place(_ item: Item, _ folder: Int, _ path: String) -> Item {
        var item = item
        item.parent = folder
        item.path = path
        return item
    }

    func remove(_ gone: Set<Int>) async {
        for (id, items) in folders where items.contains(where: { gone.contains($0.id) }) {
            folders[id] = items.filter { !gone.contains($0.id) }
        }
        await measure()
    }

    func contents(of folder: Int?) -> [Item]? { folders[folder ?? Self.top] }

    /// The names used in these folders. Android ignores letter case, so everything is in lower case.
    func names(in wanted: Set<String>) -> [String: Set<String>] {
        var names: [String: Set<String>] = [:]
        for items in folders.values {
            guard let path = items.first?.path else { continue }
            let folder = (Browser.mediaPath(path) ?? path).lowercased()
            if wanted.contains(folder) { names[folder, default: []].formUnion(items.map { $0.name.lowercased() }) }
        }
        return names
    }

    func rename(_ item: Item, to name: String) {
        guard let parent = item.parent, let i = folders[parent]?.firstIndex(where: { $0.id == item.id }) else { return }
        folders[parent]?[i].name = name
    }

    // MARK: Finding

    /// The folders leading to this one, from the top.
    func chain(to id: Int) -> [Item] {
        let all = Dictionary(folders.values.joined().filter(\.folder).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var chain: [Item] = [], at = id
        while let item = all[at], !chain.contains(where: { $0.id == at }) {
            chain.insert(item, at: 0)
            at = item.parent ?? Self.top
        }
        return chain
    }

    func search(_ text: String, filter: Filter, under folder: Int?, hidden: Bool, order: [KeyPathComparator<Item>]) async {
        let folders = folders, sizes = sizes
        let work = Task.detached { Self.find(text, filter: filter, in: folders, under: folder ?? Self.top, hidden: hidden, sizes: sizes).sorted(using: order) }
        let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        if !Task.isCancelled, found != results { results = found }
    }

    func clear() { if !results.isEmpty { results = [] } }

    /// Every word has to be in the name, or in the folders leading to it, and at least one in the name.
    /// Without any words, it's everything the filter lets through.
    nonisolated static func find(_ text: String, filter: Filter = Filter(), in folders: [Int: [Item]], under top: Int, hidden: Bool, sizes: [Int: Int] = [:]) -> [Item] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty || filter.isActive else { return [] }
        let now = Date()
        var found: [Item] = [], todo = [(top, [Bool](repeating: false, count: words.count))], seen: Set<Int> = []
        while let (folder, above) = todo.popLast(), !Task.isCancelled {
            guard seen.insert(folder).inserted else { continue }
            for var item in folders[folder] ?? [] where hidden || !item.name.hasPrefix(".") {
                let here = words.map { item.name.localizedStandardContains($0) }
                let all = zip(here, above).map { $0 || $1 }
                if item.folder {
                    todo.append((item.id, all))
                    item.size = sizes[item.id] ?? 0
                }
                if words.isEmpty || here.contains(true), all.allSatisfy(\.self), !filter.isActive || filter.matches(item, now: now) { found.append(item) }
            }
        }
        return found
    }
}
