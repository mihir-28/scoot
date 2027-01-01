import Foundation

/// How to rename many files at once. The ending of a name always stays.
nonisolated struct Renaming: Equatable, Sendable {
    enum Way: String, CaseIterable, Sendable { case number = "Name and Number", replace = "Replace Text", add = "Add Text" }
    var way = Way.number
    var name = "", start = 1
    var find = "", with = ""
    var before = "", after = ""

    func names(for old: [String]) -> [String] {
        let digits = max(3, String(start + max(0, old.count - 1)).count)
        return old.enumerated().map { i, old in
            let (stem, ending) = Self.split(old)
            let new = switch way {
            case .number: "\(name) " + String(repeating: "0", count: max(0, digits - String(start + i).count)) + String(start + i)
            case .replace: find.isEmpty ? stem : stem.replacingOccurrences(of: find, with: with)
            case .add: before + stem + after
            }
            return new == stem ? old : Self.allowed(new) + ending
        }
    }

    /// Whether there's enough to go on.
    var isReady: Bool {
        switch way {
        case .number: !name.trimmingCharacters(in: .whitespaces).isEmpty
        case .replace: !find.isEmpty
        case .add: !(before + after).isEmpty
        }
    }

    static func split(_ name: String) -> (stem: String, ending: String) {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, "") }
        return (String(name[..<dot]), String(name[dot...]))
    }

    /// What Android takes, by the engine's own rules, so the preview is honest.
    static func allowed(_ name: String) -> String {
        String(String.UnicodeScalarView(name.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.map {
            $0.properties.generalCategory == .control || "\"*/:<>?\\|".unicodeScalars.contains($0) ? "_" : $0
        }))
    }

    /// What's wrong with the new names, by position. `folders` says where each file is, and `taken` holds
    /// the names of everything in those folders.
    static func problems(_ old: [String], _ new: [String], folders: [String], taken: [String: Set<String>]) -> [Int: String] {
        var wrong: [Int: String] = [:], given: [String: [String: Int]] = [:]
        // Names that these files give up are free again.
        var leaving: [String: Set<String>] = [:]
        for (folder, name) in zip(folders, old) { leaving[folder, default: []].insert(name.lowercased()) }
        for (i, name) in new.enumerated() {
            let folder = folders[i], key = name.lowercased()
            if split(name).stem.isEmpty || name.hasPrefix(".") && !old[i].hasPrefix(".") { wrong[i] = "Needs a name" }
            else if let other = given[folder]?[key] { wrong[i] = "Same as another"; wrong[other] = wrong[other] ?? "Same as another" }
            else if taken[folder]?.contains(key) == true, leaving[folder]?.contains(key) != true { wrong[i] = "Already used" }
            given[folder, default: [:]][key] = i
        }
        return wrong
    }
}
