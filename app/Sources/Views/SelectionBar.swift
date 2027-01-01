import SwiftUI

/// What you can do with the selected items, right where you're looking. It appears with the selection.
struct SelectionBar: View {
    let browser: Browser
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var showing: Bool { browser.canGoBack && browser.hasSelection }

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
            if browser.renameable.count > 1 {
                action("Rename", "pencil", "Give these files new names") { browser.startRenaming() }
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
