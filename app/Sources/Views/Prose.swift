import SwiftUI

/// Headings, lists and paragraphs, for release notes and Help.
struct Prose: View {
    let blocks: [Notes.Block]

    var body: some View {
        ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in show(block) }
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
