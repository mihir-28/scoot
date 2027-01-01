import SwiftUI

/// The phone, drawn. Its screen shows an ever-changing pattern, and fills as files are copied.
struct PhoneFigure: View {
    var pattern: Pattern
    /// 0...1 while something is being copied.
    var progress: Double?
    var toMac = false
    /// Shown on the screen when the phone needs something, over a dimmed pattern.
    var symbol: String?
    var paused = false
    /// How much of the width the frame takes on each side.
    private let bezel = 0.023

    var body: some View {
        GeometryReader { box in
            let w = box.size.width, body = RoundedRectangle(cornerRadius: w * 0.17, style: .continuous)
            ZStack {
                // Side buttons, then the body.
                VStack(spacing: w * 0.06) {
                    Capsule().frame(width: w * 0.03, height: w * 0.26)
                    Capsule().frame(width: w * 0.03, height: w * 0.15)
                }
                .foregroundStyle(Color(white: 0.28))
                .offset(x: w * 0.505, y: -box.size.height * 0.16)
                body.fill(Color(white: 0.07))
                body.strokeBorder(LinearGradient(colors: [Color(white: 0.5), Color(white: 0.24)], startPoint: .top, endPoint: .bottom), lineWidth: w * 0.012)
                screen(w)
                    // The inner curve is the outer one less the bezel, so the edge looks even all round.
                    .clipShape(.rect(cornerRadius: w * (0.17 - bezel), style: .continuous))
                    .padding(w * bezel)
                Circle().fill(.black)
                    .frame(width: w * 0.05)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, w * 0.07)
            }
        }
        .aspectRatio(0.485, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func screen(_ w: CGFloat) -> some View {
        ZStack {
            LivingPattern(pattern: pattern)
                .blur(radius: symbol == nil ? 0 : 14, opaque: true)
            if let symbol, progress == nil {
                Rectangle().fill(.black.opacity(0.38))
                Image(systemName: symbol)
                    .font(.system(size: w * 0.22, weight: .regular))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
            }
            if let progress { filling(progress, w).transition(.opacity) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func filling(_ progress: Double, _ w: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            Rectangle().fill(.black.opacity(0.5))
            Liquid(progress: progress)
            VStack(spacing: w * 0.03) {
                Image(systemName: paused ? "pause.fill" : toMac ? "arrow.up.right" : "arrow.down").contentTransition(.symbolEffect(.replace)).font(.system(size: w * 0.13, weight: .bold))
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: w * 0.24, weight: .bold)).monospacedDigit()
                    .contentTransition(.numericText(value: progress))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 6)
            .frame(maxHeight: .infinity)
        }
    }
}

/// One layout for every state: the phone on the left, and what you can do about it on the right.
struct Home: View {
    let browser: Browser
    @State private var dropping = false
    @State private var showingHelp = false
    @State private var offeringArrival = Arrival.canOffer && !Arrival.isOn && !UserDefaults.standard.bool(forKey: "arrivalAnswered")
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var ready: Bool { browser.place != nil }
    private var transfer: Transfer? { browser.current.flatMap { $0.started ? $0 : nil } }

    var body: some View {
        HStack(spacing: 64) {
            PhoneFigure(pattern: browser.pattern, progress: transfer?.fraction,
                        toMac: transfer?.toMac ?? false, symbol: symbol, paused: transfer?.paused ?? false)
                .frame(minHeight: 280, maxHeight: 430)
                .scaleEffect(dropping && !reduceMotion ? 1.04 : 1)
                .shadow(color: dropping ? .accentColor.opacity(0.7) : .black.opacity(0.3), radius: dropping ? 26 : 22, y: dropping ? 0 : 12)
                .animation(.spring(duration: 0.3, bounce: 0.2), value: dropping)
                .contentShape(.rect)
                .onTapGesture { browser.pattern = .random(after: browser.pattern) }
                .help("Click for a new pattern")
            Group {
                if ready { details } else { advice }
            }
            .frame(width: 330, alignment: .leading)
            .transition(.opacity)
        }
        .padding(.horizontal, 40)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Wash(pattern: browser.pattern) }
        .animation(.smooth(duration: 0.5), value: ready)
        .animation(.easeInOut(duration: 2.5), value: browser.pattern)
        .task(id: browser.pattern) { await wait() }
        .animation(.smooth(duration: 0.3), value: browser.device?.state)
        .animation(.linear(duration: 0.15), value: transfer?.fraction)
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .contentShape(.rect)
        .dropDestination(for: URL.self) { urls, _ in
            // Over the cable when there is one, and over Wi-Fi when there isn't.
            if browser.canWrite { browser.copyToPhone(urls) } else { browser.wireless.send(urls) }
            return true
        } isTargeted: { dropping = $0 }
    }

    /// Something new every half a minute, unless nobody can see it, a copy is using the screen, or
    /// the Mac is set to reduce motion.
    private func wait() async {
        guard !reduceMotion else { return }
        repeat { try? await Task.sleep(for: .seconds(30)) }
        while !Task.isCancelled && (!NSApp.occlusionState.contains(.visible) || transfer != nil)
        if !Task.isCancelled { browser.pattern = .random(after: browser.pattern) }
    }

    // MARK: Connected

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(browser.device?.name ?? "")
                .font(.system(size: 34, weight: .bold)).fontWidth(.expanded).tracking(-0.6)
                .lineLimit(2).minimumScaleFactor(0.7)
            if let storage = browser.storage {
                Button { browser.showMap() } label: { space(storage).contentShape(.rect) }
                    .buttonStyle(.plain).padding(.top, 10)
                    .help("See what takes up the space")
                    .accessibilityHint("Shows what takes up the space")
            }
            BackupButton(browser: browser).padding(.top, 18)
            VStack(spacing: 2) {
                Row(title: "Photos", symbol: "photo.on.rectangle", count: count(browser.photos)) { browser.show(.photos) }
                Row(title: "Videos", symbol: "play.rectangle", count: count(browser.videos)) { browser.show(.videos) }
                ForEach(shortcuts, id: \.item.id) { entry in
                    Row(title: entry.title, symbol: entry.symbol, count: browser.index.sizes[entry.item.id].map { $0.formatted(.byteCount(style: .file)) }) { browser.openShortcut(entry.item) }
                }
                Row(title: "All Files", symbol: "folder") { browser.show(.files) }
                if !browser.syncedFolders.isEmpty {
                    Row(title: "Synced Folders", symbol: "arrow.trianglehead.2.clockwise", count: browser.syncedFolders.count.formatted()) { browser.sync.isOpen = true }
                }
            }
            .padding(.horizontal, -12)
            .padding(.top, 14)
            if offeringArrival, !dropping { arrivalOffer.padding(.top, 14) } else {
            Text(dropping ? "Let go to copy to Downloads on the phone" : "Drop files on the phone to copy them over")
                .font(.callout).foregroundStyle(.secondary)
                .contentTransition(.opacity)
                .padding(.top, 16)
                .opacity(browser.canWrite ? 1 : 0)
            }
        }
    }

    private var arrivalOffer: some View {
        HStack(spacing: 10) {
            Text("Open when a phone is plugged in?").font(.callout).foregroundStyle(.secondary)
            Spacer()
            Button("Turn On") {
                do { try Arrival.turnOn(); offeringArrival = false } catch { browser.alert = error.localizedDescription }
            }
            Button("Not now", systemImage: "xmark") { offeringArrival = false }
                .labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 22, height: 22).contentShape(.rect).help("You can turn this on later in Settings")
        }
        .controlSize(.small)
        .onDisappear { if !offeringArrival { UserDefaults.standard.set(true, forKey: "arrivalAnswered") } }
    }

    private func count(_ items: [Item]) -> String? {
        items.isEmpty && browser.gathering ? nil : items.count.formatted()
    }

    private var shortcuts: [(title: String, symbol: String, item: Item)] {
        [("Downloads", "arrow.down.circle", "Download"), ("Music", "music.note", "Music"), ("Documents", "doc", "Documents")]
            .compactMap { title, symbol, folder in browser.shortcut(folder).map { (title, symbol, $0) } }
    }

    private func space(_ storage: Device.Storage) -> some View {
        let used = storage.total > 0 ? Double(storage.total - storage.free) / Double(storage.total) : 0
        let style = ByteCountFormatStyle(style: .file)
        return VStack(alignment: .leading, spacing: 7) {
            Capsule().fill(.quaternary)
                .overlay(alignment: .leading) {
                    GeometryReader { Capsule().fill(.tint).frame(width: max(6, $0.size.width * min(1, max(0, used)))) }
                }
                .frame(height: 6)
                .accessibilityHidden(true)
            HStack {
                Text("\(storage.free.formatted(style)) free of \(storage.total.formatted(style))")
                    .foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Text("See what’s using it").font(.callout).foregroundStyle(.tint)
            }
            .lineLimit(1)
        }
    }

    private struct Row: View {
        let title: String, symbol: String
        var count: String?
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 12) {
                    Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(.primary.opacity(0.85))
                    .frame(width: 28, height: 28)
                    Text(title).font(.system(size: 16, weight: .medium))
                    Spacer()
                    if let count { Text(count).foregroundStyle(.secondary).monospacedDigit() }
                    Image(systemName: "chevron.forward").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(hovering ? .secondary : .quaternary)
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .contentShape(.rect)
            }
            .buttonStyle(RowStyle(hovering: hovering))
            .onHover { hovering = $0 }
        }
    }

    private struct RowStyle: ButtonStyle {
        let hovering: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.background(
                .primary.opacity(configuration.isPressed ? 0.12 : hovering ? 0.06 : 0),
                in: .rect(cornerRadius: 10, style: .continuous))
        }
    }

    // MARK: Not connected yet

    private var state: Device.State? { browser.device?.state }
    private var name: String { browser.device?.name ?? "" }

    @ViewBuilder private var advice: some View {
        if state == nil { welcome } else {
            VStack(alignment: .leading, spacing: 10) {
                heading(title)
                Text(message).font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if state == .connecting { ProgressView().controlSize(.small).padding(.top, 6) }
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 34, weight: .bold)).fontWidth(.expanded).tracking(-0.6)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The two ways in, side by side in importance.
    private var welcome: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Bring your phone closer")
            VStack(alignment: .leading, spacing: 20) {
                Tip(symbol: "cable.connector", title: "Plug it in", text: "Browse, back up and copy everything. Unlock the phone and choose File Transfer.")
                if browser.wireless.isOn {
                    Tip(symbol: "square.and.arrow.down", title: "Send from the phone", text: browser.wireless.problem
                        ?? "On the same Wi-Fi, tap Share, then Quick Share, and pick \(browser.wireless.name).")
                }
                VStack(alignment: .leading, spacing: 7) {
                    Tip(symbol: "square.and.arrow.up", title: "Send to the phone",
                        text: dropping ? "Let go to send over Wi-Fi." : "Drop files here to send them over Wi-Fi.")
                    Button("Choose Files…") { browser.wireless.chooseAndSend() }.controlSize(.small).padding(.leading, 44)
                }
            }
            .padding(.top, 26)
            Button("Phone not showing up?") { showingHelp = true }
                .buttonStyle(.link).padding(.top, 24).padding(.leading, 44)
                .popover(isPresented: $showingHelp, arrowEdge: .bottom) { ConnectionHelp(wireless: browser.wireless.isOn) }
        }
    }

    private var symbol: String? {
        switch state {
        case nil, .ready: nil
        case .needsUnlock: "lock"
        case .needsFileTransfer: "hand.tap"
        case .busy, .failed: "exclamationmark.triangle"
        default: "ellipsis"
        }
    }
    private var title: String {
        switch state {
        case .needsFileTransfer: "Turn on File Transfer"
        case .needsUnlock: "Unlock \(name)"
        case .busy: "Another app is using \(name)"
        case .failed: "Can’t connect to \(name)"
        default: "Connecting to \(name)"
        }
    }
    private var message: String {
        switch state {
        case .needsFileTransfer: "On the phone, swipe down from the top, tap the USB notification, then choose File Transfer."
        case .needsUnlock: "If it asks how to use the USB connection, choose File Transfer. If it asks to allow access, tap Allow."
        case .busy: "Quit \(browser.device?.detail ?? "the other app") and the phone will connect by itself."
        case .failed: "\(browser.device?.detail ?? "") Trying again…"
        default: "This takes a few seconds."
        }
    }
}

/// The window takes on the colours of the pattern.
private struct Wash: View {
    let pattern: Pattern
    @Environment(\.accessibilityReduceTransparency) private var plain
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if !plain {
                LinearGradient(colors: Array(pattern.colors.prefix(4)), startPoint: .topLeading, endPoint: .bottomTrailing)
                    .saturation(1.1)
                    .opacity(scheme == .dark ? 0.26 : 0.2)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
