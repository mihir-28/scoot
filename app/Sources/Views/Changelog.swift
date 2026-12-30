import SwiftUI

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
                        Prose(blocks: notes.blocks)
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
}
