import SwiftUI

/// The Mac folders this phone keeps, and where they go.
struct SyncSheet: View {
    let browser: Browser

    var body: some View {
        let folders = browser.syncedFolders
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Synced Folders").font(.title2.weight(.bold))
                Text("Folders on this Mac that \(browser.device?.name ?? "the phone") keeps a copy of. Syncing sends what’s new, and never deletes or replaces anything on the phone.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Group {
                if folders.isEmpty {
                    ContentUnavailableView("No Folders Yet", systemImage: "arrow.trianglehead.2.clockwise",
                                           description: Text("Add one below, such as your music. To put it further in, right-click a folder in All Files."))
                } else {
                    List(folders) { row($0) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(.rect(cornerRadius: 10))
            HStack {
                Menu("Add Folder") {
                    ForEach(browser.root.filter { $0.folder && !$0.name.hasPrefix(".") && $0.name != "Android" }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { folder in
                        Button("Into “\(folder.name)”…") { browser.chooseSync(into: folder.name) }
                    }
                    Divider()
                    Button("Into the Top Folder…") { browser.chooseSync(into: "") }
                }
                .fixedSize().disabled(!browser.canWrite)
                Spacer()
                Button("Done") { browser.sync.isOpen = false }.keyboardShortcut(.cancelAction)
                Button("Sync All") { browser.sendAllSynced() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(browser.place == nil || folders.allSatisfy(browser.isSyncing))
            }
        }
        .padding(22)
        .frame(width: 560, height: 420)
    }

    private func row(_ folder: SyncedFolder) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill").font(.title2).foregroundStyle(.tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(folder.name).fontWeight(.medium)
                Text("\((folder.mac as NSString).abbreviatingWithTildeInPath) to \(folder.place.replacing("/", with: " › "))").font(.callout).foregroundStyle(.secondary)
            }
            .lineLimit(1).truncationMode(.middle).help(folder.mac)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if browser.isSyncing(folder) { ProgressView().controlSize(.small).accessibilityLabel("Syncing") } else {
                Button("Sync") { browser.send(folder) }.disabled(browser.place == nil).accessibilityLabel("Sync \(folder.name)")
            }
            Button("Stop syncing “\(folder.name)”", systemImage: "minus.circle") { if let phone = browser.device?.name { browser.sync.remove(folder, for: phone) } }
                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Stop syncing. What’s on the phone stays there")
        }
        .padding(.vertical, 4)
    }
}
