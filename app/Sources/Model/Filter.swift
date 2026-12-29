import Foundation

/// Narrows a search to some files. With a filter on, folders are left out.
nonisolated struct Filter: Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable { case photos = "Photos", videos = "Videos", audio = "Audio", documents = "Documents" }
    enum Size: Int, CaseIterable, Sendable {
        case tens = 10_000_000, hundreds = 100_000_000, gigabytes = 1_000_000_000
        var title: String { "Over " + rawValue.formatted(.byteCount(style: .file)) }
    }
    enum Age: String, CaseIterable, Sendable { case week = "Last 7 Days", month = "Last 30 Days", year = "Last Year", older = "Older Than a Year" }

    var kind: Kind?, size: Size?, age: Age?
    var isActive: Bool { self != Filter() }

    static let audio: Set = ["mp3", "m4a", "aac", "flac", "wav", "ogg", "oga", "opus", "wma", "amr", "mid"]
    static let documents: Set = ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "odt", "ods", "odp", "rtf", "txt", "md", "csv",
                                 "epub", "pages", "numbers", "key", "html", "htm"]

    func matches(_ item: Item, now: Date = Date()) -> Bool {
        guard !item.folder, item.size > size?.rawValue ?? -1 else { return false }
        if let kind {
            let types = switch kind {
            case .photos: Browser.photoTypes
            case .videos: Browser.videoTypes
            case .audio: Self.audio
            case .documents: Self.documents
            }
            guard types.contains((item.name as NSString).pathExtension.lowercased()) else { return false }
        }
        guard let age else { return true }
        // A file without a date could be from any time.
        guard let modified = item.modified else { return false }
        let days = (now.timeIntervalSince1970 - modified) / 86_400
        return switch age {
        case .week: days <= 7
        case .month: days <= 30
        case .year: days <= 365
        case .older: days > 365
        }
    }
}
