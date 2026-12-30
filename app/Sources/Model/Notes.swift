import Foundation

/// What changed in one version, from its release notes.
nonisolated struct Notes: Identifiable, Equatable, Sendable {
    enum Block: Equatable, Sendable { case heading(String), item(mark: String, String), text(String), code(String) }
    let version: String, date: Date?, blocks: [Block]
    var id: String { version }

    /// Every published version, newest first.
    static func read(_ data: Data) -> [Notes]? {
        struct Release: Decodable { let tag_name: String, body: String?, published_at: Date?, draft: Bool, prerelease: Bool }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode([Release].self, from: data).filter { !$0.draft && !$0.prerelease }.map {
            Notes(version: $0.tag_name.hasPrefix("v") ? String($0.tag_name.dropFirst()) : $0.tag_name, date: $0.published_at, blocks: blocks($0.body ?? ""))
        }
        .sorted { Updater.isNewer($0.version, than: $1.version) }
    }

    /// The parts of Markdown that release notes use. How to install is left out: whoever reads this already has.
    static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = [], code: [String]?, skipping = false
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init) {
            let plain = line.trimmingCharacters(in: .whitespaces)
            if plain.hasPrefix("```") {
                if let lines = code { if !skipping { blocks.append(.code(lines.joined(separator: "\n"))) }; code = nil } else { code = [] }
                continue
            }
            if code != nil { code?.append(line); continue }
            if plain.hasPrefix("#") {
                let title = plain.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                let simple = title.lowercased().replacing("’", with: "'")
                skipping = simple.hasPrefix("install")
                // The version is already a title for these.
                if !skipping, !["what's new", "what's in it"].contains(simple) { blocks.append(.heading(title)) }
            } else if skipping || plain.isEmpty {
                continue
            } else if plain.hasPrefix("- ") || plain.hasPrefix("* ") {
                blocks.append(.item(mark: "•", String(plain.dropFirst(2))))
            } else if let step = plain.prefixMatch(of: #/(\d+\.)\s+/#) {
                blocks.append(.item(mark: String(step.1), String(plain[step.range.upperBound...])))
            } else {
                blocks.append(.text(plain))
            }
        }
        return blocks
    }
}
