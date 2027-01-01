import SwiftUI

/// New names for many files, with every one of them shown before anything changes.
struct RenameSheet: View {
    let browser: Browser, items: [Item]
    @State private var renaming = Renaming()
    @State private var taken: [String: Set<String>] = [:]

    private struct Line: Identifiable { let id: Int, old: String, new: String, wrong: String? }

    private var busy: Bool { browser.batchTask != nil }

    var body: some View {
        let old = items.map(\.name), new = renaming.isReady ? renaming.names(for: old) : old
        let wrong = Renaming.problems(old, new, folders: items.map { browser.folder(of: $0).lowercased() }, taken: taken)
        let changed = zip(old, new).count { $0 != $1 }
        VStack(alignment: .leading, spacing: 16) {
            Text("Rename \(items.count.formatted()) Files").font(.title2.weight(.bold))
            Picker("How", selection: $renaming.way) { ForEach(Renaming.Way.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().disabled(busy)
            fields.textFieldStyle(.roundedBorder).disabled(busy)
            List(items.indices.map { Line(id: $0, old: old[$0], new: new[$0], wrong: wrong[$0]) }) { line in
                HStack(spacing: 10) {
                    Text(line.old).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "arrow.right").foregroundStyle(.tertiary).accessibilityLabel("becomes")
                    Text(line.new).frame(maxWidth: .infinity, alignment: .leading)
                    if let why = line.wrong { Label(why, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).fixedSize() }
                }
                .lineLimit(1).truncationMode(.middle)
                .accessibilityElement(children: .combine)
            }
            .clipShape(.rect(cornerRadius: 10))
            HStack {
                Text(note(wrong.count)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button(busy ? "Stop" : "Cancel") { if let task = browser.batchTask { task.cancel() } else { browser.batch = [] } }
                    .keyboardShortcut(.cancelAction)
                Button("Rename") { browser.rename(items, to: new) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy || changed == 0 || !wrong.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 620, height: 500)
        .interactiveDismissDisabled(busy)
        .onAppear { taken = browser.index.names(in: Set(items.map { browser.folder(of: $0).lowercased() })) }
    }

    @ViewBuilder private var fields: some View {
        HStack(spacing: 12) {
            switch renaming.way {
            case .number:
                TextField("Name, such as Goa 2024", text: $renaming.name)
                TextField("First number", value: $renaming.start, format: .number.grouping(.never)).frame(width: 90)
                    .onChange(of: renaming.start) { _, new in renaming.start = min(max(0, new), 999_999) }
            case .replace:
                TextField("Find", text: $renaming.find)
                TextField("Replace with", text: $renaming.with)
            case .add:
                TextField("Before the name", text: $renaming.before)
                TextField("After the name", text: $renaming.after)
            }
        }
    }

    private func note(_ wrong: Int) -> String {
        if busy { return "Renamed \(browser.batchDone.formatted()) so far" }
        if wrong > 0 { return wrong == 1 ? "1 name can’t be used" : "\(wrong.formatted()) names can’t be used" }
        return browser.screen == .files ? "In the order of the list" : "From the oldest to the newest"
    }
}
