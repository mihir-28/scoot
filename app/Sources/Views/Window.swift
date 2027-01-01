import SwiftUI

struct Window: View {
    @Bindable var browser: Browser

    var body: some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if browser.place != nil, browser.device?.photosOnly == true { PhotosOnlyNote() }
            }
            // Before the selection bar, so it sits above that rather than under it.
            .overlay(alignment: .bottomTrailing) { UpdateOffer(updater: browser.updater, busy: !browser.active.isEmpty) }
            .safeAreaInset(edge: .bottom, spacing: 0) { SelectionBar(browser: browser) }
            // Around the selection bar as well, or the window would grow whenever something is selected.
            .frame(minWidth: 780, minHeight: 560)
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
            .sheet(isPresented: .init { !browser.batch.isEmpty } set: { if !$0, browser.batchTask == nil { browser.batch = [] } }) {
                RenameSheet(browser: browser, items: browser.batch)
            }
            .sheet(isPresented: .init { browser.sync.isOpen && browser.place != nil } set: { browser.sync.isOpen = $0 }) { SyncSheet(browser: browser) }
            // Someone sending files is waiting for an answer, so that comes first.
            .sheet(isPresented: .init { browser.updater.showingNotes && browser.wireless.request == nil } set: { browser.updater.showingNotes = $0 }) {
                Changelog(updater: browser.updater, busy: !browser.active.isEmpty) { browser.updater.showingNotes = false }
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
        guard browser.place != nil, browser.screen != .home, !browser.isCovered else { return "" }
        let count = browser.shown.count
        var parts = [count == 1 ? "1 item" : "\(count.formatted()) items"]
        if !browser.selection.isEmpty { parts = ["\(browser.selection.count.formatted()) of \(parts[0]) selected"] }
        if browser.showsResults { if browser.index.stage == .reading { parts.append("still reading the phone") } }
        else if browser.screen == .files, browser.unreadable > 0 { parts.append("\(browser.unreadable) couldn’t be read") }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private var content: some View {
        if browser.report.isOpen {
            ReportPage(report: browser.report).transition(.opacity)
        } else if browser.guide.isOpen {
            Help(guide: browser.guide).transition(.opacity)
        } else if browser.place == nil || browser.screen == .home {
            Home(browser: browser).transition(.opacity)
        } else if browser.screen == .files, browser.asMap, !browser.showsResults {
            StorageMap(browser: browser)
                .ignoresSafeArea(.container, edges: .bottom)
                .overlay { overlay }
        } else if browser.screen == .files {
            FileTable(browser: browser)
                .ignoresSafeArea(.container, edges: .bottom)
                .searchable(text: $browser.search, isPresented: $browser.isSearching, placement: .toolbar, prompt: "Search the Phone")
                .safeAreaInset(edge: .top, spacing: 0) {
                    if browser.isSearching || browser.showsResults { searchBar }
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

    /// Where to look, and for what. The system's own bar for this leaves a gap when there's nothing to choose.
    private var searchBar: some View {
        HStack(spacing: 10) {
            if let folder = browser.path.last {
                Picker("Search in", selection: $browser.scope) {
                    Text("Whole Phone").tag(Browser.Scope.phone)
                    Text("“\(folder.name)”").tag(Browser.Scope.folder)
                }
                .pickerStyle(.segmented)
            }
            choice("Kind", $browser.filter.kind, Filter.Kind.allCases, \.rawValue)
            choice("Size", $browser.filter.size, Filter.Size.allCases, \.title)
            choice("Date", $browser.filter.age, Filter.Age.allCases, \.rawValue)
            if browser.filter.isActive { Button("Clear") { browser.filter = Filter() }.help("Show files of any kind, size and date") }
        }
        .labelsHidden()
        .fixedSize()
        .disabled(!browser.index.usable)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    private func choice<Value: Hashable>(_ name: String, _ selection: Binding<Value?>, _ all: [Value], _ title: KeyPath<Value, String>) -> some View {
        Picker(name, selection: selection) {
            Text("Any \(name)").tag(Value?.none)
            Divider()
            ForEach(all, id: \.self) { Text($0[keyPath: title]).tag(Value?.some($0)) }
        }
        .pickerStyle(.menu)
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
            } else if browser.showsResults {
                ContentUnavailableView.search.allowsHitTesting(false)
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
        if choices.count > 1, !browser.isCovered {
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
        if browser.canGoBack, browser.screen == .files, !browser.isCovered {
            ToolbarItem {
                Button(browser.asMap ? "Show as List" : "Show as Storage Map", systemImage: browser.asMap ? "list.bullet" : "square.split.2x2") { browser.asMap.toggle() }
                    .help(browser.asMap ? "Show as a list" : "Show what takes up the most space")
                    .disabled(browser.showsResults)
            }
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
