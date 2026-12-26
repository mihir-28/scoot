import SwiftUI

/// Fills from the bottom like water poured into a glass. It rises smoothly between updates, and
/// sloshes more when the copy surges ahead.
struct Liquid: View {
    let progress: Double
    @State private var water = Water()
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if still {
            LiquidPicture(level: progress, slosh: 0, time: 0).animation(.smooth, value: progress)
        } else {
            TimelineView(.animation) { moment in
                let now = moment.date.timeIntervalSinceReferenceDate
                let (level, slosh) = water.flow(to: progress, at: now)
                LiquidPicture(level: level, slosh: slosh, time: now)
            }
        }
    }

    /// Where the surface is, and how lively.
    final class Water {
        private(set) var level = 0.0
        private var speed = 0.0, slosh = 0.35, last: Double?

        func flow(to target: Double, at now: Double) -> (level: Double, slosh: Double) {
            // After a pause, carry on from here rather than leaping.
            let passed = min(now - (last ?? now), 0.05)
            last = now
            guard passed > 0 else { return (level, slosh) }
            // A spring with no bounce, so the level never overshoots and slides back.
            let stiffness = 14.0
            speed += (stiffness * (target - level) - 2 * stiffness.squareRoot() * speed) * passed
            level = min(1, max(0, level + speed * passed))
            let lively = min(1, 0.35 + abs(speed) * 2.2)
            slosh += (lively - slosh) * min(1, passed * (lively > slosh ? 5 : 0.9))
            return (level, slosh)
        }
    }
}

/// One moment of it.
struct LiquidPicture: View {
    let level: Double, slosh: Double, time: Double

    var body: some View {
        Canvas { context, size in
            guard level > 0.001 else { return }
            let small = size.width < 60, top = size.height * (1 - level)
            // Waves flatten out at the very bottom and top, so empty is empty and full is full.
            let room = min(1, min(level, 1 - level) * 12)
            let swell = size.width * (small ? 0.07 : 0.045) * (0.45 + slosh) * room

            func surface(_ x: Double, _ way: Double) -> Double {
                top + swell * (sin(x * 1.5 * .pi + time * 1.9 * way) * 0.7 + sin(x * 3.4 * .pi - time * 2.7 * way + 1) * 0.3)
            }
            func body(_ way: Double, _ lift: Double) -> Path {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for step in 0...48 {
                    let x = Double(step) / 48
                    path.addLine(to: CGPoint(x: x * size.width, y: surface(x, way) - lift))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                return path
            }

            // A second wave behind, rolling the other way.
            context.fill(body(-1, swell * 0.7), with: .color(.accentColor.mix(with: .white, by: 0.45).opacity(0.55)))
            let front = body(1, 0)
            context.fill(front, with: .linearGradient(
                Gradient(stops: [.init(color: .accentColor.mix(with: .white, by: 0.32), location: 0), .init(color: .accentColor, location: 0.35),
                                 .init(color: .accentColor.mix(with: .black, by: 0.3), location: 1)]),
                startPoint: CGPoint(x: 0, y: top - swell), endPoint: CGPoint(x: 0, y: max(size.height, top + size.width))))
            guard !small else { return }

            var water = context
            water.clip(to: front)
            // Light catching the surface.
            var edge = Path()
            for step in 0...48 {
                let x = Double(step) / 48, point = CGPoint(x: x * size.width, y: surface(x, 1) + 1.2)
                if step == 0 { edge.move(to: point) } else { edge.addLine(to: point) }
            }
            water.stroke(edge, with: .color(.white.opacity(0.5 * room)), lineWidth: 2.4)
            // Bubbles, each with its own path, size and pace.
            for i in 0..<9 {
                let own = Double(i) * 0.6180339887, spot = own.truncatingRemainder(dividingBy: 1)
                let rise = (time * (0.09 + spot * 0.08) + own * 3).truncatingRemainder(dividingBy: 1)
                let depth = size.height - top, y = size.height - rise * depth
                let x = size.width * (0.08 + 0.84 * (own * 2.7).truncatingRemainder(dividingBy: 1)) + sin(time * 1.6 + own * 9) * size.width * 0.02
                let r = size.width * (0.008 + 0.014 * spot) * (0.6 + 0.4 * rise)
                let clear = min(1, rise * 6) * min(1, (1 - rise) * 5) * min(1, depth / (size.width * 0.5))
                let bubble = Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                water.fill(bubble, with: .color(.white.opacity(0.16 * clear)))
                water.stroke(bubble, with: .color(.white.opacity(0.42 * clear)), lineWidth: 0.9)
            }
        }
    }
}
