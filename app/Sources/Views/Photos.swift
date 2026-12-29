import AVFoundation
import AppKit
import CoreImage
import ImageIO
import SwiftUI

/// Small pictures of photos, fetched as they come into view and kept in memory.
final class Thumbs {
    private unowned let browser: Browser
    private let cache = NSCache<NSNumber, NSImage>()

    init(_ browser: Browser) {
        self.browser = browser
        cache.countLimit = 3000
    }

    func forget() { cache.removeAllObjects() }
    func ready(_ item: Item) -> NSImage? { cache.object(forKey: item.id as NSNumber) }

    func load(_ item: Item) async -> NSImage? {
        if let image = ready(item) { return image }
        guard let place = browser.place else { return nil }
        let folder = browser.scratch.appending(path: "thumbs", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The name's ending tells macOS how to read a video.
        let file = folder.appending(path: UUID().uuidString + "." + (item.name as NSString).pathExtension)
        defer {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: file.appendingPathExtension("head"))
        }
        guard let outcome = try? await browser.engine.run("thumb", device: place.device, storage: place.storage,
                                                          ["item": item.id, "dest": file.path]) else { return nil }
        let picture = outcome.video == true ? await Self.firstFrame(file) : await Task.detached { Self.shrink(file) }.value
        guard let small = picture else { return nil }
        let image = NSImage(cgImage: small, size: .zero)
        cache.setObject(image, forKey: item.id as NSNumber)
        return image
    }

    private static func firstFrame(_ file: URL) async -> CGImage? {
        let maker = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 400, height: 400)
        return try? await maker.image(at: .zero).image
    }

    private nonisolated static func shrink(_ file: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: 400,
              ] as CFDictionary) else { return nil }
        let own = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard (own?[kCGImagePropertyOrientation] as? UInt32 ?? 1) == 1,
              let turn = missingTurn(for: image, head: file.appendingPathExtension("head")) else { return image }
        let upright = CIImage(cgImage: image).oriented(turn)
        return CIContext().createCGImage(upright, from: upright.extent) ?? image
    }

    /// The rotation the photo asks for, unless the phone has already applied it to the preview.
    private nonisolated static func missingTurn(for preview: CGImage, head: URL) -> CGImagePropertyOrientation? {
        guard let data = try? Data(contentsOf: head) else { return nil }
        let source = CGImageSourceCreateIncremental(nil)
        CGImageSourceUpdateData(source, data as CFData, false)
        guard let photo = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let raw = photo[kCGImagePropertyOrientation] as? UInt32, raw != 1,
              let turn = CGImagePropertyOrientation(rawValue: raw) else { return nil }
        if raw >= 5, let w = photo[kCGImagePropertyPixelWidth] as? Int, let h = photo[kCGImagePropertyPixelHeight] as? Int,
           (w > h) != (preview.width > preview.height) { return nil }
        return turn
    }
}

/// Camera, WhatsApp, Screenshots and so on, biggest first. A phone can have dozens, so the row slides
/// with any mouse, and a button that never scrolls away lists them all.
struct AlbumBar: View {
    let browser: Browser
    @State private var position = ScrollPosition(edge: .leading)
    @State private var offset: CGFloat = 0
    /// How far the row can slide. Zero when everything fits.
    @State private var hidden: CGFloat = 0
    @State private var target: CGFloat = 0
    @State private var lastTurn = Date.distantPast
    @State private var listing = false

    private var albums: [(name: String, count: Int)] { browser.albums[browser.screen] ?? [] }
    private var total: Int { albums.reduce(0) { $0 + $1.count } }

    var body: some View {
        if albums.count > 1 {
            HStack(spacing: 8) {
                row
                if hidden > 1 { more }
            }
            .padding(.trailing, hidden > 1 ? 16 : 0)
        }
    }

    private var row: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                chip("All", total, nil).id("")
                ForEach(albums, id: \.name) { chip($0.name, $0.count, $0.name).id($0.name) }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.never)
        .scrollPosition($position)
        .onScrollGeometryChange(for: [CGFloat].self) { [$0.contentOffset.x, $0.contentSize.width - $0.containerSize.width] } action: { _, now in
            offset = now[0]
            hidden = max(0, now[1])
        }
        .mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [offset > 1 ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing).frame(width: 28)
                Rectangle()
                LinearGradient(colors: [.black, offset < hidden - 1 ? .clear : .black], startPoint: .leading, endPoint: .trailing).frame(width: 28)
            }
        }
        .background { WheelCatcher(turned: slide) }
    }

    /// An ordinary mouse wheel only turns up and down, so that slides the row too.
    private func slide(_ amount: CGFloat, _ smooth: Bool) {
        if Date().timeIntervalSince(lastTurn) > 0.5 { target = offset }
        lastTurn = Date()
        target = min(max(0, target - amount), hidden)
        if smooth { position.scrollTo(x: target) } else { withAnimation(.smooth(duration: 0.25)) { position.scrollTo(x: target) } }
    }

    private var more: some View {
        Button { listing = true } label: {
            HStack(spacing: 5) {
                Text("More").fontWeight(.medium)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(.quaternary.opacity(0.7), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help("See all \(albums.count) albums")
        .popover(isPresented: $listing, arrowEdge: .bottom) {
            AlbumList(albums: [("All", total)] + albums, current: browser.album ?? "All") { name in
                listing = false
                browser.album = name == "All" ? nil : name
                withAnimation(.smooth(duration: 0.35)) { position.scrollTo(id: browser.album ?? "", anchor: .center) }
            }
        }
    }

    private func chip(_ name: String, _ count: Int, _ album: String?) -> some View {
        let on = browser.album == album
        return Button { browser.album = album } label: {
            HStack(spacing: 5) {
                Text(name).fontWeight(.medium)
                Text(count.formatted()).monospacedDigit().foregroundStyle(on ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
            }
            .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary.opacity(0.7)), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Every album in one list, with a search box when there are many.
private struct AlbumList: View {
    let albums: [(name: String, count: Int)], current: String
    let choose: (String) -> Void
    @State private var search = ""
    @State private var hovering: String?
    @FocusState private var typing: Bool

    private var found: [(name: String, count: Int)] {
        search.isEmpty ? albums : albums.filter { $0.name.localizedStandardContains(search) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if albums.count > 10 {
                TextField("Search albums", text: $search)
                    .textFieldStyle(.roundedBorder).controlSize(.large)
                    .focused($typing)
                    .onSubmit { if let first = found.first { choose(first.name) } }
                    .padding(12)
            }
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(found, id: \.name) { album in
                        Button { choose(album.name) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.tint)
                                    .opacity(album.name == current ? 1 : 0)
                                Text(album.name).lineLimit(1)
                                Spacer()
                                Text(album.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(.primary.opacity(hovering == album.name ? 0.08 : 0), in: .rect(cornerRadius: 7))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering = $0 ? album.name : nil }
                        .accessibilityAddTraits(album.name == current ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, albums.count > 10 ? 0 : 8)
                .padding(.bottom, 8)
                if found.isEmpty { Text("No album with that name").foregroundStyle(.secondary).padding() }
            }
            .scrollIndicators(.never)
            .frame(height: min(380, CGFloat(max(found.count, 2)) * 31 + 16))
        }
        .frame(width: 280)
        // Readable over any photo behind it.
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.85))
        .onAppear { typing = true }
    }
}

/// Hears the mouse wheel over the area it fills, and leaves clicks alone.
struct WheelCatcher: NSViewRepresentable {
    let turned: (_ amount: CGFloat, _ smooth: Bool) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.turned = turned }

    final class Catcher: NSView {
        var turned: (CGFloat, Bool) -> Void = { _, _ in }
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated { self?.take(event) == true } ? nil : event
            }
        }

        /// Sideways turns already work, so only up and down are taken.
        func take(_ event: NSEvent) -> Bool {
            guard event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)),
                  abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else { return false }
            let smooth = event.hasPreciseScrollingDeltas
            turned(event.scrollingDeltaY * (smooth ? 1 : 28), smooth)
            return true
        }
    }
}

/// Photos or videos, newest first, grouped by month. Drag any of them to the Mac.
struct PhotoGrid: NSViewRepresentable {
    let browser: Browser

    func makeCoordinator() -> Coordinator { Coordinator(browser) }

    func makeNSView(context: Context) -> NSScrollView { Self.make(browser, context.coordinator) }

    static func make(_ browser: Browser, _ coordinator: Coordinator) -> NSScrollView {
        let grid = Grid()
        grid.browser = browser
        grid.collectionViewLayout = layout
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.allowsEmptySelection = true
        grid.backgroundColors = [.clear]
        grid.register(Cell.self, forItemWithIdentifier: Cell.id)
        grid.register(Heading.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader, withIdentifier: Heading.id)
        grid.setDraggingSourceOperationMask(.copy, forLocal: false)
        grid.dataSource = coordinator
        grid.delegate = coordinator
        grid.menu = NSMenu()
        grid.menu?.delegate = coordinator
        grid.setAccessibilityLabel(browser.title)
        coordinator.grid = grid
        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.show(browser.shown, selecting: browser.selection)
    }

    private static let layout = NSCollectionViewCompositionalLayout { _, environment in
        let width = environment.container.effectiveContentSize.width - 32
        let columns = max(3, Int(width / 150))
        let gap = 4.0, side = (width - gap * Double(columns - 1)) / Double(columns)
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(side), heightDimension: .absolute(side)))
        let row = NSCollectionLayoutGroup.horizontal(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(side)),
            subitem: item, count: columns)
        row.interItemSpacing = .fixed(gap)
        let section = NSCollectionLayoutSection(group: row)
        section.interGroupSpacing = gap
        section.contentInsets = .init(top: 0, leading: 16, bottom: 20, trailing: 16)
        section.boundarySupplementaryItems = [.init(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(44)),
            elementKind: NSCollectionView.elementKindSectionHeader, alignment: .top)]
        return section
    }

    final class Grid: NSCollectionView {
        weak var browser: Browser?
        // Select or drag straight away, even when Finder is the window in front.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func keyDown(with event: NSEvent) {
            guard event.charactersIgnoringModifiers == " " else { return super.keyDown(with: event) }
            if let panel = Preview.shared.openPanel { panel.orderOut(nil) }
            else if let item = browser?.selected.first { browser?.preview(item) }
        }
        /// The corner with the check circle adds or removes one photo, with no key to hold.
        static func checkZone(in frame: NSRect) -> NSRect {
            NSRect(x: frame.maxX - 40, y: frame.minY, width: 40, height: 40)
        }
        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            if let index = indexPathForItem(at: point), let frame = layoutAttributesForItem(at: index)?.frame,
               Self.checkZone(in: frame).contains(point), event.modifierFlags.isDisjoint(with: [.command, .shift, .control]) {
                window?.makeFirstResponder(self)
                if selectionIndexPaths.contains(index) { deselectItems(at: [index]) }
                else { selectItems(at: [index], scrollPosition: []) }
                (delegate as? Coordinator)?.selectionChanged()
                return
            }
            super.mouseDown(with: event)
            if event.clickCount == 2, let item = browser?.selected.first { browser?.preview(item) }
        }
        override func menu(for event: NSEvent) -> NSMenu? {
            let index = indexPathForItem(at: convert(event.locationInWindow, from: nil))
            if let index, !selectionIndexPaths.contains(index) {
                deselectAll(nil)
                selectItems(at: [index], scrollPosition: [])
                (delegate as? Coordinator)?.selectionChanged()
            }
            return index == nil ? nil : super.menu(for: event)
        }
    }

    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate, NSMenuDelegate {
        private let browser: Browser
        private let promises: Promises
        weak var grid: Grid?
        private var items: [Item] = []
        private var months: [(title: String, items: [Item])] = []

        init(_ browser: Browser) {
            self.browser = browser
            promises = Promises(browser)
        }

        func show(_ new: [Item], selecting ids: Set<Int>) {
            guard let grid else { return }
            if new != items {
                items = new
                months = []
                var last: DateComponents?
                for item in new {
                    let date = item.modified.map { Date(timeIntervalSince1970: $0) }
                    let month = date.map { Calendar.current.dateComponents([.year, .month], from: $0) } ?? DateComponents()
                    if month != last {
                        months.append((date?.formatted(.dateTime.month(.wide).year()) ?? "No Date", []))
                        last = month
                    }
                    months[months.count - 1].items.append(item)
                }
                grid.reloadData()
                // Keep the selection when the list is refreshed underneath it.
                if !ids.isEmpty {
                    grid.selectionIndexPaths = Set(months.enumerated().flatMap { section, month in
                        month.items.enumerated().filter { ids.contains($0.element.id) }.map { IndexPath(item: $0.offset, section: section) }
                    })
                }
            }
            if ids.isEmpty, !grid.selectionIndexPaths.isEmpty { grid.deselectAll(nil) }
            showSelection()
        }

        func numberOfSections(in grid: NSCollectionView) -> Int { months.count }
        func collectionView(_ grid: NSCollectionView, numberOfItemsInSection section: Int) -> Int { months[section].items.count }

        func collectionView(_ grid: NSCollectionView, itemForRepresentedObjectAt index: IndexPath) -> NSCollectionViewItem {
            let cell = grid.makeItem(withIdentifier: Cell.id, for: index)
            (cell as? Cell)?.show(months[index.section].items[index.item], browser)
            (cell as? Cell)?.selecting = !grid.selectionIndexPaths.isEmpty
            return cell
        }

        func collectionView(_ grid: NSCollectionView, viewForSupplementaryElementOfKind kind: String, at index: IndexPath) -> NSView {
            let view = grid.makeSupplementaryView(ofKind: kind, withIdentifier: Heading.id, for: index)
            if let heading = view as? Heading {
                heading.text.stringValue = months[index.section].title
                heading.section = index.section
                heading.toggle = { [weak self] in self?.toggleMonth($0) }
                heading.allSelected = isWhole(index.section)
            }
            return view
        }

        private func month(_ section: Int) -> Set<IndexPath> {
            Set(months[section].items.indices.map { IndexPath(item: $0, section: section) })
        }
        private func isWhole(_ section: Int) -> Bool {
            months.indices.contains(section) && month(section).isSubset(of: grid?.selectionIndexPaths ?? [])
        }
        func toggleMonth(_ section: Int) {
            guard let grid, months.indices.contains(section) else { return }
            if isWhole(section) { grid.deselectItems(at: month(section)) }
            else { grid.selectItems(at: month(section), scrollPosition: []) }
            selectionChanged()
        }

        /// Once something is selected every photo shows its circle, so adding more is obvious.
        private func showSelection() {
            guard let grid else { return }
            let selecting = !grid.selectionIndexPaths.isEmpty
            for case let cell as Cell in grid.visibleItems() { cell.selecting = selecting }
            for case let heading as Heading in grid.visibleSupplementaryViews(ofKind: NSCollectionView.elementKindSectionHeader) {
                heading.allSelected = isWhole(heading.section)
            }
        }

        func collectionView(_ grid: NSCollectionView, didSelectItemsAt indexes: Set<IndexPath>) { selectionChanged() }
        func collectionView(_ grid: NSCollectionView, didDeselectItemsAt indexes: Set<IndexPath>) { selectionChanged() }
        func selectionChanged() {
            browser.selection = Set(grid?.selectionIndexPaths.map { months[$0.section].items[$0.item].id } ?? [])
            showSelection()
        }

        func collectionView(_ grid: NSCollectionView, pasteboardWriterForItemAt index: IndexPath) -> (any NSPasteboardWriting)? {
            promises.writer(for: months[index.section].items[index.item])
        }

        func menuNeedsUpdate(_ menu: NSMenu) { browser.fill(menu) }
    }

    final class Heading: NSView, NSCollectionViewElement {
        static let id = NSUserInterfaceItemIdentifier("heading")
        let text = NSTextField(labelWithString: "")
        var section = 0
        var toggle: (Int) -> Void = { _ in }
        private let button = NSButton(title: "Select", target: nil, action: nil)
        var allSelected = false { didSet { button.title = allSelected ? "Deselect" : "Select" } }
        @objc private func pressed() { toggle(section) }

        override init(frame: NSRect) {
            super.init(frame: frame)
            button.target = self
            button.action = #selector(pressed)
            button.isBordered = false
            button.contentTintColor = .controlAccentColor
            button.toolTip = "Select everything from this month"
            button.translatesAutoresizingMaskIntoConstraints = false
            addSubview(button)
            text.font = .systemFont(ofSize: 17, weight: .bold)
            text.translatesAutoresizingMaskIntoConstraints = false
            addSubview(text)
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: leadingAnchor),
                text.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
                button.trailingAnchor.constraint(equalTo: trailingAnchor),
                button.firstBaselineAnchor.constraint(equalTo: text.firstBaselineAnchor),
            ])
        }
        required init?(coder: NSCoder) { fatalError("not used") }
    }

    final class Cell: NSCollectionViewItem {
        static let id = NSUserInterfaceItemIdentifier("photo")
        private let picture = CALayer(), ring = CALayer()
        private let symbol = NSImageView(), check = NSImageView()
        private var hovering = false { didSet { mark() } }
        /// Something in the grid is selected.
        var selecting = false { didSet { if selecting != oldValue { mark() } } }
        private var loading: Task<Void, Never>?

        override func loadView() {
            view = NSView()
            view.wantsLayer = true
            view.layer?.cornerRadius = 8
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
            picture.contentsGravity = .resizeAspectFill
            view.layer?.addSublayer(picture)
            ring.borderWidth = 0
            ring.cornerRadius = 8
            ring.cornerCurve = .continuous
            symbol.translatesAutoresizingMaskIntoConstraints = false
            symbol.symbolConfiguration = .init(pointSize: 20, weight: .medium)
            view.addSubview(symbol)
            view.layer?.addSublayer(ring)
            check.translatesAutoresizingMaskIntoConstraints = false
            check.wantsLayer = true
            check.shadow = NSShadow()
            check.layer?.shadowOpacity = 0.45
            check.layer?.shadowRadius = 2.5
            check.layer?.shadowOffset = .zero
            view.addSubview(check)
            view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
            NSLayoutConstraint.activate([
                check.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
                check.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
                symbol.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                symbol.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            ])
            view.setAccessibilityElement(true)
            view.setAccessibilityRole(.image)
        }
        override func viewDidLayout() {
            super.viewDidLayout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.frame = view.bounds
            ring.frame = view.bounds
            CATransaction.commit()
        }
        override func mouseEntered(with event: NSEvent) { hovering = true }
        override func mouseExited(with event: NSEvent) { hovering = false }
        override var isSelected: Bool { didSet { mark() } }
        override var highlightState: NSCollectionViewItem.HighlightState { didSet { mark() } }

        private func mark() {
            let on = highlightState == .forSelection || (isSelected && highlightState != .forDeselection)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ring.borderColor = NSColor.controlAccentColor.cgColor
            ring.borderWidth = on ? 4 : 0
            CATransaction.commit()
            view.setAccessibilitySelected(on)
            check.isHidden = !(on || hovering || selecting)
            check.image = NSImage(systemSymbolName: on ? "checkmark.circle.fill" : "circle", accessibilityDescription: nil)
            check.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 20, weight: .medium)
                .applying(.init(paletteColors: on ? [.white, .controlAccentColor] : [.white]))
        }

        func show(_ item: Item, _ browser: Browser) {
            loading?.cancel()
            let video = browser.screen == .videos
            view.setAccessibilityLabel(item.name)
            view.toolTip = item.name
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                view.layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
            }
            func place(_ image: NSImage?) {
                picture.contents = image
                symbol.image = video || image == nil
                    ? NSImage(systemSymbolName: video ? "play.fill" : "photo", accessibilityDescription: nil) : nil
                symbol.contentTintColor = image == nil ? .tertiaryLabelColor : .white
            }
            let ready = browser.thumbs.ready(item)
            place(ready)
            mark()
            guard ready == nil else { return }
            loading = Task {
                // Skip anything that is only flying past.
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled, let image = await browser.thumbs.load(item), !Task.isCancelled else { return }
                place(image)
            }
        }
        override func prepareForReuse() {
            super.prepareForReuse()
            loading?.cancel()
            picture.contents = nil
            hovering = false
        }
    }
}
