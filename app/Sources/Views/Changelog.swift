import SwiftUI

/// What changed in one version, from its release notes.
nonisolated struct Notes: Identifiable, Equatable, Sendable {
    enum Block: Equatable, Sendable { case heading(String), item(mark: String, String), text(String), code(String) }
    let version: String, date: Date?, blocks: [Block]
    var id: String { version }

    /// Every published version, newest first.
    static func read(_ data: Data) -> [Notes]? {
        struct Release: Decodable { let tag_name: String, body: String?, published_at: Date?, draft: Bool, prerelease: Bool }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode([Release].self, from: data).filter { !$0.draft && !$0.prerelease }.map {
            Notes(version: $0.tag_name.hasPrefix("v") ? String($0.tag_name.dropFirst()) : $0.tag_name, date: $0.published_at, blocks: blocks($0.body ?? ""))
        }
        .sorted { Updater.isNewer($0.version, than: $1.version) }
    }

    /// The parts of Markdown that release notes use. How to install is left out: whoever reads this already has.
    static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = [], code: [String]?, skipping = false
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init) {
            let plain = line.trimmingCharacters(in: .whitespaces)
            if plain.hasPrefix("```") {
                if let lines = code { if !skipping { blocks.append(.code(lines.joined(separator: "\n"))) }; code = nil } else { code = [] }
                continue
            }
            if code != nil { code?.append(line); continue }
            if plain.hasPrefix("#") {
                let title = plain.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                let simple = title.lowercased().replacing("’", with: "'")
                skipping = simple.hasPrefix("install")
                // The version is already a title for these.
                if !skipping, !["what's new", "what's in it"].contains(simple) { blocks.append(.heading(title)) }
            } else if skipping || plain.isEmpty {
                continue
            } else if plain.hasPrefix("- ") || plain.hasPrefix("* ") {
                blocks.append(.item(mark: "•", String(plain.dropFirst(2))))
            } else if let step = plain.prefixMatch(of: #/(\d+\.)\s+/#) {
                blocks.append(.item(mark: String(step.1), String(plain[step.range.upperBound...])))
            } else {
                blocks.append(.text(plain))
            }
        }
        return blocks
    }
}

/// What's new in Scoot, version by version, without leaving the app.
struct Changelog: View {
    let updater: Updater, busy: Bool
    let close: () -> Void

    private var offered: Bool { if case .available = updater.stage { true } else { false } }

    var body: some View {
        VStack(spacing: 0) {
            Text("What’s New in Scoot").font(.title2.bold()).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 14)
            Divider()
            if updater.notes.isEmpty { empty.frame(maxWidth: .infinity, maxHeight: .infinity) } else { versions }
            Divider()
            HStack(spacing: 10) {
                Spacer()
                Button(offered ? "Not Now" : "Done", action: close).keyboardShortcut(.cancelAction).buttonStyle(.glass).controlSize(.extraLarge)
                if offered {
                    Button("Update") { close(); updater.install() }.keyboardShortcut(.defaultAction).buttonStyle(MainAction()).disabled(busy)
                        .help(busy ? "You can update once the copy has finished" : "Update and open Scoot again")
                }
            }
            .padding(16)
        }
        .frame(width: 540, height: 520)
        .task { await updater.loadNotes() }
    }

    @ViewBuilder private var empty: some View {
        if updater.notesFailed {
            ContentUnavailableView {
                Label("Can’t Get the List", systemImage: "wifi.slash")
            } description: { Text("Check that the Mac is online.") } actions: {
                Button("Try Again") { Task { await updater.loadNotes() } }
            }
        } else { ProgressView().controlSize(.small) }
    }

    private var versions: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                ForEach(updater.notes) { notes in
                    VStack(alignment: .leading, spacing: 10) {
                        title(notes)
                        ForEach(Array(notes.blocks.enumerated()), id: \.offset) { _, block in show(block) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .textSelection(.enabled)
            .padding(28)
        }
    }

    private func title(_ notes: Notes) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(notes.version).font(.system(size: 22, weight: .bold)).fontWidth(.expanded)
            if notes.version == Updater.current {
                Text("You have this").font(.callout).foregroundStyle(.secondary)
            } else if Updater.isNewer(notes.version, than: Updater.current) {
                Text("New").font(.callout.weight(.semibold)).foregroundStyle(.tint)
            }
            Spacer()
            if let date = notes.date { Text(date.formatted(date: .abbreviated, time: .omitted)).font(.callout).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func show(_ block: Notes.Block) -> some View {
        switch block {
        case .heading(let text): Text(styled(text)).font(.headline).padding(.top, 6).accessibilityAddTraits(.isHeader)
        case .text(let text): Text(styled(text)).fixedSize(horizontal: false, vertical: true)
        case .item(let mark, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(mark).foregroundStyle(.secondary).monospacedDigit().accessibilityHidden(mark == "•")
                Text(styled(text)).fixedSize(horizontal: false, vertical: true)
            }
        case .code(let text):
            Text(text).font(.callout.monospaced()).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8, style: .continuous))
        }
    }

    /// Bold, code and links within a line.
    private func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
