import AppKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// The file list. AppKit's own table, so selection, type-to-find, renaming and dragging
/// behave exactly as they do in Finder.
struct FileTable: NSViewRepresentable {
    let browser: Browser

    func makeCoordinator() -> Coordinator { Coordinator(browser) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = Table()
        table.browser = browser
        table.style = .inset
        table.rowHeight = 34
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = false
        table.usesAlternatingRowBackgroundColors = false
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.setAccessibilityLabel("Files")
        for (id, title, width, minimum) in [("name", "Name", 380.0, 180.0), ("where", "Where", 170, 100), ("date", "Date Modified", 170, 120), ("size", "Size", 80, 64)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = width
            column.minWidth = minimum
            if id != "where" { column.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: id == "name") } else { column.isHidden = true }
            if id == "size" { column.headerCell.alignment = .right }
            table.addTableColumn(column)
        }
        table.sortDescriptors = [browser.sorting]
        let coordinator = context.coordinator
        table.dataSource = coordinator
        table.delegate = coordinator
        table.target = coordinator
        table.doubleAction = #selector(Coordinator.openClicked)
        table.menu = NSMenu()
        table.menu?.delegate = coordinator
        table.registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) })
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setDraggingSourceOperationMask([], forLocal: true)
        coordinator.table = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let table = scroll.documentView as? Table
        table?.tableColumn(withIdentifier: .init("where"))?.isHidden = !browser.showsResults
        if browser.biggestFirst {
            DispatchQueue.main.async { [browser] in
                browser.biggestFirst = false
                table?.sortDescriptors = [NSSortDescriptor(key: "size", ascending: false)]
            }
        }
        context.coordinator.sizes = browser.index.sizes
        context.coordinator.show(browser.visible, selecting: browser.selection, renaming: browser.renaming)
    }

    final class Table: NSTableView {
        weak var browser: Browser?

        // Select or drag straight away, even when Finder is the window in front.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func keyDown(with event: NSEvent) {
            switch event.charactersIgnoringModifiers {
            case " ":
                if let panel = Preview.shared.openPanel { panel.orderOut(nil) }
                else if let item = browser?.selected.first { browser?.preview(item) }
            case "\r" where selectedRowIndexes.count == 1:
                editColumn(0, row: selectedRow, with: nil, select: true)
            default:
                super.keyDown(with: event)
            }
        }
        // Finder shows the menu for the row under the pointer, selecting it first.
        override func menu(for event: NSEvent) -> NSMenu? {
            let row = row(at: convert(event.locationInWindow, from: nil))
            if row >= 0, !selectedRowIndexes.contains(row) {
                selectRowIndexes([row], byExtendingSelection: false)
            } else if row < 0 {
                deselectAll(nil)
            }
            return super.menu(for: event)
        }
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate,
                             NSMenuDelegate {
        let browser: Browser
        weak var table: Table?
        let promises: Promises
        private var items: [Item] = []
        /// How big folders are, where that's known.
        var sizes: [Int: Int] = [:]
        private var shownSizes: [Int: Int] = [:]
        private var applying = false

        init(_ browser: Browser) {
            self.browser = browser
            promises = Promises(browser)
        }

        /// A name is being typed, and reloading now would throw it away.
        private var isTyping: Bool {
            guard let table, let editor = table.window?.firstResponder as? NSText,
                  let field = editor.delegate as? NSView else { return false }
            return field.isDescendant(of: table)
        }

        func show(_ new: [Item], selecting ids: Set<Int>, renaming: Int?) {
            guard let table else { return }
            applying = true
            if new != items || sizes != shownSizes, !isTyping {
                items = new
                shownSizes = sizes
                table.reloadData()
            }
            let rows = IndexSet(items.indices.filter { ids.contains(items[$0].id) })
            if rows != table.selectedRowIndexes {
                table.selectRowIndexes(rows, byExtendingSelection: false)
                if rows.count == 1, let row = rows.first { table.scrollRowToVisible(row) }
            }
            applying = false
            if let renaming, let row = items.firstIndex(where: { $0.id == renaming }) {
                DispatchQueue.main.async { [browser] in
                    guard browser.renaming == renaming else { return }
                    browser.renaming = nil
                    table.scrollRowToVisible(row)
                    table.window?.makeFirstResponder(table)
                    table.editColumn(0, row: row, with: nil, select: true)
                }
            }
        }

        // MARK: Rows

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        func tableView(_ table: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, items.indices.contains(row) else { return nil }
            let item = items[row], isName = column.identifier.rawValue == "name"
            let cell = table.makeView(withIdentifier: column.identifier, owner: nil) as? NSTableCellView
                ?? makeCell(column.identifier, isName: isName)
            switch column.identifier.rawValue {
            case "name":
                cell.textField?.stringValue = item.name
                cell.imageView?.image = Icons.image(for: item)
                cell.alphaValue = item.name.hasPrefix(".") ? 0.55 : 1
            case "where":
                cell.textField?.stringValue = item.path.map { $0.isEmpty ? "Top folder" : $0.replacing("/", with: " › ") } ?? ""
                cell.textField?.lineBreakMode = .byTruncatingHead
                cell.toolTip = cell.textField?.stringValue
            case "date":
                cell.textField?.stringValue = item.modified.map {
                    Date(timeIntervalSince1970: $0).formatted(date: .abbreviated, time: .shortened)
                } ?? "—"
            default:
                cell.textField?.stringValue = (item.folder ? sizes[item.id] : item.size)?.formatted(.byteCount(style: .file)) ?? "—"
            }
            return cell
        }

        private func makeCell(_ id: NSUserInterfaceItemIdentifier, isName: Bool) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = id
            let text = NSTextField(labelWithString: "")
            text.translatesAutoresizingMaskIntoConstraints = false
            text.lineBreakMode = isName ? .byTruncatingMiddle : .byTruncatingTail
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            cell.addSubview(text)
            cell.textField = text
            var leading = text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2)
            if isName {
                text.isEditable = true
                text.delegate = self
                text.focusRingType = .default
                let icon = NSImageView()
                icon.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(icon)
                cell.imageView = icon
                leading = text.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 9)
                NSLayoutConstraint.activate([
                    icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    icon.widthAnchor.constraint(equalToConstant: 24),
                    icon.heightAnchor.constraint(equalToConstant: 24),
                ])
            } else {
                text.textColor = .secondaryLabelColor
                text.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
                text.alignment = id.rawValue == "size" ? .right : .natural
            }
            NSLayoutConstraint.activate([
                leading,
                text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        func tableView(_ table: NSTableView, typeSelectStringFor column: NSTableColumn?, row: Int) -> String? {
            items.indices.contains(row) ? items[row].name : nil
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !applying, let table else { return }
            browser.selection = Set(table.selectedRowIndexes.compactMap { items.indices.contains($0) ? items[$0].id : nil })
        }

        func tableView(_ table: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
            guard let sort = table.sortDescriptors.first else { return }
            browser.sorting = sort
            let order: SortOrder = sort.ascending ? .forward : .reverse
            switch sort.key {
            case "date": browser.sort(by: KeyPathComparator(\.modified, order: order))
            case "size": browser.sort(by: KeyPathComparator(\.size, order: order))
            default: browser.sort(by: KeyPathComparator(\.name, comparator: .localizedStandard, order: order))
            }
        }

        @objc func openClicked() {
            guard let row = table?.clickedRow, items.indices.contains(row) else { return }
            browser.open(items[row])
        }

        // MARK: Renaming

        func controlTextDidEndEditing(_ note: Notification) {
            guard let field = note.object as? NSTextField, let table else { return }
            let row = table.row(for: field)
            guard items.indices.contains(row) else { return }
            let item = items[row], name = field.stringValue
            field.stringValue = item.name
            if note.userInfo?["NSTextMovement"] as? Int != NSTextMovement.cancel.rawValue { browser.rename(item, to: name) }
            DispatchQueue.main.async { [self] in
                table.window?.makeFirstResponder(table)
                // Catch up on anything that arrived while typing.
                show(browser.visible, selecting: browser.selection, renaming: nil)
            }
        }

        func tableView(_ table: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            items.indices.contains(row) ? promises.writer(for: items[row]) : nil
        }

        // MARK: Dropping onto the phone

        func tableView(_ table: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
            guard info.draggingSource as? NSTableView !== table, browser.canWrite else { return [] }
            // Highlight the folder under the pointer, or the whole list.
            if !(operation == .on && items.indices.contains(row) && items[row].folder) {
                table.setDropRow(-1, dropOperation: .on)
            }
            return .copy
        }

        func tableView(_ table: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool {
            browser.receive(info.draggingPasteboard, into: items.indices.contains(row) ? items[row] : nil)
        }

        // MARK: Context menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            browser.fill(menu) { [weak self] in
                guard let table = self?.table else { return }
                table.editColumn(0, row: table.selectedRow, with: nil, select: true)
            }
        }
    }
}

extension Browser {
    /// The menu for whatever is selected.
    func fill(_ menu: NSMenu, rename: (() -> Void)? = nil) {
        menu.removeAllItems()
        let chosen = selected
        func add(_ title: String, _ symbol: String, _ action: @escaping () -> Void) {
            let entry = ActionItem(title, action)
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(entry)
        }
        if let first = chosen.first {
            if chosen.count == 1 {
                add(first.folder ? "Open" : "Quick Look", first.folder ? "folder" : "eye") { self.open(first) }
            }
            if chosen.count == 1, showsResults { add("Show in Its Folder", "arrow.turn.down.right") { self.reveal(first) } }
            add("Save to Downloads", "arrow.down.circle") { self.saveToDownloads() }
            add("Save To…", "folder") { self.saveToFolder() }
            if screen == .files, chosen.count == 1, first.folder, let device, !backingUp {
                let path = path(of: first), kept = backup.folders(for: device.name)
                if kept.contains(path) { add("Remove from Backup", "minus.circle") { self.include(path, false) } }
                else if !kept.contains(where: { Backup.isInside(path, $0) }) { add("Include in Backup", "arrow.down.to.line") { self.include(path, true) } }
            }
            guard canWrite else { return }
            if screen == .files, chosen.count == 1, first.folder {
                let path = path(of: first)
                add("Sync a Mac Folder Here…", "arrow.trianglehead.2.clockwise") { self.chooseSync(into: path) }
            }
            add("Move to Mac…", "arrow.right.doc.on.clipboard") { self.moveToFolder() }
            menu.addItem(.separator())
            if chosen.count == 1, let rename { add("Rename", "pencil", rename) }
            let several = renameable.count
            if several > 1 { add("Rename \(several.formatted()) Files…", "pencil") { self.startRenaming() } }
            add("Delete…", "trash") { self.confirmingDelete = chosen }
        } else if canEditFolder {
            add("New Folder", "folder.badge.plus") { self.newFolder() }
            add("Add Files…", "plus") { self.addFiles() }
        }
    }
}

/// Hands files to Finder only once it knows where they should go.
final class Promises: NSObject, NSFilePromiseProviderDelegate {
    private let browser: Browser
    private var waiting: [URL: [(item: Item, name: String, done: ((any Error)?) -> Void)]] = [:]

    init(_ browser: Browser) { self.browser = browser }

    func writer(for item: Item) -> NSFilePromiseProvider {
        let type = item.folder ? UTType.folder : UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data
        let provider = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
        provider.userInfo = item
        return provider
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType type: String) -> String {
        ((provider.userInfo as? Item)?.name ?? "Untitled").replacing("/", with: "_")
    }

    func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { .main }

    /// Finder asks for each file separately. Gather them so the drag is one copy with one progress display.
    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping ((any Error)?) -> Void) {
        guard let item = provider.userInfo as? Item else { return completionHandler(CocoaError(.fileNoSuchFile)) }
        let folder = url.deletingLastPathComponent()
        waiting[folder, default: []].append((item, url.lastPathComponent, completionHandler))
        guard waiting[folder]?.count == 1 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in
            let batch = waiting.removeValue(forKey: folder) ?? []
            let names = Dictionary(batch.map { ($0.item.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            let started = browser.copyToMac(batch.map(\.item), to: folder, names: names) { result in
                if case .failure = result { batch.forEach { $0.done(CocoaError(.userCancelled)) } }
                else { batch.forEach { $0.done(nil) } }
            }
            if started == nil { batch.forEach { $0.done(CocoaError(.fileReadUnknown)) } }
        }
    }
}

final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func fire() { run() }
}

extension Browser {
    /// Files dropped from Finder, or from apps such as Photos that hand them over on request.
    func receive(_ pasteboard: NSPasteboard, into folder: Item?) -> Bool {
        let urls = pasteboard.fileURLs
        if !urls.isEmpty {
            copyToPhone(urls, into: folder)
            return true
        }
        let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        guard !promises.isEmpty else { return false }
        let inbox = scratch.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        var waiting = promises.count, arrived: [URL] = []
        for promise in promises {
            promise.receivePromisedFiles(atDestination: inbox, operationQueue: .main) { url, error in
                MainActor.assumeIsolated {
                    if error == nil { arrived.append(url) }
                    waiting -= 1
                    if waiting == 0 { self.copyToPhone(arrived, into: folder) }
                }
            }
        }
        return true
    }
}

enum Icons {
    private static var cache: [String: NSImage] = [:]
    static func image(for item: Item) -> NSImage {
        let key = item.folder ? "/" : (item.name as NSString).pathExtension.lowercased()
        if let image = cache[key] { return image }
        let type = item.folder ? UTType.folder : UTType(filenameExtension: key) ?? .data
        let image = NSWorkspace.shared.icon(for: type)
        cache[key] = image
        return image
    }
}

final class Preview: NSObject, QLPreviewPanelDataSource {
    static let shared = Preview()
    private var url: URL?

    var openPanel: QLPreviewPanel? {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible else { return nil }
        return panel
    }
    func show(_ url: URL) {
        self.url = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { url == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { url as NSURL? }
}
