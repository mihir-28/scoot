import SwiftUI

/// Whatever is being copied, in the top right corner. It isn't there when nothing is.
///
/// A long copy mustn't cover the page, so it soon shrinks to a small pill, and opens again under the pointer.
struct TransferToast: View {
    let browser: Browser
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingProblems = false
    @State private var showingAll = false
    @State private var hovering = false
    /// The copy that has been on show long enough.
    @State private var seen: UUID?

    private var current: Transfer? {
        browser.current ?? browser.transfers.last
    }
    /// Clear of the album tabs and column titles, which stay useful while copying.
    private var top: CGFloat {
        if browser.guide.isOpen { return 8 }
        return switch browser.place == nil ? .home : browser.screen {
        case .home: -8
        case .files: 36
        case .photos, .videos: (browser.albums[browser.screen]?.count ?? 0) > 1 ? 48 : 8
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let transfer = current {
                let small = transfer.state == .active && transfer.started && seen == transfer.id && !hovering && !showingAll
                toast(transfer, small)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                    .id(transfer.id)
                    .task(id: transfer.id) {
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled { seen = transfer.id }
                    }
            }
        }
        // On the outside, so it stays open when another copy gets its turn.
        .popover(isPresented: $showingAll, arrowEdge: .bottom) { all }
        .onChange(of: browser.active.isEmpty) { _, none in if none { showingAll = false } }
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
        if browser.active.count > 1 { icon("Show all copies", "list.bullet") { showingAll = true } }
        icon(t.state == .active ? "Cancel" : "Dismiss", "xmark") {
            if t.state == .active { t.cancel() } else { browser.dismiss(t) }
        }
    }

    /// Every copy that isn't finished, in the order they'll go.
    private var all: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(browser.active) { t in
                    HStack(spacing: 2) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.label).lineLimit(1).truncationMode(.middle)
                            Text(status(t)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        if t.waiting, browser.active.first(where: \.waiting) !== t {
                            icon("Do Next", "arrow.up.to.line") { browser.doNext(t) }.accessibilityLabel("Do \(t.label) next")
                        }
                        if t.canPause {
                            icon(t.wantsPause ? "Resume" : "Pause", t.wantsPause ? "play.fill" : "pause.fill") { t.pause(!t.wantsPause) }
                                .accessibilityLabel("\(t.wantsPause ? "Resume" : "Pause") \(t.label)")
                        }
                        icon("Cancel", "xmark") { t.cancel() }.accessibilityLabel("Cancel \(t.label)")
                    }
                }
            }
            .padding(16)
        }
        .frame(width: 340)
        .frame(maxHeight: 300)
    }

    private func status(_ t: Transfer) -> String {
        let place = t.toMac ? "To the Mac" : "To the phone"
        if t.wantsPause { return place + ", paused" }
        if t.away { return place + ", waiting for the phone" }
        guard t.started, let fraction = t.fraction else { return place + (t.started ? "" : ", waiting") }
        return place + ", " + fraction.formatted(.percent.precision(.fractionLength(0)))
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
        if t.isMove {
            return switch t.state {
            case .active: t.started ? "Moving \(t.label) \(place)" : "Preparing \(t.label)"
            case .finished: "Moved \(t.label) \(place)"
            case .failed: "Couldn’t move \(t.label)"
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
        case .failed(let why): return t.isBackup ? why + " What’s already saved is kept." : t.isMove ? why + " What wasn’t moved is still on the phone." : why
        case .finished:
            let missed = (t.outcome.failed ?? []).count + (t.outcome.skipped ?? 0)
            if missed > 0, t.isMove { return missed == 1 ? "1 item is still on the phone" : "\(missed) items are still on the phone" }
            if missed > 0 { return missed == 1 ? "1 item wasn’t copied" : "\(missed) items weren’t copied" }
            guard let there = t.outcome.there, there > 0, t.outcome.copied != 0 else { return nil }
            return there == 1 ? "1 file was already there" : "\(there.formatted()) files were already there"
        case .active:
            if t.away { return "Waiting for the phone. Connect it again to carry on." }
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
