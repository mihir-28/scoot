import Foundation

/// The ways the storage map can be drawn.
nonisolated enum MapStyle: String, CaseIterable, Sendable {
    case blocks = "Blocks", bubbles = "Bubbles", rings = "Rings", bars = "Bars"
    var symbol: String {
        switch self {
        case .blocks: "square.split.2x2"
        case .bubbles: "circle.grid.2x2"
        case .rings: "chart.pie"
        case .bars: "chart.bar.xaxis"
        }
    }
}

/// Works out where everything on the storage map goes, as big as the sizes it stands for.
nonisolated enum Treemap {
    /// One block: an item, or everything too small to have its own.
    struct Share: Identifiable, Equatable {
        let item: Item?, size: Int, count: Int
        /// Its place in the order, so neighbours can look different.
        var rank = 0
        var id: Int { item?.id ?? -1 }
    }

    /// The biggest first. What would be too small to see or click is added up in one last block.
    static func shares(_ items: [Item], sizes: [Int: Int], most: Int = 40) -> [Share] {
        let all = items.compactMap { item -> Share? in
            guard let size = item.folder ? sizes[item.id] : item.size, size > 0 else { return nil }
            return Share(item: item, size: size, count: 1)
        }
        .sorted { ($0.size, $1.item!.name) > ($1.size, $0.item!.name) }
        let total = all.reduce(0) { $0 + $1.size }
        let big = all.prefix(most).prefix { Double($0.size) >= Double(total) * 0.004 }
        let rest = all.dropFirst(big.count)
        // One small item may as well be itself.
        let shown = rest.count > 1 ? big + [Share(item: nil, size: rest.reduce(0) { $0 + $1.size }, count: rest.count)] : all
        return shown.enumerated().map { Share(item: $1.item, size: $1.size, count: $1.count, rank: $0) }
    }

    /// Blocks in the order given, kept as close to squares as they go.
    static func layout(_ sizes: [Double], in whole: CGRect) -> [CGRect] {
        let total = sizes.reduce(0, +)
        guard total > 0, whole.width > 0, whole.height > 0 else { return sizes.map { _ in .zero } }
        let scale = whole.width * whole.height / total
        var left = whole, blocks: [CGRect] = []
        while blocks.count < sizes.count {
            let side = min(left.width, left.height)
            var row: [Double] = [], sum = 0.0, worst = Double.infinity
            // Add to the row for as long as its blocks get squarer.
            for size in sizes[blocks.count...] {
                let area = size * scale, now = sum + area
                let all = row + [area]
                let ratio = max(side * side * all.max()! / (now * now), now * now / (side * side * all.min()!))
                if !row.isEmpty, ratio > worst { break }
                (row, sum, worst) = (all, now, ratio)
            }
            let depth = side > 0 ? sum / side : 0, across = left.width < left.height
            var at = across ? left.minX : left.minY
            for area in row {
                let length = depth > 0 ? area / depth : 0
                blocks.append(across ? CGRect(x: at, y: left.minY, width: length, height: depth)
                                     : CGRect(x: left.minX, y: at, width: depth, height: length))
                at += length
            }
            if across { left = CGRect(x: left.minX, y: left.minY + depth, width: left.width, height: max(0, left.height - depth)) }
            else { left = CGRect(x: left.minX + depth, y: left.minY, width: max(0, left.width - depth), height: left.height) }
        }
        return blocks
    }
    /// Circles in the order given, each as close to the middle as it fits without touching another.
    static func bubbles(_ sizes: [Double], in whole: CGRect) -> [CGRect] {
        guard sizes.contains(where: { $0 > 0 }), whole.width > 0, whole.height > 0 else { return sizes.map { _ in .zero } }
        let wide = whole.width / whole.height
        var placed: [(x: Double, y: Double, r: Double)] = []
        for size in sizes {
            // The middle of what's there so far, where bigger ones count for more.
            let weight = placed.reduce(0) { $0 + $1.r * $1.r }
            let (cx, cy) = weight > 0 ? (placed.reduce(0) { $0 + $1.x * $1.r * $1.r } / weight, placed.reduce(0) { $0 + $1.y * $1.r * $1.r } / weight) : (0, 0)
            let r = max(size, 0).squareRoot()
            guard let first = placed.first else { placed.append((0, 0, r)); continue }
            var best: (x: Double, y: Double, r: Double)?, nearest = Double.infinity
            func consider(_ x: Double, _ y: Double) {
                // Filling the width of the window matters more the wider it is.
                let distance = (x - cx) * (x - cx) / wide + (y - cy) * (y - cy) * wide
                guard distance < nearest, placed.allSatisfy({ hypot($0.x - x, $0.y - y) >= $0.r + r - 1e-6 * first.r }) else { return }
                (nearest, best) = (distance, (x, y, r))
            }
            if placed.count == 1 { consider(first.r + r, 0) }
            // The best places are those that touch two others.
            for i in placed.indices {
                for j in placed.indices where j > i {
                    let (p, q) = (placed[i], placed[j]), d = hypot(q.x - p.x, q.y - p.y), a = p.r + r, b = q.r + r
                    guard d > 0, d <= a + b else { continue }
                    let along = (a * a - b * b + d * d) / (2 * d), off = max(0, a * a - along * along).squareRoot()
                    let (ux, uy) = ((q.x - p.x) / d, (q.y - p.y) / d)
                    consider(p.x + ux * along - uy * off, p.y + uy * along + ux * off)
                    consider(p.x + ux * along + uy * off, p.y + uy * along - ux * off)
                }
            }
            placed.append(best ?? (placed.map { $0.x + $0.r }.max()! + r, 0, r))
        }
        let left = placed.map { $0.x - $0.r }.min()!, right = placed.map { $0.x + $0.r }.max()!
        let top = placed.map { $0.y - $0.r }.min()!, bottom = placed.map { $0.y + $0.r }.max()!
        let scale = min(whole.width / (right - left), whole.height / (bottom - top))
        return placed.map { c in
            CGRect(x: whole.midX + (c.x - c.r - (left + right) / 2) * scale, y: whole.midY + (c.y - c.r - (top + bottom) / 2) * scale,
                   width: 2 * c.r * scale, height: 2 * c.r * scale)
        }
    }

    /// Where each one starts and ends, as parts of a full turn.
    static func turns(_ sizes: [Double], from start: Double = 0, to end: Double = 1) -> [ClosedRange<Double>] {
        let total = sizes.reduce(0, +)
        var at = start
        return sizes.map { size in
            let next = total > 0 ? min(end, at + (end - start) * size / total) : at
            defer { at = next }
            return at...next
        }
    }
}
