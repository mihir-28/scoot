import SwiftUI

/// The folder that's open, drawn so that what takes up more space is bigger.
struct StorageMap: View {
    @Bindable var browser: Browser
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// What the pointer is on, for the middle of the rings.
    @State private var pointed: Int?

    private var items: [Item] { browser.visible }
    private var unknown: [Item] { items.filter { $0.folder && browser.index.sizes[$0.id] == nil } }

    var body: some View {
        let shares = Treemap.shares(items, sizes: browser.index.sizes)
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Picker("Style", selection: $browser.mapStyle) {
                    ForEach(MapStyle.allCases, id: \.self) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Text(caption(shares)).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            GeometryReader { space in
                let whole = CGRect(origin: .zero, size: space.size)
                switch browser.mapStyle {
                case .blocks: blocks(shares, whole)
                case .bubbles: bubbles(shares, whole)
                case .rings: rings(shares, whole)
                case .bars: bars(shares)
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: shares)
            // Always this tall, so everything stays where it is when the selection bar appears over it.
            Text("Click a folder to look inside, or a file to select it.")
                .font(.callout).foregroundStyle(.secondary)
                .opacity(browser.selection.isEmpty && !shares.isEmpty ? 1 : 0)
                .frame(height: 76)
        }
        .padding(.horizontal, 16)
        .overlay { if shares.isEmpty, !items.isEmpty { nothing } }
        .contentShape(.rect)
        .dropDestination(for: URL.self) { urls, _ in browser.copyToPhone(urls); return browser.canWrite }
    }

    // MARK: The styles

    private func blocks(_ shares: [Treemap.Share], _ whole: CGRect) -> some View {
        let places = Treemap.layout(shares.map { Double($0.size) }, in: whole)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(zip(shares, places)), id: \.0.id) { share, place in
                tile(share, RoundedRectangle(cornerRadius: 7, style: .continuous).inset(by: 1.5)) {
                    if place.width > 64, place.height > 30 {
                        TileLabel(share: share, amount: place.height > 48, centred: false, symbol: place.width > 120).padding(9).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .frame(width: place.width, height: place.height).offset(x: place.minX, y: place.minY)
            }
        }
    }

    private func bubbles(_ shares: [Treemap.Share], _ whole: CGRect) -> some View {
        let places = Treemap.bubbles(shares.map { Double($0.size) }, in: whole)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(zip(shares, places)), id: \.0.id) { share, place in
                tile(share, Circle().inset(by: 1.5)) {
                    if place.width > 62 { TileLabel(share: share, amount: place.width > 84, centred: true).padding(.horizontal, place.width * 0.1) }
                }
                .frame(width: place.width, height: place.height).offset(x: place.minX, y: place.minY)
            }
        }
    }

    /// The inner ring is this folder. Around each folder in it is what that one holds.
    private func rings(_ shares: [Treemap.Share], _ whole: CGRect) -> some View {
        let turns = Treemap.turns(shares.map { Double($0.size) }), radius = min(whole.width, whole.height) / 2
        return ZStack {
            ForEach(Array(zip(shares, turns)), id: \.0.id) { share, turn in
                let length = turn.upperBound - turn.lowerBound
                tile(share, Wedge(turn: turn, inner: 0.36, outer: 0.72), touching: AnyShape(Wedge(turn: turn, inner: 0.36, outer: 1))) {
                    ForEach(Array(inside(share, turn).enumerated()), id: \.offset) { _, part in
                        Wedge(turn: part.turn, inner: 0.74, outer: 1).fill(Look(part.share).color.opacity(0.62))
                    }
                    if length * 2 * .pi * 0.54 * radius > 58, radius * 0.36 > 50 {
                        let angle = (turn.lowerBound + turn.upperBound) * .pi - .pi / 2
                        TileLabel(share: share, amount: length > 0.06, centred: true)
                            .frame(width: min(radius * 0.33, length * 2 * .pi * 0.54 * radius))
                            .offset(x: cos(angle) * radius * 0.54, y: sin(angle) * radius * 0.54)
                    }
                }
                .onHover { on in if on { pointed = share.id } else if pointed == share.id { pointed = nil } }
            }
            middle(shares).frame(width: radius * 0.62)
        }
        .frame(width: radius * 2, height: radius * 2)
        .frame(width: whole.width, height: whole.height)
    }

    private func middle(_ shares: [Treemap.Share]) -> some View {
        let share = shares.first { $0.id == pointed }
        return VStack(spacing: 2) {
            Text(share?.name ?? browser.path.last?.name ?? "All files").fontWeight(.semibold).lineLimit(2).truncationMode(.middle)
            Text((share?.size ?? shares.reduce(0) { $0 + $1.size }).formatted(.byteCount(style: .file))).font(.callout).monospacedDigit().foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func inside(_ share: Treemap.Share, _ turn: ClosedRange<Double>) -> [(share: Treemap.Share, turn: ClosedRange<Double>)] {
        guard let item = share.item, item.folder, turn.upperBound - turn.lowerBound > 0.01, let found = browser.index.contents(of: item.id) else { return [] }
        let parts = Treemap.shares(found.filter { browser.showHidden || !$0.name.hasPrefix(".") }, sizes: browser.index.sizes, most: 12)
        return Array(zip(parts, Treemap.turns(parts.map { Double($0.size) }, from: turn.lowerBound, to: turn.upperBound)))
    }

    private func bars(_ shares: [Treemap.Share]) -> some View {
        let most = Double(shares.first.map { max($0.size, shares.last!.size) } ?? 1)
        return ScrollView {
            VStack(spacing: 4) {
                ForEach(shares) { share in
                    let look = Look(share), on = share.item.map { browser.selection.contains($0.id) } ?? false
                    Button { press(share) } label: {
                        HStack(spacing: 12) {
                            Label(share.name, systemImage: look.symbol).lineLimit(1).truncationMode(.middle).frame(width: 210, alignment: .leading)
                            GeometryReader { room in
                                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(look.color)
                                    .frame(width: max(4, room.size.width * Double(share.size) / most))
                            }
                            .frame(height: 20)
                            Text(share.amount).monospacedDigit().foregroundStyle(.secondary).frame(width: 84, alignment: .trailing)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(.tint.opacity(on ? 0.25 : 0), in: .rect(cornerRadius: 8, style: .continuous))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .described(share, selected: on)
                    .contextMenu { if let item = share.item { menu(item) } }
                }
            }
        }
    }

    private func tile<Outline: Shape, Content: View>(_ share: Treemap.Share, _ outline: Outline, touching: AnyShape? = nil, @ViewBuilder _ content: () -> Content) -> some View {
        let on = share.item.map { browser.selection.contains($0.id) } ?? false
        return Tile(share: share, selected: on, outline: outline, touching: touching ?? AnyShape(outline), content: content()) { press(share) }
            .contextMenu { if let item = share.item { menu(item) } }
    }

    // MARK: Words

    private func caption(_ shares: [Treemap.Share]) -> String {
        let total = shares.reduce(0) { $0 + $1.size }
        var text = total > 0 ? "\(total.formatted(.byteCount(style: .file))) in \(browser.path.last.map { "“\($0.name)”" } ?? "all files")" : ""
        if total > 0, let first = unknown.first {
            text += unknown.count == 1 ? ", without “\(first.name)”, which" : ", without \(unknown.count) folders, which"
            text += browser.index.stage == .reading ? " Scoot is still reading" : " Scoot couldn’t read completely"
        }
        return text
    }

    @ViewBuilder private var nothing: some View {
        if browser.index.stage == .reading || browser.gathering {
            ContentUnavailableView { ProgressView() } description: { Text("Scoot is reading the whole phone. Sizes appear once that’s done.") }
        } else {
            ContentUnavailableView("Nothing to Measure", systemImage: "square.split.2x2",
                                   description: Text(unknown.isEmpty ? "Everything in here is empty." : "Scoot couldn’t read these folders completely, so their size isn’t known."))
        }
    }

    // MARK: Clicks

    private func press(_ share: Treemap.Share) {
        guard let item = share.item else { browser.asMap = false; return }
        if item.folder { return browser.open(item) }
        let on = browser.selection.contains(item.id)
        if NSEvent.modifierFlags.contains(.command) { browser.selection.formSymmetricDifference([item.id]) } else { browser.selection = on ? [] : [item.id] }
    }

    @ViewBuilder private func menu(_ item: Item) -> some View {
        let act = { (run: @escaping () -> Void) in { browser.selection = [item.id]; run() } }
        Button(item.folder ? "Open" : "Quick Look", systemImage: item.folder ? "folder" : "eye") { browser.open(item) }
        Button("Show in the List", systemImage: "list.bullet", action: act { browser.asMap = false })
        Button("Save To…", systemImage: "folder", action: act { browser.saveToFolder() })
        if browser.canWrite {
            Button("Move to Mac…", systemImage: "arrow.right.doc.on.clipboard", action: act { browser.moveToFolder() })
            Divider()
            Button("Delete…", systemImage: "trash", action: act { browser.confirmingDelete = browser.selected })
        }
    }
}

/// One part of the map, in whatever shape. `touching` is where it can be clicked.
private struct Tile<Outline: Shape, Content: View>: View {
    let share: Treemap.Share, selected: Bool, outline: Outline, touching: AnyShape, content: Content, action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            outline.fill(Look(share).color)
                .overlay { outline.fill(.white.opacity(hovering ? 0.14 : 0)) }
                .overlay { content }
                .overlay { if selected { outline.stroke(.white, lineWidth: 3).padding(2) } }
                .contentShape(touching)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .described(share, selected: selected)
    }
}

private struct TileLabel: View {
    let share: Treemap.Share, amount: Bool, centred: Bool
    var symbol = false

    var body: some View {
        VStack(alignment: centred ? .center : .leading, spacing: 1) {
            if symbol { Label(share.name, systemImage: Look(share).symbol).fontWeight(.semibold) } else { Text(share.name).fontWeight(.semibold) }
            if amount { Text(share.amount).font(.callout).monospacedDigit().opacity(0.9) }
        }
        .lineLimit(1).truncationMode(.middle)
        .foregroundStyle(.white)
    }
}

/// A piece of a ring. The turn starts at the top, and the radii are parts of the whole.
private struct Wedge: Shape {
    let turn: ClosedRange<Double>, inner: Double, outer: Double

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2, centre = CGPoint(x: rect.midX, y: rect.midY)
        // A sliver of space between the pieces, unless there's only one.
        let gap = turn.upperBound - turn.lowerBound > 0.999 ? 0 : min(0.0016, (turn.upperBound - turn.lowerBound) / 4)
        let (from, to) = (Angle.degrees((turn.lowerBound + gap) * 360 - 90), Angle.degrees((turn.upperBound - gap) * 360 - 90))
        var path = Path()
        path.addArc(center: centre, radius: radius * outer, startAngle: from, endAngle: to, clockwise: false)
        path.addArc(center: centre, radius: radius * inner, startAngle: to, endAngle: from, clockwise: true)
        path.closeSubpath()
        return path
    }
}

/// The colour and the symbol for a kind of file.
private struct Look {
    let symbol: String, color: Color

    /// Blues, so folders still look like folders.
    private static let folders = [
        Color(red: 0.13, green: 0.36, blue: 0.79), Color(red: 0.06, green: 0.46, blue: 0.56), Color(red: 0.31, green: 0.31, blue: 0.75),
        Color(red: 0.11, green: 0.45, blue: 0.72), Color(red: 0.20, green: 0.29, blue: 0.56),
    ]

    /// Dark enough for white text, by day and by night.
    init(_ share: Treemap.Share) {
        guard let item = share.item else { (symbol, color) = ("ellipsis", Color(red: 0.42, green: 0.44, blue: 0.49)); return }
        if item.folder { (symbol, color) = ("folder.fill", Self.folders[share.rank % Self.folders.count]); return }
        switch Filter.Kind.allCases.first(where: { Filter(kind: $0).matches(item) }) {
        case .photos: (symbol, color) = ("photo", Color(red: 0.08, green: 0.49, blue: 0.37))
        case .videos: (symbol, color) = ("play.rectangle", Color(red: 0.48, green: 0.25, blue: 0.76))
        case .audio: (symbol, color) = ("music.note", Color(red: 0.76, green: 0.19, blue: 0.42))
        case .documents: (symbol, color) = ("doc.text", Color(red: 0.69, green: 0.34, blue: 0.06))
        case nil: (symbol, color) = ("doc", Color(red: 0.34, green: 0.37, blue: 0.43))
        }
    }
}

private extension Treemap.Share {
    var name: String { item?.name ?? "\(count.formatted()) smaller items" }
    var amount: String { size.formatted(.byteCount(style: .file)) }
}

private extension View {
    func described(_ share: Treemap.Share, selected: Bool) -> some View {
        help("\(share.name), \(share.amount)")
            .accessibilityLabel("\(share.name), \(share.amount)")
            .accessibilityHint(share.item == nil ? "Shows the list" : share.item!.folder ? "Opens the folder" : "Selects the file")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
