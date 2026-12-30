import SwiftUI

/// How to use Scoot. A page like the others, so Back returns to whatever was there before.
struct Help: View {
    @Bindable var guide: Guide

    var body: some View {
        HStack(spacing: 0) {
            List(Topic.allCases, id: \.self, selection: $guide.topic) { Label($0.rawValue, systemImage: $0.symbol) }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .frame(width: 196)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(topic.rawValue).font(.system(size: 26, weight: .bold)).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
                    if topic == .shortcuts { Keys() } else { Prose(blocks: Notes.blocks(topic.text)).textSelection(.enabled) }
                }
                .frame(maxWidth: topic == .shortcuts ? 720 : 560, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Each topic starts at its top.
            .id(topic)
        }
        // Esc leaves, wherever the focus is.
        .background { Button("Close Help") { guide.close() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
    }

    private var topic: Topic { guide.topic ?? .connect }
}

private struct Keys: View {
    private let all = Shortcut.sections

    /// Side by side, so everything shows at once, or in one column when the window is narrow.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 20) {
                column([all[0], all[1], all[5]]).frame(minWidth: 270, maxWidth: .infinity, alignment: .leading)
                column([all[2], all[3], all[4]]).frame(minWidth: 270, maxWidth: .infinity, alignment: .leading)
            }
            column(all)
        }
    }

    private func column(_ sections: [Shortcut.Section]) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 6) {
                    Text(section.title).font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(section.rows) { row in
                        HStack(spacing: 10) {
                            HStack(spacing: 4) { ForEach(Array(row.caps.enumerated()), id: \.offset) { _, cap in key(cap) } }
                                .frame(width: 86, alignment: .leading)
                            Text(row.text).fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func key(_ cap: String) -> some View {
        Text(cap).font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 6)
            .frame(minWidth: 25, minHeight: 24)
            .background(.quaternary.opacity(0.7), in: .rect(cornerRadius: 6, style: .continuous))
    }
}
