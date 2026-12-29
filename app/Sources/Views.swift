import SwiftUI

struct Window: View {
    @Bindable var browser: Browser

    var body: some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if browser.place != nil, browser.device?.photosOnly == true { PhotosOnlyNote() }
            }
            .frame(minWidth: 780, minHeight: 560)
            .safeAreaInset(edge: .bottom, spacing: 0) { SelectionBar(browser: browser) }
            // Laid over the window, so nothing moves when it comes and goes.
            .overlay(alignment: .topTrailing) { TransferToast(browser: browser) }
            .navigationTitle(browser.title)
            .navigationSubtitle(subtitle)
            .toolbar { toolbar }
            .sheet(item: .init { browser.wireless.request } set: { if $0 == nil { browser.wireless.reply(false) } }) { request in
                ReceiveSheet(offer: request.offer) { browser.wireless.reply($0) }
            }
            .sheet(item: .init { browser.wireless.outbox } set: { if $0 == nil { browser.wireless.closeOutbox() } }) { outbox in
                SendSheet(outbox: outbox, wireless: browser.wireless)
            }
            .alert("That Didn’t Work", isPresented: .init { browser.alert != nil } set: { _ in browser.alert = nil }) {
            } message: { Text(browser.alert ?? "") }
            .confirmationDialog(deleteTitle, isPresented: .init { !browser.confirmingDelete.isEmpty } set: {
                if !$0 { browser.confirmingDelete = [] }
            }) {
                let items = browser.confirmingDelete
                Button("Delete", role: .destructive) { browser.delete(items) }
            } message: { Text("This deletes from the phone right away. You can’t undo it.") }
    }

    private var deleteTitle: String {
        let items = browser.confirmingDelete
        return items.count == 1 ? "Delete “\(items[0].name)”?" : "Delete \(items.count) items?"
    }

    private var subtitle: String {
        guard browser.place != nil, browser.screen != .home else { return "" }
        let count = browser.shown.count
        var parts = [count == 1 ? "1 item" : "\(count.formatted()) items"]
        if !browser.selection.isEmpty { parts = ["\(browser.selection.count.formatted()) of \(parts[0]) selected"] }
        if browser.showsResults { if browser.index.stage == .reading { parts.append("still reading the phone") } }
        else if browser.screen == .files, browser.unreadable > 0 { parts.append("\(browser.unreadable) couldn’t be read") }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private var content: some View {
        if browser.place == nil || browser.screen == .home {
            Home(browser: browser).transition(.opacity)
        } else if browser.screen == .files {
            FileTable(browser: browser)
                .ignoresSafeArea(.container, edges: .bottom)
                .searchable(text: $browser.search, isPresented: $browser.isSearching, placement: .toolbar, prompt: "Search the Phone")
                .safeAreaInset(edge: .top, spacing: 0) {
                    if browser.showsResults, let folder = browser.path.last { scopes(folder.name) }
                }
                .overlay { overlay }
        } else {
            PhotoGrid(browser: browser)
                .id(browser.screen)
                .ignoresSafeArea(.container, edges: .bottom)
                .safeAreaInset(edge: .top, spacing: 0) { AlbumBar(browser: browser) }
                .overlay { if browser.shown.isEmpty { noMedia } }
        }
    }

    /// The system's own bar for this leaves a gap when there's nothing to choose.
    private func scopes(_ folder: String) -> some View {
        Picker("Search in", selection: $browser.scope) {
            Text("Whole Phone").tag(Browser.Scope.phone)
            Text("“\(folder)”").tag(Browser.Scope.folder)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    @ViewBuilder private var noMedia: some View {
        if browser.gathering {
            ProgressView().controlSize(.small)
        } else {
            ContentUnavailableView("No \(browser.title)", systemImage: browser.screen == .videos ? "play.rectangle" : "photo.on.rectangle",
                                   description: Text("There are none in the phone’s camera, picture or download folders."))
        }
    }

    @ViewBuilder private var overlay: some View {
        if let problem = browser.problem, !browser.showsResults {
            ContentUnavailableView {
                Label("Can’t Show This Folder", systemImage: "exclamationmark.triangle")
            } description: { Text(problem) } actions: {
                Button("Try Again") { browser.load() }
            }
            .background(.background)
        } else if browser.visible.isEmpty {
            if browser.loading && !browser.showsResults || browser.showsResults && browser.index.stage == .reading {
                ProgressView().controlSize(.small)
            } else if !browser.search.isEmpty {
                ContentUnavailableView.search(text: browser.search).allowsHitTesting(false)
            } else {
                ContentUnavailableView("Empty Folder", systemImage: "folder", description: Text("Drop files here to copy them to the phone."))
                    .allowsHitTesting(false)
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if browser.canGoBack {
            ToolbarItem(placement: .navigation) {
                Button("Back", systemImage: "chevron.backward") { browser.back() }
                    .help("Back")
            }
        }
        if choices.count > 1 {
            ToolbarItem {
                Menu {
                    ForEach(choices, id: \.id) { choice in
                        Toggle(choice.name, isOn: .init { choice.current } set: { _ in
                            browser.choose(choice.device, choice.storage)
                        })
                    }
                } label: { Label("Phone", systemImage: "smartphone") }
                    .help("Choose a phone or storage")
            }
        }
        if !browser.canGoBack {
            // Always present, so the window keeps its size from screen to screen.
            ToolbarSpacer(.flexible)
            ToolbarItem {
                Button("Search", systemImage: "magnifyingglass") { browser.startSearch() }
                    .help("Search the phone")
                    .disabled(browser.place == nil)
                    .opacity(browser.place == nil ? 0 : 1)
            }
            .sharedBackgroundVisibility(browser.place == nil ? .hidden : .automatic)
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") { browser.refresh(); browser.gather() }
                    .help("Look for new photos and files")
                    .disabled(browser.place == nil || browser.gathering)
                    .opacity(browser.place == nil ? 0 : 1)
            }
            .sharedBackgroundVisibility(browser.place == nil ? .hidden : .automatic)
        }
        if browser.canGoBack, browser.screen == .files {
            ToolbarItem {
                Menu {
                    Button("Add Files…", systemImage: "doc.badge.plus") { browser.addFiles() }
                    Button("New Folder", systemImage: "folder.badge.plus") { browser.newFolder() }
                } label: { Label("Add", systemImage: "plus") }
                    .menuIndicator(.hidden)
                    .disabled(!browser.canWrite)
                    .help("Add files or a folder to the phone")
            }
        }
    }

    private struct Choice { let id: String, name: String, device: Device, storage: Device.Storage, current: Bool }
    private var choices: [Choice] {
        browser.devices.filter { $0.state == .ready }.flatMap { device in
            device.storages.map { storage in
                Choice(id: "\(device.id)/\(storage.id)",
                       name: device.storages.count > 1 ? "\(device.name) — \(storage.name)" : device.name,
                       device: device, storage: storage,
                       current: device.id == browser.device?.id && storage.id == browser.storageID)
            }
        }
    }
}

/// An icon, a short title and a line or two about it.
struct Tip: View {
    let symbol: String, title: String, text: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 19)).frame(width: 30, height: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(text).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

struct ConnectionHelp: View {
    let wireless: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Tip(symbol: "hand.tap", title: "Choose File Transfer", text: "Unlock the phone, swipe down, tap the USB notification, then pick File Transfer.")
            Tip(symbol: "cable.connector", title: "Try another cable", text: "Many cables only charge and can’t carry files.")
            Tip(symbol: "laptopcomputer", title: "Skip the hub", text: "Plug straight into the Mac. Some hubs and docks don’t pass phones through.")
            if wireless {
                Divider()
                Tip(symbol: "wifi", title: "Using Wi-Fi?", text: "Put both on the same network, turn on Bluetooth on the phone, and switch off any VPN.")
            }
        }
        .padding(22)
        .frame(width: 370)
    }
}

struct PhotosOnlyNote: View {
    var body: some View {
        Label("The phone is sharing photos only. To see everything, choose File Transfer in its USB settings.",
              systemImage: "photo")
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
    }
}

extension View {
    /// Glass, backed solidly enough to read over any photo passing underneath.
    func floating(in shape: some Shape) -> some View {
        background(Color(nsColor: .windowBackgroundColor).opacity(0.78), in: shape).glassEffect(.regular, in: shape)
    }
}

/// The main button of a bar or screen. It keeps its colour when another window is in front, because
/// people drag and click between Scoot and Finder.
struct MainAction: ButtonStyle {
    var wide = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.semibold)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: wide ? 40 : 32)
            .background(.tint, in: .capsule)
            .overlay { Capsule().fill(.black.opacity(configuration.isPressed ? 0.18 : 0)) }
            .opacity(enabled ? 1 : 0.5)
            .contentShape(.capsule)
    }
}

/// What you can do with the selected items, right where you're looking. It appears with the selection.
struct SelectionBar: View {
    let browser: Browser
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var showing: Bool { browser.canGoBack && !browser.selection.isEmpty }

    var body: some View {
        ZStack {
            if showing {
                bar.transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.smooth(duration: 0.28), value: showing)
    }

    private var bar: some View {
        let items = browser.selected
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(items.count.formatted()) selected").fontWeight(.semibold).contentTransition(.numericText())
                if let size = browser.selectedSize {
                    Text(size.formatted(.byteCount(style: .file))).font(.callout).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            .frame(minWidth: 84, alignment: .leading)
            .padding(.trailing, 8)
            Button { browser.saveToDownloads() } label: { Label("Save to Downloads", systemImage: "arrow.down.circle") }
                .buttonStyle(MainAction())
            action("Save To…", "folder", "Choose where to save") { browser.saveToFolder() }
            if items.count == 1, let item = items.first {
                action(item.folder ? "Open" : "Quick Look", item.folder ? "arrow.right.circle" : "eye", item.folder ? "Open this folder" : "Look at it without saving (Space)") { browser.open(item) }
            }
            if browser.canWrite {
                action("Delete", "trash", "Delete from the phone") { browser.confirmingDelete = items }
            }
            Button("Clear selection", systemImage: "xmark") { browser.selection = [] }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .frame(width: 28, height: 28).contentShape(.rect)
                .keyboardShortcut(.cancelAction)
                .help("Clear the selection (Esc)")
        }
        .controlSize(.large)
        .lineLimit(1)
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .floating(in: .capsule)
        .fixedSize()
        .padding(.bottom, 14)
    }

    private func action(_ title: String, _ symbol: String, _ help: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Label(title, systemImage: symbol).padding(.horizontal, 2) }
            .buttonStyle(.borderless)
            .padding(.horizontal, 6)
            .help(help)
    }
}

/// Whatever is being copied, in the top right corner. It isn't there when nothing is.
///
/// A long copy mustn't cover the page, so it soon shrinks to a small pill, and opens again under the pointer.
struct TransferToast: View {
    let browser: Browser
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingProblems = false
    @State private var hovering = false
    /// The copy that has been on show long enough.
    @State private var seen: UUID?

    private var current: Transfer? {
        browser.current ?? browser.transfers.last
    }
    /// Clear of the album tabs and column titles, which stay useful while copying.
    private var top: CGFloat {
        switch browser.place == nil ? .home : browser.screen {
        case .home: -8
        case .files: 36
        case .photos, .videos: (browser.albums[browser.screen]?.count ?? 0) > 1 ? 48 : 8
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let transfer = current {
                let small = transfer.state == .active && transfer.started && seen == transfer.id && !hovering
                toast(transfer, small)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                    .id(transfer.id)
                    .task(id: transfer.id) {
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled { seen = transfer.id }
                    }
            }
        }
        .padding(.top, top)
        .padding(.trailing, 16)
        .animation(.smooth(duration: 0.35), value: current?.id)
        .animation(.smooth(duration: 0.3), value: hovering)
        .animation(.smooth(duration: 0.3), value: seen)
        .animation(.smooth(duration: 0.3), value: browser.screen)
    }

    private func toast(_ t: Transfer, _ small: Bool) -> some View {
        HStack(spacing: 12) {
            Gauge(transfer: t)
            if !small {
                VStack(alignment: .leading, spacing: 3) {
                    Text(headline(t)).fontWeight(.medium).lineLimit(2).truncationMode(.middle)
                    if let detail = detail(t) {
                        Text(detail).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(3)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if t.state == .active, let fraction = t.fraction {
                Text(fraction, format: .percent.precision(.fractionLength(0)))
                    .font((small ? Font.body : .title3).weight(.semibold)).monospacedDigit()
                    .contentTransition(.numericText(value: fraction))
                    .animation(.smooth(duration: 0.2), value: Int(fraction * 100))
                    .fixedSize()
                    .accessibilityHidden(true)
            }
            if !small { HStack(spacing: 2) { buttons(t) } }
        }
        .padding(.leading, 12)
        .padding(.trailing, small ? 14 : 10)
        .padding(.vertical, small ? 8 : 10)
        .frame(width: small ? nil : 362)
        .floating(in: .rect(cornerRadius: small ? 20 : 22))
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .onTapGesture { hovering = true }
        .animation(.smooth(duration: 0.3), value: t.state)
    }

    /// A little phone that fills as the copy goes on.
    private struct Gauge: View {
        let transfer: Transfer
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            ZStack(alignment: .bottom) {
                shape.fill(.quaternary)
                if transfer.state == .active { Liquid(progress: transfer.fraction ?? 0) }
                else { Rectangle().fill(failed ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint)) }
                Image(systemName: symbol).font(.system(size: 11, weight: .bold))
                    .foregroundStyle(transfer.state == .active && (transfer.fraction ?? 0) < 0.6 ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 22, height: 40)
            .clipShape(shape)
            .accessibilityElement()
            .accessibilityLabel("Progress")
            .accessibilityValue(Text(transfer.fraction ?? 0, format: .percent.precision(.fractionLength(0))))
        }
        private var failed: Bool { if case .failed = transfer.state { true } else { false } }
        private var symbol: String {
            switch transfer.state {
            case .active: transfer.paused ? "pause.fill" : transfer.toMac ? "arrow.up.right" : "arrow.down"
            case .finished: "checkmark"
            case .failed: "exclamationmark"
            }
        }
    }

    @ViewBuilder private func buttons(_ t: Transfer) -> some View {
        if t.state == .finished, t.toMac, let paths = t.outcome.paths, !paths.isEmpty {
            icon("Show in Finder", "magnifyingglass") {
                NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(filePath: $0) })
            }
        }
        if !(t.outcome.failed ?? []).isEmpty {
            icon("Show what wasn’t copied", "exclamationmark.circle") { showingProblems = true }
                .popover(isPresented: $showingProblems) { problems(t.outcome.failed ?? []) }
        }
        if t.canPause {
            icon(t.wantsPause ? "Resume" : "Pause", t.wantsPause ? "play.fill" : "pause.fill") { t.pause(!t.wantsPause) }
        }
        icon(t.state == .active ? "Cancel" : "Dismiss", "xmark") {
            if t.state == .active { t.cancel() } else { browser.dismiss(t) }
        }
    }

    private func icon(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .frame(width: 28, height: 28)
            .contentShape(.rect)
            .help(title)
    }

    private func headline(_ t: Transfer) -> String {
        if let headline = t.headline { return headline }
        let place = t.toMac ? "to the Mac" : "to the phone"
        if t.isBackup {
            return switch t.state {
            case .active: t.started ? "Backing up \(t.label)" : "Preparing the backup"
            case .finished: "Backed up \(t.label)"
            case .failed: "The backup stopped"
            }
        }
        return switch t.state {
        case .active: t.started ? "Copying \(t.label) \(place)" : "Preparing \(t.label)"
        case .finished: t.outcome.copied == 0 && (t.outcome.there ?? 0) > 0 ? "\(t.label) \(t.label.hasPrefix("“") ? "is" : "are") already there" : "Copied \(t.label) \(place)"
        case .failed: "Couldn’t copy \(t.label)"
        }
    }

    private func detail(_ t: Transfer) -> String? {
        switch t.state {
        case .failed(let why): return t.isBackup ? why + " What’s already saved is kept." : why
        case .finished:
            let missed = (t.outcome.failed ?? []).count + (t.outcome.skipped ?? 0)
            if missed > 0 { return missed == 1 ? "1 item wasn’t copied" : "\(missed) items weren’t copied" }
            guard let there = t.outcome.there, there > 0, t.outcome.copied != 0 else { return nil }
            return there == 1 ? "1 file was already there" : "\(there.formatted()) files were already there"
        case .active:
            guard t.started else { return t.paused ? "Paused" : nil }
            let style = ByteCountFormatStyle(style: .file, spellsOutZero: false)
            var text = "\(t.bytes.formatted(style)) of \(t.total.formatted(style))"
            if t.wantsPause { return (t.paused ? "Paused at " : "Pausing at ") + text }
            if let left = t.secondsLeft {
                text += left < 5 ? ", a few seconds left" : ", " + Duration.seconds(left).formatted(
                    .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 1)) + " left"
            }
            let more = browser.active.count - 1
            return more > 0 ? text + " (\(more) more waiting)" : text
        }
    }

    private func problems(_ failures: [Outcome.Failure]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(failures, id: \.self) { failure in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(failure.name)
                        Text(failure.why).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .frame(width: 320)
        .frame(maxHeight: 260)
    }
}

struct SettingsView: View {
    @Bindable var browser: Browser
    @State private var opensOnArrival = Arrival.isOn
    @State private var name = ""
    private var wireless: Wireless { browser.wireless }

    var body: some View {
        Form {
            Section {
                Toggle("Receive over Wi-Fi with Quick Share", isOn: .init { wireless.isOn } set: { wireless.turn($0) })
                TextField("Name phones see", text: $name)
                    .onSubmit { wireless.rename(name); name = wireless.name }
                    .disabled(!wireless.isOn)
            } footer: {
                Text(wireless.problem ?? "Phones on the same Wi-Fi can find this Mac while Scoot is open. Scoot always asks before saving anything.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Open Scoot when a phone is plugged in", isOn: $opensOnArrival)
                    .onChange(of: opensOnArrival) { _, on in
                        guard on != Arrival.isOn else { return }
                        if on {
                            do { try Arrival.turnOn() } catch { browser.alert = error.localizedDescription; opensOnArrival = false }
                        } else { Arrival.turnOff() }
                    }
                    .disabled(!Arrival.canOffer && !opensOnArrival)
            } footer: {
                Text(Arrival.canOffer ? "The phone needs to be set to File Transfer." : "Move Scoot into Applications to use this.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Backup folder") {
                    Text(browser.backup.folder?.lastPathComponent ?? "Not chosen yet")
                    Button("Change…") { _ = browser.chooseBackupFolder() }.disabled(browser.backingUp)
                }
                Toggle("Show hidden files", isOn: $browser.showHidden)
            }
            Section {
                Toggle("Check for updates every day", isOn: .init { browser.updater.automatic } set: { browser.updater.automatic = $0 })
            } footer: {
                Text("Scoot asks GitHub for the latest version number and sends nothing about you or your phone.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize()
        .onAppear { name = wireless.name }
        .onDisappear { wireless.rename(name) }
    }
}
