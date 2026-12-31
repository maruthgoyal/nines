import CoreGraphics
import Foundation

/// The same key gives the same numbers on every launch. (Swift's own Hasher doesn't.)
struct SeededRandom {
    private var state: UInt32

    init(_ key: String) { state = key.utf8.reduce(0) { $0 &* 31 &+ UInt32($1) } }

    /// 0 up to 1.
    mutating func next() -> Double {
        state &+= 0x6D2B_79F5
        var t = state
        t = (t ^ (t >> 15)) &* (t | 1)
        t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
        return Double(t ^ (t >> 14)) / 4_294_967_296
    }
    mutating func jitter(_ most: Double) -> Double { (next() * 2 - 1) * most }
}

/// Corners in order, clockwise with y pointing down.
struct PieceOutline: Equatable {
    var points: [CGPoint]

    var bounds: CGRect {
        let x = points.map(\.x), y = points.map(\.y)
        guard let l = x.min(), let r = x.max(), let t = y.min(), let b = y.max() else { return .zero }
        return CGRect(x: l, y: t, width: r - l, height: b - t)
    }
    var area: CGFloat {
        points.indices.reduce(0) { let a = points[$1], b = points[($1 + 1) % points.count]; return $0 + a.x * b.y - b.x * a.y } / 2
    }

    func scaled(to size: CGSize) -> PieceOutline { PieceOutline(points: points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }) }
    func moved(x: CGFloat, y: CGFloat) -> PieceOutline { PieceOutline(points: points.map { CGPoint(x: $0.x + x, y: $0.y + y) }) }

    /// Where the X of a piece that doesn't count goes: in the middle, and on bigger pieces near the top,
    /// clear of the slanted edge, since they carry words at the bottom.
    func knot(_ side: CGFloat) -> CGRect {
        let b = bounds, size = min(44, side * 0.25)
        guard side > 60 else { return CGRect(x: b.midX - size / 2, y: b.midY - size / 2, width: size, height: size) }
        let edge = stride(from: b.midX - size / 2, through: b.midX + size / 2, by: size / 8).compactMap { x -> CGFloat? in
            zip(points, points.dropFirst() + points.prefix(1)).compactMap { a, b in
                (a.x <= x) == (b.x <= x) ? nil : a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x)
            }.min()
        }.max() ?? b.minY
        return CGRect(x: b.midX - size / 2, y: max(b.minY + b.height * 0.25 - size / 2, edge + 10), width: size, height: size)
    }

    /// Moves every side inward by the same distance.
    func inset(_ d: CGFloat) -> PieceOutline {
        // Corners that repeat or sit on a straight side have no direction of their own.
        let p = points.enumerated().filter { i, a in
            let b = points[(i + 1) % points.count]
            return hypot(b.x - a.x, b.y - a.y) > 0.0001
        }.map(\.element)
        guard d != 0, p.count > 2 else { return self }
        return PieceOutline(points: p.indices.map { i in
            let a = p[(i + p.count - 1) % p.count], b = p[i], c = p[(i + 1) % p.count]
            func normal(_ u: CGPoint, _ v: CGPoint) -> CGPoint {
                let l = hypot(v.x - u.x, v.y - u.y)
                return CGPoint(x: -(v.y - u.y) / l, y: (v.x - u.x) / l)
            }
            let m = normal(a, b), n = normal(b, c)
            // Offset along the bisector; the divisor keeps both sides exactly d away.
            let k = d / max(1 + m.x * n.x + m.y * n.y, 0.25)
            return CGPoint(x: b.x + (m.x + n.x) * k, y: b.y + (m.y + n.y) * k)
        })
    }
}

/// A day cut into pieces: one per promise, with seams slightly off true.
enum DayBlock {
    /// Piece shapes in a unit square, biggest first where the layout has one.
    static func pieces(_ count: Int, key: String) -> [PieceOutline] {
        guard count > 0 else { return [] }
        return count < 10 ? grid(cells[count - 1], key) : rows(count, key)
    }

    private typealias Cell = (x: Int, y: Int, w: Int, h: Int)
    private static let cells: [[Cell]] = [
        [(0, 0, 3, 3)],
        [(0, 0, 3, 2), (0, 2, 3, 1)],
        [(0, 0, 2, 2), (2, 0, 1, 2), (0, 2, 3, 1)],
        [(0, 0, 2, 2), (2, 0, 1, 2), (0, 2, 1, 1), (1, 2, 2, 1)],
        [(0, 0, 2, 2), (2, 0, 1, 1), (2, 1, 1, 1), (0, 2, 2, 1), (2, 2, 1, 1)],
        [(0, 0, 2, 2), (2, 0, 1, 1), (2, 1, 1, 1), (0, 2, 1, 1), (1, 2, 1, 1), (2, 2, 1, 1)],
        [(0, 0, 2, 1), (2, 0, 1, 1), (0, 1, 1, 1), (1, 1, 1, 1), (2, 1, 1, 1), (0, 2, 2, 1), (2, 2, 1, 1)],
        [(0, 0, 2, 1), (2, 0, 1, 1), (0, 1, 1, 1), (1, 1, 1, 1), (2, 1, 1, 1), (0, 2, 1, 1), (1, 2, 1, 1), (2, 2, 1, 1)],
        (0..<9).map { ($0 % 3, $0 / 3, 1, 1) },
    ]

    private static func grid(_ cells: [Cell], _ key: String) -> [PieceOutline] {
        var r = SeededRandom(key)
        // Corners on the rim slide along it and never leave it.
        let node = (0...3).map { y in (0...3).map { x -> CGPoint in
            let dx = r.jitter(0.03), dy = r.jitter(0.03)
            return CGPoint(x: Double(x) / 3 + (x % 3 == 0 ? 0 : dx), y: Double(y) / 3 + (y % 3 == 0 ? 0 : dy))
        } }
        return cells.map { c in
            let top = (c.x..<c.x + c.w).map { node[c.y][$0] }
            let right = (c.y..<c.y + c.h).map { node[$0][c.x + c.w] }
            let bottom = (c.x + 1...c.x + c.w).reversed().map { node[c.y + c.h][$0] }
            let left = (c.y + 1...c.y + c.h).reversed().map { node[$0][c.x] }
            return PieceOutline(points: top + right + bottom + left)
        }
    }

    /// Ten or more: rows of pieces, with the extras at the bottom.
    private static func rows(_ count: Int, _ key: String) -> [PieceOutline] {
        var r = SeededRandom(key)
        let n = Int(Double(count).squareRoot().rounded(.up)), extra = count % n
        let columns = (0..<n).map { count / n + ($0 >= n - extra ? 1 : 0) }
        // Each seam between rows has a corner wherever either row is cut.
        let seams: [[(at: Double, point: CGPoint)]] = (0...n).map { s in
            let cuts = Set([s - 1, s].filter(columns.indices.contains).flatMap { row in (0...columns[row]).map { Double($0) / Double(columns[row]) } }).sorted()
            let gap = zip(cuts, cuts.dropFirst()).map { $1 - $0 }.min() ?? 1
            let dx = min(0.03, gap * 0.35), dy = min(0.03, 0.3 / Double(n))
            return cuts.map { c in
                let x = r.jitter(dx), y = r.jitter(dy)
                return (c, CGPoint(x: c + (c == 0 || c == 1 ? 0 : x), y: Double(s) / Double(n) + (s == 0 || s == n ? 0 : y)))
            }
        }
        return columns.enumerated().flatMap { row, k in
            (0..<k).map { i in
                let from = Double(i) / Double(k), to = Double(i + 1) / Double(k)
                func along(_ s: Int) -> [CGPoint] { seams[s].filter { $0.at >= from && $0.at <= to }.map(\.point) }
                return PieceOutline(points: along(row) + along(row + 1).reversed())
            }
        }
    }
}

/// A workout as a log cabin block: a centre, then one strip after another around it.
struct LogCabin: Equatable {
    struct Patch: Equatable, Identifiable {
        enum State: Int { case done, missed, pending, now }
        var id: String
        var cloth: Cloth
        var state: State
    }
    struct Piece: Equatable, Identifiable {
        var id: String { patch.id }
        let patch: Patch
        /// In a unit square.
        let frame: CGRect
    }

    /// Bands in the middle, usually the warm-up.
    var centre: [Patch]
    /// Each strip is one patch, or several sharing its length.
    var strips: [[Patch]]

    var pieces: [Piece] {
        let (middle, sides) = Self.frames(strips.count)
        var out = Self.split(middle, centre, along: .vertical)
        for (s, f) in zip(strips, sides) { out += Self.split(f, s, along: f.width >= f.height ? .horizontal : .vertical) }
        return out
    }

    /// Top, right, bottom, left, each as long as the side it's sewn to.
    static func frames(_ strips: Int) -> (centre: CGRect, strips: [CGRect]) {
        let middle = CGRect(x: 0, y: 0, width: 1.7, height: 1.7)
        var all = middle, out: [CGRect] = []
        for i in 0..<strips {
            let s: CGRect = switch i % 4 {
            case 0: CGRect(x: all.minX, y: all.minY - 1, width: all.width, height: 1)
            case 1: CGRect(x: all.maxX, y: all.minY, width: 1, height: all.height)
            case 2: CGRect(x: all.minX, y: all.maxY, width: all.width, height: 1)
            default: CGRect(x: all.minX - 1, y: all.minY, width: 1, height: all.height)
            }
            out.append(s)
            all = all.union(s)
        }
        func fit(_ r: CGRect) -> CGRect {
            CGRect(x: (r.minX - all.minX) / all.width, y: (r.minY - all.minY) / all.height, width: r.width / all.width, height: r.height / all.height)
        }
        return (fit(middle), out.map(fit))
    }

    private enum Direction { case horizontal, vertical }
    private static func split(_ r: CGRect, _ patches: [Patch], along d: Direction) -> [Piece] {
        let n = CGFloat(max(patches.count, 1))
        return patches.enumerated().map { i, p in
            let i = CGFloat(i)
            return Piece(patch: p, frame: d == .horizontal
                ? CGRect(x: r.minX + r.width * i / n, y: r.minY, width: r.width / n, height: r.height)
                : CGRect(x: r.minX, y: r.minY + r.height * i / n, width: r.width, height: r.height / n))
        }
    }
}

/// Small enough to travel in a Live Activity update: "t0,m2|c1" and so on.
extension LogCabin: Codable, Hashable {
    private static func letter(_ c: Cloth) -> String { String(UnicodeScalar(97 + UInt8(Cloth.allCases.firstIndex(of: c)!))) }

    var code: String {
        ([centre] + strips).map { $0.map { Self.letter($0.cloth) + String($0.state.rawValue) }.joined() }.joined(separator: "|")
    }
    init(code: String) {
        var n = 0
        let groups = code.split(separator: "|", omittingEmptySubsequences: false).map { g -> [Patch] in
            let c = Array(g.utf8)
            return stride(from: 0, to: c.count - 1, by: 2).compactMap { i in
                let k = Int(c[i]) - 97
                guard Cloth.allCases.indices.contains(k), let s = Patch.State(rawValue: Int(c[i + 1]) - 48) else { return nil }
                n += 1
                return Patch(id: "\(n)", cloth: Cloth.allCases[k], state: s)
            }
        }
        centre = groups.first ?? []
        strips = Array(groups.dropFirst())
    }
    init(from d: Decoder) throws { self.init(code: try d.singleValueContainer().decode(String.self)) }
    func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(code) }
    func hash(into h: inout Hasher) { h.combine(code) }
}
