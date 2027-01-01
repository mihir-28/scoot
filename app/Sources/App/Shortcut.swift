import SwiftUI

/// Every key combination in the menus, in one place. The menus and the list in Help both come from here.
enum Shortcut: String, CaseIterable {
    case home = "Home", photos = "Photos", videos = "Videos", allFiles = "All Files", map = "Storage Map"
    case back = "Back", forward = "Forward", up = "Enclosing Folder", open = "Open"
    case find = "Find on Phone", refresh = "Refresh", hidden = "Show Hidden Files"
    case save = "Save to Downloads", saveTo = "Save To…", backUp = "Back Up New Photos", pause = "Pause Copying"
    case add = "Add Files…", paste = "Paste Files to Phone", send = "Send over Wi-Fi…", newFolder = "New Folder", delete = "Delete…"
    case help = "Scoot Help", shortcuts = "Keyboard Shortcuts", feedback = "Send Feedback…"

    var key: KeyEquivalent {
        switch self {
        case .home: "0"
        case .photos: "1"
        case .videos: "2"
        case .allFiles: "3"
        case .map: "4"
        case .back: "["
        case .forward: "]"
        case .up: .upArrow
        case .open: .downArrow
        case .find: "f"
        case .refresh: "r"
        case .hidden: "."
        case .save, .saveTo: "s"
        case .backUp: "b"
        case .pause: "p"
        case .add, .send: "o"
        case .paste: "v"
        case .newFolder: "n"
        case .delete: .delete
        case .help: "?"
        case .shortcuts: "/"
        case .feedback: "i"
        }
    }

    var modifiers: EventModifiers {
        switch self {
        case .hidden, .saveTo, .pause, .send, .newFolder, .feedback: [.command, .shift]
        case .paste: [.command, .option]
        default: .command
        }
    }

    /// The keys as macOS writes them, one by one.
    var caps: [String] {
        var caps: [String] = []
        if modifiers.contains(.option) { caps.append("⌥") }
        if modifiers.contains(.shift) { caps.append("⇧") }
        caps.append("⌘")
        switch key {
        case .upArrow: caps.append("↑")
        case .downArrow: caps.append("↓")
        case .delete: caps.append("⌫")
        default: caps.append(String(key.character).uppercased())
        }
        return caps
    }

    /// What it does, where the menu's own words need more.
    var explained: String {
        switch self {
        case .map: "See what takes up the space"
        case .up: "Go up a folder"
        case .open: "Open the selected item"
        case .find: "Search the phone"
        case .refresh: "Look for new photos and files"
        case .hidden: "Show or hide hidden files"
        case .saveTo: "Save to a folder you choose"
        case .backUp: "Back up new photos"
        case .pause: "Pause or resume copying"
        case .add: "Add files to the phone"
        case .paste: "Paste files copied in Finder"
        case .send: "Send files to a phone over Wi-Fi"
        case .newFolder: "New folder on the phone"
        case .delete: "Delete from the phone"
        case .feedback: "Report a problem or an idea"
        default: rawValue
        }
    }

    struct Row: Identifiable { let caps: [String], text: String; var id: String { text } }
    struct Section: Identifiable { let title: String, rows: [Row]; var id: String { title } }

    static func rows(_ list: Shortcut...) -> [Row] { list.map { Row(caps: $0.caps, text: $0.explained) } }
    /// Everything, the way Help shows it. Keys that aren't in a menu are written out.
    static let sections = [
        Section(title: "Get around", rows: rows(.home, .photos, .videos, .allFiles, .map, .back, .forward, .up, .open)),
        Section(title: "Look and find", rows: rows(.find) + [Row(caps: ["Space"], text: "Quick Look at the selected item")] + rows(.refresh, .hidden)),
        Section(title: "Select", rows: [
            Row(caps: ["⌘", "Click"], text: "Add one more, or take one out"), Row(caps: ["⇧", "Click"], text: "Everything up to there"),
            Row(caps: ["⌘", "A"], text: "Everything"), Row(caps: ["Esc"], text: "Nothing"),
        ]),
        Section(title: "Copy to the Mac", rows: rows(.save, .saveTo, .backUp, .pause)),
        Section(title: "Change the phone", rows: rows(.add, .paste, .send, .newFolder) + [Row(caps: ["Return"], text: "Rename, in All Files")] + rows(.delete)),
        Section(title: "Scoot", rows: [Row(caps: ["⌘", ","], text: "Settings")] + rows(.help, .shortcuts, .feedback)),
    ]
}

extension View {
    func keys(_ shortcut: Shortcut) -> some View { keyboardShortcut(shortcut.key, modifiers: shortcut.modifiers) }
}
