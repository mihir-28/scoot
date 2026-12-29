import SwiftUI

/// Repeatable randomness, so a pattern looks the same each time it is drawn.
struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A made-up picture for the phone's screen. Both the arrangement and the colours are invented each time.
struct Pattern: Equatable {
    enum Kind: CaseIterable { case flow, tiles, waves, arcs, circles, rays, ribbons, petals, hills, stripes }
    let seed: UInt64, kind: Kind, colors: [Color], pale: Color, hue: Double

    /// The last few kinds shown, so the next one always looks different.
    private static var recent: [Kind] = []

    static func random(after old: Pattern? = nil) -> Pattern {
        if let old, recent.last != old.kind { recent.append(old.kind) }
        recent = recent.suffix(4)
        let kind = Kind.allCases.filter { !recent.contains($0) }.randomElement()!
        recent.append(kind)
        // Move well around the colour wheel, too.
        var new = Pattern(seed: .random(in: 1...(.max)), kind: kind)
        while let old, abs(remainder(new.hue - old.hue, 360)) < 50 { new = Pattern(seed: .random(in: 1...(.max)), kind: kind) }
        return new
    }

    init(seed: UInt64, kind: Kind) {
        self.seed = seed
        self.kind = kind
        var dice = Dice(state: seed)
        hue = .random(in: 0..<360, using: &dice)
        // Ways of stepping around the wheel that people find pleasing together.
        let steps = [[0, 25, 50, 180, 205], [0, 120, 240, 30, 150], [0, 150, 210, 20, 180], [0, 30, 60, 90, 200], [0, 180, 40, 220, 80]]
            .randomElement(using: &dice)!
        // From deep to pale, so there is always contrast. Yellows only look clean when light and blues
        // carry depth best, so the hues nearest yellow get the lightest tones.
        let lights = [0.36, 0.54, 0.68, 0.8, 0.92], vivid = Double.random(in: 0.13...0.2, using: &dice), base = hue
        let hues = steps.map { (base + Double($0) + .random(in: -8...8, using: &dice)).truncatingRemainder(dividingBy: 360) }
            .sorted { abs(remainder($0 - 100, 360)) > abs(remainder($1 - 100, 360)) }
        let tones = zip(hues, lights).map { hue, light in
            // A dark yellow is a muddy olive. Lean it to a warm rust or a proper green.
            let clean = light < 0.72 && (50..<142).contains(hue) ? (hue < 95 ? 38 : 155) : hue
            return Pattern.color(light: light + .random(in: -0.03...0.03, using: &dice), chroma: vivid * (light > 0.85 ? 0.45 : 1), hue: clean)
        }
        pale = tones[4]
        colors = tones.shuffled(using: &dice)
    }

    /// OKLCH, where equal steps look equal, turned into a colour the screen can show.
    static func color(light: Double, chroma: Double, hue: Double) -> Color {
        var chroma = chroma
        while true {
            let a = chroma * cos(hue * .pi / 180), b = chroma * sin(hue * .pi / 180)
            let l = pow(light + 0.3963377774 * a + 0.2158037573 * b, 3)
            let m = pow(light - 0.1055613458 * a - 0.0638541728 * b, 3)
            let s = pow(light - 0.0894841775 * a - 1.2914855480 * b, 3)
            let rgb = [4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                       -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                       -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s]
            if chroma < 0.01 || rgb.allSatisfy({ (-0.001...1.001).contains($0) }) {
                let safe = rgb.map { min(1, max(0, $0)) }
                return Color(.sRGBLinear, red: safe[0], green: safe[1], blue: safe[2])
            }
            chroma *= 0.92
        }
    }
}

/// Fades from one pattern to the next.
struct LivingPattern: View {
    let pattern: Pattern
    @State private var under: Pattern?
    @State private var shown = 1.0

    var body: some View {
        ZStack {
            if let under { PatternView(pattern: under) }
            PatternView(pattern: pattern).opacity(shown)
        }
        .onChange(of: pattern) { old, _ in
            under = old
            shown = 0
            withAnimation(.easeInOut(duration: 2.5)) { shown = 1 } completion: { if shown == 1 { under = nil } }
        }
    }
}

struct PatternView: View {
    let pattern: Pattern
    private var colors: [Color] { pattern.colors }

    var body: some View {
        if pattern.kind == .flow { flow } else {
            Canvas(rendersAsynchronously: false) { context, size in
                var dice = Dice(state: pattern.seed ^ 0xA5A5)
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(colors[0]))
                switch pattern.kind {
                case .tiles: tiles(context, size, &dice)
                case .waves: waves(context, size, &dice)
                case .arcs: arcs(context, size, &dice)
                case .rays: rays(context, size, &dice)
                case .ribbons: ribbons(context, size, &dice)
                case .petals: petals(context, size, &dice)
                case .hills: hills(context, size, &dice)
                case .stripes: stripes(context, size, &dice)
                default: circles(context, size, &dice)
                }
            }
        }
    }

    private var flow: some View {
        var dice = Dice(state: pattern.seed ^ 0xA5A5)
        var points: [SIMD2<Float>] = [], fills: [Color] = []
        for y in 0..<4 {
            for x in 0..<3 {
                let nudge = { (edge: Bool, by: Float, d: inout Dice) -> Float in edge ? 0 : .random(in: -by...by, using: &d) }
                points.append([Float(x) / 2 + nudge(x != 1, 0.28, &dice), Float(y) / 3 + nudge(y == 0 || y == 3, 0.13, &dice)])
                fills.append(colors[(x + y * 2 + Int.random(in: 0...1, using: &dice)) % colors.count])
            }
        }
        return MeshGradient(width: 3, height: 4, points: points, colors: fills)
    }

    /// Quarter circles, halves and dots on a grid, like a tiled wall.
    private func tiles(_ context: GraphicsContext, _ size: CGSize, _ dice: inout Dice) {
        let side = size.width / 3
        for row in 0..<Int(ceil(size.height / side)) {
            for column in 0..<3 {
                let box = CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side + 0.5, height: side + 0.5)
                let pair = colors.shuffled(using: &dice)
                var tile = context
                tile.clip(to: Path(box))
                tile.fill(Path(box), with: .color(pair[0]))
                let corner = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY)].randomElement(using: &dice)!
                func dot(_ at: CGPoint, _ r: CGFloat, _ color: Color) {
                    tile.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2)), with: .color(color))
                }
                switch Int.random(in: 0...3, using: &dice) {
                case 0: dot(corner, side, pair[1])
                case 1: dot(corner, side, pair[1]); dot(corner, side * 0.5, pair[2])
                case 2: dot(CGPoint(x: box.midX, y: box.midY), side * 0.34, pair[1])
                default: dot(CGPoint(x: box.midX, y: corner.y), side * 0.5, pair[1])
                }
            }
        }
    }

    private func waves(_ context: GraphicsContext, _ size: CGSize, _ dice: inout Dice) {
        let bands = 7, lean = CGFloat.random(in: -0.2...0.2, using: &dice)
        for band in 1..<bands {
            let top = size.height * (CGFloat(band) / CGFloat(bands) + .random(in: -0.03...0.03, using: &dice))
            let swing = size.height * .random(in: 0.05...0.12, using: &dice) * (band.isMultiple(of: 2) ? 1 : -1)
            var path = Path()
            path.move(to: CGPoint(x: 0, y: top))
            path.addCurve(to: CGPoint(x: size.width, y: top + lean * size.width),
                          control1: CGPoint(x: size.width * 0.35, y: top - swing), control2: CGPoint(x: size.width * 0.65, y: top + swing))
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.addLine(to: CGPoint(x: 0, y: size.height))
            context.fill(path, with: .color(colors[band % colors.count]))
        }
    }

    private func arcs(_ context: GraphicsContext, _ size: CGSize, _ dice: inout Dice) {
        let centre = CGPoint(x: size.width * [0, 1].randomElement(using: &dice)!, y: size.height * .random(in: 0.55...1, using: &dice))
        let step = size.width * .random(in: 0.2...0.27, using: &dice)
        for ring in stride(from: 11, through: 1, by: -1) {
            let r = CGFloat(ring) * step
            context.fill(Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2)), with: .color(colors[ring % colors.count]))
        }
    }

    private func circles(_ context: GraphicsContext, _ size: CGSize, _ dice: inout Dice) {
        for i in 0..<11 {
            let r = size.width * .random(in: 0.18...0.62, using: &dice)
            let at = CGPoint(x: .random(in: 0...size.width, using: &dice), y: size.height * (CGFloat(i) + .random(in: 0...1, using: &dice)) / 11)
            context.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2)), with: .color(colors[1 + i % (colors.count - 1)].opacity(0.86)))
        }
    }

    private func disc(_ at: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2))
    }

    /// A sun and its beams.
    private func rays(_ context: GraphicsContext, _ size: CGSize, _ dice: inout Dice) {
        let centre = CGPoint(x: size.width * .random(in: 0.15...0.85, using: &dice), y: size.height * .random(in: 0.2...0.8, using: &dice))
        let beams = Int.random(in: 8...14, using: &dice) * 2, reach = size.height * 1.3, turn = Double.random(in: 0...1, using: &dice)
        for beam in 0..<beams {
            let from = (Double(beam) + turn) / Double(beams) * 2 * .pi, to = (Double(beam) + 1.03 + turn) / Double(beams) * 2 * .pi
            var path = Path()
            path.move(to: centre)
            path.addLine(to: CGPoint(x: centre.x + reach * cos(from), y: centre.y + reach * sin(from)))
            path.addLine(to: CGPoint(x: centre.x + reach * cos(to), y: centre.y + reach * sin(to)))
            path.closeSubpath()
            context.fill(path, with: .color(colors[[0, 1, 0, 2][beam % 4]]))
        }
        let r = size.width * .random(in: 0.2...0.32, using: &dice)
        context.fill(disc(centre, r), with: .color(colors[3]))
        context.fill(disc(centre, r * 0.6), with: .color(colors[4]))
    }

    /// Thick curving bands that join from square to square.
    private func ribbons(_ context: GraphicsContext, _ size: CGSize, _ dice: inout Dice) {
        let side = size.width / CGFloat(Int.random(in: 2...3, using: &dice)), rows = Int(ceil(size.height / side))
        let bands: [(CGFloat, Color)] = [(0.56, colors[1]), (0.34, colors[2]), (0.12, colors[3])]
        let flips = (0..<rows * 3).map { _ in Bool.random(using: &dice) }
        for (width, color) in bands {
            for row in 0..<rows {
                for column in 0..<Int(round(size.width / side)) {
                    let x = CGFloat(column) * side, y = CGFloat(row) * side, flip = flips[row * 3 + column]
                    var tile = context
                    tile.clip(to: Path(CGRect(x: x - 0.3, y: y - 0.3, width: side + 0.6, height: side + 0.6)))
                    for corner in flip ? [CGPoint(x: x, y: y), CGPoint(x: x + side, y: y + side)] : [CGPoint(x: x + side, y: y), CGPoint(x: x, y: y + side)] {
                        tile.stroke(disc(corner, side / 2), with: .color(color), lineWidth: side * width)
                    }
                }
            }
        }
    }

    /// Leaf shapes meeting in fours, like flowers on a tile.
    private func petals(_ context: GraphicsContext, _ size: CGSize, _ dice: inout Dice) {
        let side = size.width / CGFloat(Int.random(in: 2...4, using: &dice)), same = Bool.random(using: &dice)
        for row in 0..<Int(ceil(size.height / side)) {
            for column in 0..<Int(round(size.width / side)) {
                let x = CGFloat(column) * side, y = CGFloat(row) * side, even = (row + column).isMultiple(of: 2)
                context.fill(Path(CGRect(x: x, y: y, width: side + 0.5, height: side + 0.5)), with: .color(colors[even ? 0 : 1]))
                let (a, b, c, d) = even ? (CGPoint(x: x, y: y), CGPoint(x: x + side, y: y + side), CGPoint(x: x + side, y: y), CGPoint(x: x, y: y + side))
                                        : (CGPoint(x: x + side, y: y), CGPoint(x: x, y: y + side), CGPoint(x: x + side, y: y + side), CGPoint(x: x, y: y))
                var leaf = Path()
                leaf.move(to: a)
                leaf.addQuadCurve(to: b, control: c)
                leaf.addQuadCurve(to: a, control: d)
                context.fill(leaf, with: .color(colors[same ? (even ? 2 : 3) : Int.random(in: 2...4, using: &dice)]))
            }
        }
    }

    /// Layers of land under a big sun.
    private func hills(_ context: GraphicsContext, _ size: CGSize, _ dice: inout Dice) {
        // The sun has the palest colour to itself.
        let land = colors.filter { $0 != pattern.pale }
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(land[0]))
        context.fill(disc(CGPoint(x: size.width * .random(in: 0.25...0.75, using: &dice), y: size.height * .random(in: 0.2...0.36, using: &dice)),
                          size.width * .random(in: 0.18...0.3, using: &dice)), with: .color(pattern.pale))
        for layer in 0..<5 {
            let top = size.height * (0.36 + CGFloat(layer) * 0.14), tall = size.height * .random(in: 0.05...0.1, using: &dice)
            let shift = Double.random(in: 0...(2 * .pi), using: &dice), wide = Double.random(in: 1.1...2.2, using: &dice)
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height))
            for step in 0...40 {
                let x = Double(step) / 40
                path.addLine(to: CGPoint(x: size.width * x, y: top - tall * sin(shift + x * wide * .pi)))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()
            context.fill(path, with: .color(land[1 + layer % 3]))
        }
    }

    /// Slanted bands of uneven widths.
    private func stripes(_ context: GraphicsContext, _ size: CGSize, _ dice: inout Dice) {
        var tilted = context
        tilted.translateBy(x: size.width / 2, y: size.height / 2)
        tilted.rotate(by: .degrees([-1, 1].randomElement(using: &dice)! * .random(in: 20...60, using: &dice)))
        var y = -size.height, i = 0
        while y < size.height {
            let thick = size.width * .random(in: 0.07...0.34, using: &dice)
            tilted.fill(Path(CGRect(x: -size.height, y: y, width: size.height * 2, height: thick + 0.5)), with: .color(colors[i % colors.count]))
            y += thick
            i += 1
        }
    }
}
