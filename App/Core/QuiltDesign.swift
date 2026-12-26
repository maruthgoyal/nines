import CoreGraphics
import Foundation

/// The quilts that days are sewn into, each after a real one or a real tradition from the mood board. Every piece is one day,
/// so a week is seven bars and a year has 365 patches.
struct QuiltDesign: Equatable {
    struct Piece: Equatable {
        /// Four corners in a unit square, clockwise. A triangle repeats its last one.
        var points: [CGPoint]
        /// Pieces with the same number like to share a cloth. Even ones take a dark cloth and odd ones a light one, which is what makes a pattern show.
        var group: Int
    }
    /// Cloth that isn't a day, such as a border.
    struct Trim: Equatable {
        /// Nil is plain light cotton.
        var points: [CGPoint], cloth: Cloth?
        /// Pieces lie over it, so only bits of it show.
        var isUnder = false
    }
    var name: String
    /// Whose it's after.
    var after: String
    var story: QuiltStory { .all[name]! }
    /// In the order they're sewn.
    var pieces: [Piece] = []
    /// Drawn under the pieces.
    var trim: [Trim] = []
    /// Too many small pieces to give each day its own cloth: a block or a ring keeps to one, or the pattern would be lost.
    var isFine = false
    /// Rings that run from the darkest cloth to the lightest and back.
    var isShaded = false
    /// Patches laid over each other and held with rows of running stitch.
    var isMended = false

    private static let lancaster = "After Amish quilts from Lancaster County, Pennsylvania", bend = "After the quilters of Gee's Bend, Alabama", tradition = "A traditional quilt pattern"

    // MARK: The first weeks

    /// Seven bars in a wide border.
    static let bars: QuiltDesign = {
        let b = 0.13
        var out = QuiltDesign(name: "Bars", after: lancaster, trim: border(b, .crimson, corners: .plum))
        for (i, x) in cuts([1, 0.8, 1.15, 0.9, 1.1, 0.85, 1.2], from: b, to: 1 - b).enumerated() { out.add(rect(x.0, b, x.1, 1 - b), i) }
        return out.cut(0.007)
    }()

    /// A centre and thirteen strips around it.
    static let housetop: QuiltDesign = {
        let widths = [0.1, 0.09, 0.1, 0.12, 0.11, 0.13, 0.1, 0.125, 0.13, 0.115, 0.14, 0.13, 0.12], groups = [0, 2, 3, 0, 1, 0, 2, 1, 0, 3, 2, 0, 1]
        var out = QuiltDesign(name: "Housetop", after: bend)
        let c = cabin(in: (0, 0, 1, 1), strips: 13, first: 0) { widths[$0] }
        out.add(c.centre, 1)
        for (s, g) in zip(c.strips, groups) { out.add(s, g) }
        return out.cut(0.01)
    }()

    // MARK: A new one each month, thirty pieces each

    static let months: [QuiltDesign] = [myWay, bricklayer, geese, boro, squares, lightning, coins, halfCabin, pyramids]

    /// Columns cut by eye.
    private static let myWay: QuiltDesign = {
        let columns: [[Double]] = [[1.3, 0.9, 1.2, 0.7, 1], [1, 1.5, 0.8, 1.3], [0.7, 1, 0.8, 1.2, 0.7, 0.9], [1.2, 0.7, 1, 1.3, 0.8], [0.8, 0.7, 1.3, 0.6, 1, 0.8], [0.6, 1.4, 1, 1.3]]
        let groups = [[0, 2, 1, 0, 4], [2, 0, 2, 3], [0, 1, 2, 0, 3, 2], [1, 0, 4, 2, 1], [3, 2, 0, 1, 2, 0], [0, 3, 2, 0]]
        var out = QuiltDesign(name: "My way", after: bend)
        // Each line between two columns leans as one, so the columns meet all the way down.
        let lean = [0, 0.012, -0.014, 0.016, -0.01, 0.013, 0], tilt = [0.016, -0.02, 0.014, -0.012, 0.02, -0.015]
        for (c, x) in cuts([1.1, 0.85, 1.05, 0.8, 1, 1.15], from: 0, to: 1).enumerated() {
            for (k, y) in cuts(columns[c], from: 0, to: 1).enumerated() {
                out.add(leaning(x, (lean[c], lean[c + 1]), y, (k == 0 ? 0 : tilt[(c + k) % 6], k == columns[c].count - 1 ? 0 : tilt[(c + k + 1) % 6])), groups[c][k])
            }
        }
        return out
    }()

    /// Dark steps above and below, light ones on either side.
    private static let bricklayer: QuiltDesign = {
        let t = 0.062, inner = 7 * t
        var out = QuiltDesign(name: "Bricklayer", after: bend)
        out.add(rect(inner, inner, 1 - inner, 0.5), 1)
        out.add(rect(inner, 0.5, 1 - inner, 1 - inner), 1)
        for k in (0..<7).reversed() {
            let a = Double(k) * t, b = a + t, g = k % 2 * 2
            out.add(rect(a, a, 1 - a, b), g)
            out.add(rect(a, 1 - b, 1 - a, 1 - a), g)
            out.add(rect(a, b, b, 1 - b), g + 1)
            out.add(rect(1 - b, b, 1 - a, 1 - b), g + 1)
        }
        return out.cut(0.008)
    }()

    /// Up, down and up again, between crimson strips.
    private static let geese: QuiltDesign = {
        let strip = 0.07, w = 0.24, h = 0.1
        var out = QuiltDesign(name: "Flying geese", after: tradition)
        for i in 0..<4 { let x = Double(i) * (w + strip); out.trim.append(.init(points: rect(x, 0, x + strip, 1), cloth: .crimson)) }
        for c in 0..<3 {
            for k in 0..<10 {
                let y = Double(c == 1 ? k : 9 - k) * h
                func p(_ a: Double, _ b: Double) -> CGPoint { CGPoint(x: strip + Double(c) * (w + strip) + a * w, y: y + b * h) }
                if c == 1 {
                    out.add(triangle(p(0, 0), p(1, 0), p(0.5, 1)), [3, 1, 5, 0][k % 4])
                    out.trim += [triangle(p(0, 0), p(0.5, 1), p(0, 1)), triangle(p(1, 0), p(1, 1), p(0.5, 1))].map { .init(points: $0, cloth: .plum) }
                } else {
                    out.add(triangle(p(0.5, 0), p(1, 1), p(0, 1)), [1, 3, 0, 5][k % 4])
                    out.trim += [triangle(p(0, 0), p(0.5, 0), p(0, 1)), triangle(p(0.5, 0), p(1, 0), p(1, 1))].map { .init(points: $0, cloth: .plum) }
                }
            }
        }
        return out.cut(0.004)
    }()

    /// Mends over mends.
    private static let boro: QuiltDesign = {
        var out = QuiltDesign(name: "Boro", after: "After Japan's mended cloth", trim: [.init(points: rect(0, 0, 1, 1), cloth: .navy)], isMended: true)
        var seed = 11
        func random() -> Double { seed = seed * 16807 % 2_147_483_647; return Double(seed) / 2_147_483_647 }
        // Sewn here and there, the way things wear out.
        for (i, n) in (0..<30).sorted(by: { $0 * 17 % 31 < $1 * 17 % 31 }).enumerated() {
            let x = (Double(n % 5) + 0.5) / 5 + (random() - 0.5) * 0.05, y = (Double(n / 5) + 0.5) / 6 + (random() - 0.5) * 0.05, w = 0.115 + random() * 0.055, h = 0.09 + random() * 0.05
            func corner(_ a: Double, _ b: Double) -> CGPoint {
                let dx = (random() - 0.5) * 0.022, dy = (random() - 0.5) * 0.022
                // The outer ones reach the edge, or the backing shows there.
                func edge(_ v: Double) -> Double { v < 0.04 ? 0 : v > 0.96 ? 1 : v }
                return CGPoint(x: edge(x + a * w + dx), y: edge(y + b * h + dy))
            }
            out.add([corner(-1, -1), corner(1, -1), corner(1, 1), corner(-1, 1)], [0, 2, 0, 1, 2, 0, 4, 3][i % 8])
        }
        return out
    }()

    /// Each square stands on the corners of the one inside it.
    private static let squares: QuiltDesign = {
        var out = QuiltDesign(name: "Square in a square", after: tradition), c = rect(0, 0, 1, 1), rings: [[Piece]] = []
        for k in 0..<7 {
            let m = (0..<4).map { CGPoint(x: (c[$0].x + c[($0 + 1) % 4].x) / 2, y: (c[$0].y + c[($0 + 1) % 4].y) / 2) }
            rings.append((0..<4).map { Piece(points: triangle(c[$0], m[$0], m[($0 + 3) % 4]), group: [0, 1, 2, 1, 0, 3, 2][k]) })
            c = m
        }
        out.add(triangle(c[0], c[1], c[2]), 1)
        out.add(triangle(c[0], c[2], c[3]), 1)
        out.pieces += rings.reversed().joined()
        return out.cut(0.004)
    }()

    private static let lightning: QuiltDesign = {
        var out = QuiltDesign(name: "Streak of lightning", after: tradition)
        func y(_ row: Int, _ x: Int) -> Double { row == 0 ? 0 : row == 5 ? 1 : Double(row) * 0.2 + (x % 2 == 1 ? 0.068 : -0.068) }
        for r in (0..<5).reversed() {
            for i in 0..<6 {
                let a = Double(i) / 6, b = Double(i + 1) / 6
                out.add([CGPoint(x: a, y: y(r, i)), CGPoint(x: b, y: y(r, i + 1)), CGPoint(x: b, y: y(r + 1, i + 1)), CGPoint(x: a, y: y(r + 1, i))], [0, 1, 2, 3, 0][r])
            }
        }
        return out.cut(0.004)
    }()

    /// Three stacks of scraps.
    private static let coins: QuiltDesign = {
        let strip = 0.055, w = (1 - 4 * strip) / 3
        var out = QuiltDesign(name: "Coins", after: tradition)
        let lean = [0, 0.006, -0.007, 0.008, -0.006, 0.007, -0.008, 0], tilt = [0.009, -0.007, 0.004, -0.01, 0.006]
        for i in 0..<4 { let x = Double(i) * (w + strip); out.trim.append(.init(points: leaning((x, x + strip), (lean[2 * i], lean[2 * i + 1]), (0, 1), (0, 0)), cloth: .plum)) }
        for c in 0..<3 {
            let x = strip + Double(c) * (w + strip), stack = cuts((0..<10).map { 0.7 + Double(($0 * 7 + c * 5) % 9) / 10 }, from: 0, to: 1)
            for (i, y) in stack.enumerated().reversed() {
                out.add(leaning((x, x + w), (lean[2 * c + 1], lean[2 * c + 2]), y, (i == 0 ? 0 : tilt[(c + i) % 5], i == 9 ? 0 : tilt[(c + i + 1) % 5])), [0, 3, 2, 1, 4, 5, 0, 1, 2, 3][(i + c * 3) % 10])
            }
        }
        return out
    }()

    /// Grows out of one corner.
    private static let halfCabin: QuiltDesign = {
        let t = 0.058, inner = 1 - 14 * t
        var out = QuiltDesign(name: "Half log cabin", after: bend)
        out.add(rect(0, 0, inner, inner / 2), 1)
        out.add(rect(0, inner / 2, inner, inner), 1)
        for k in 0..<14 {
            let a = inner + Double(k) * t
            out.add(rect(0, a, a, a + t), k / 2 % 2 * 2 + 1)
            out.add(rect(a, 0, a + t, a + t), k / 2 % 2 * 2)
        }
        return out.cut(0.008)
    }()

    private static let pyramids: QuiltDesign = {
        let w = 1.0 / 7, h = 0.2
        var out = QuiltDesign(name: "Thousand pyramids", after: tradition)
        func p(_ x: Int, _ y: Int) -> CGPoint { CGPoint(x: Double(x) * w, y: Double(y) * h) }
        for r in (0..<5).reversed() {
            for i in 0..<6 {
                let stands = (i + r) % 2 == 0, other = (r + i / 2) % 2 * 2
                out.add(stands ? triangle(p(i + 1, r), p(i + 2, r + 1), p(i, r + 1)) : triangle(p(i, r), p(i + 2, r), p(i + 1, r + 1)), stands ? other : other + 1)
            }
            // Half a pyramid at either end.
            let left = r % 2 == 0 ? triangle(p(0, r), p(1, r), p(0, r + 1)) : triangle(p(0, r), p(1, r + 1), p(0, r + 1))
            let right = r % 2 == 0 ? triangle(p(7, r), p(7, r + 1), p(6, r + 1)) : triangle(p(6, r), p(7, r), p(7, r + 1))
            out.trim += [left, right].map { .init(points: $0, cloth: .plum) }
        }
        return out.cut(0.004)
    }()

    // MARK: The big ones

    /// Eighteen blocks on point, five days in each, held by crimson strips.
    static let ninePatch: QuiltDesign = {
        let b = 0.125, gap = 0.02, u = 0.035
        var out = QuiltDesign(name: "Nine patch", after: "After a quilt by Rebecca Davis, about 1846", isFine: true)
        func bit(_ p: [CGPoint], _ c: Cloth?) { out.trim.append(.init(points: p, cloth: c)) }
        out.trim.append(.init(points: rect(0, b, 1, 1 - b), cloth: .crimson, isUnder: true))
        for y in [0, 1 - b] {
            bit(rect(b, y, 1 - b, y + b), .plum)
            for x in [0, 1 - b] { bit(rect(x, y, x + b, y + b), .teal) }
        }
        let d = b - gap
        for i in 0...4 {
            let x = Double(i) * 0.25, l = i == 0 ? 0 : x - d, r = i == 4 ? 1 : x + d
            bit(triangle(CGPoint(x: l, y: b), CGPoint(x: r, y: b), CGPoint(x: x, y: b + d)), .plum)
            bit(triangle(CGPoint(x: r, y: 1 - b), CGPoint(x: l, y: 1 - b), CGPoint(x: x, y: 1 - b - d)), .plum)
        }
        for y in [0.375, 0.625] {
            bit(triangle(CGPoint(x: 0, y: y - d), CGPoint(x: d, y: y), CGPoint(x: 0, y: y + d)), .plum)
            bit(triangle(CGPoint(x: 1, y: y - d), CGPoint(x: 1, y: y + d), CGPoint(x: 1 - d, y: y)), .plum)
        }
        var block = 0
        for r in (0..<5).reversed() {
            for i in 0..<(r % 2 == 0 ? 4 : 3) {
                let x = (Double(i) + (r % 2 == 0 ? 0.5 : 1)) * 0.25, y = 0.25 + Double(r) * 0.125
                for m in -1...1 {
                    for n in -1...1 {
                        let p = diamond(x + Double(n - m) * u, y + Double(n + m) * u, u)
                        if (m + n) % 2 == 0 { out.add(p, block) } else { bit(p, nil) }
                    }
                }
                block += 1
            }
        }
        return out
    }()

    /// Nine blocks of twenty strips. Dark cloths on two sides of each and light ones on the others, turned about from block to block.
    static let logCabin: QuiltDesign = {
        let side = 1.0 / 3, gap = 0.0025
        var out = QuiltDesign(name: "Log cabin", after: "After an American quilt, about 1865", isFine: true)
        for r in (0..<3).reversed() {
            for c in 0..<3 {
                let x = Double(c) * side, y = Double(r) * side
                let block = cabin(in: (x + gap, y + gap, x + side - gap, y + side - gap), strips: 20, first: (r + c) % 2 * 2) { _ in 0.0285 }
                out.trim.append(.init(points: block.centre, cloth: .crimson))
                for (i, s) in block.strips.enumerated() { out.add(s, i % 4 < 2 ? i / 4 * 2 : (i / 4 + r) * 2 + 1) }
            }
        }
        return out.cut(0.0012)
    }()

    /// One patch in the middle and thirteen rings around it, which comes to exactly 365.
    static let sunshine: QuiltDesign = {
        let b = 0.1, q = (1 - 2 * b) / 28
        var out = QuiltDesign(name: "Sunshine and shadow", after: lancaster, trim: border(b, .teal, corners: .crimson) + [.init(points: rect(b, b, 1 - b, 1 - b), cloth: .plum, isUnder: true)], isFine: true, isShaded: true)
        for k in 0...13 {
            var ring: [(x: Int, y: Int)] = (-k...k).flatMap { x -> [(x: Int, y: Int)] in k == abs(x) ? [(x: x, y: 0)] : [(x: x, y: k - abs(x)), (x: x, y: abs(x) - k)] }
            ring.sort { atan2(Double($0.x), Double(-$0.y)) < atan2(Double($1.x), Double(-$1.y)) }
            for c in ring { out.add(diamond(0.5 + Double(c.x - c.y) * q, 0.5 + Double(c.x + c.y) * q, q), k) }
        }
        return out
    }()

    // MARK: Cutting

    private mutating func add(_ points: [CGPoint], _ group: Int) { pieces.append(.init(points: points, group: group)) }

    private static func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [CGPoint] {
        [CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0), CGPoint(x: x1, y: y1), CGPoint(x: x0, y: y1)]
    }
    /// A piece between two lines that lean from one end of the quilt to the other, its own top and bottom a little aslant.
    private static func leaning(_ x: (Double, Double), _ lean: (Double, Double), _ y: (Double, Double), _ tilt: (Double, Double)) -> [CGPoint] {
        func at(_ x: Double, _ lean: Double, _ y: Double) -> CGPoint { CGPoint(x: min(max(x + lean * (2 * y - 1), 0), 1), y: y) }
        return [at(x.0, lean.0, y.0 - tilt.0 / 2), at(x.1, lean.1, y.0 + tilt.0 / 2), at(x.1, lean.1, y.1 + tilt.1 / 2), at(x.0, lean.0, y.1 - tilt.1 / 2)]
    }
    private static func triangle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> [CGPoint] { [a, b, c, c] }
    private static func diamond(_ x: Double, _ y: Double, _ r: Double) -> [CGPoint] {
        [CGPoint(x: x, y: y - r), CGPoint(x: x + r, y: y), CGPoint(x: x, y: y + r), CGPoint(x: x - r, y: y)]
    }
    /// Where each share of a length starts and ends.
    private static func cuts(_ shares: [Double], from: Double, to: Double) -> [(Double, Double)] {
        let all = shares.reduce(0, +)
        var at = from
        return shares.map { s in
            let start = at
            at = min(at + s / all * (to - from), to)   // Rounding mustn't go past the edge.
            return (start, at)
        }
    }
    private static func border(_ b: Double, _ cloth: Cloth, corners: Cloth) -> [Trim] {
        let e = 1 - b
        return [rect(b, 0, e, b), rect(e, b, 1, e), rect(b, e, e, 1), rect(0, b, b, e)].map { .init(points: $0, cloth: cloth) }
            + [rect(0, 0, b, b), rect(e, 0, 1, b), rect(e, e, 1, 1), rect(0, e, b, 1)].map { .init(points: $0, cloth: corners) }
    }
    /// Strips round a centre, clockwise and outward. `first` is the side of the first one, from the top.
    private static func cabin(in box: (Double, Double, Double, Double), strips: Int, first: Int, width: (Int) -> Double) -> (centre: [CGPoint], strips: [[CGPoint]]) {
        var (x0, y0, x1, y1) = box, out: [[CGPoint]] = []
        for i in (0..<strips).reversed() {
            let w = width(i)
            switch (first + i) % 4 {
            case 0: out.append(rect(x0, y0, x1, y0 + w)); y0 += w
            case 1: out.append(rect(x1 - w, y0, x1, y1)); x1 -= w
            case 2: out.append(rect(x0, y1 - w, x1, y1)); y1 -= w
            default: out.append(rect(x0, y0, x0 + w, y1)); x0 += w
            }
        }
        return (rect(x0, y0, x1, y1), out.reversed())
    }
    /// Cut by hand: every corner is a little off, and corners that meet are off together. The outside edge stays straight.
    private func cut(_ off: Double) -> QuiltDesign {
        func move(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x + off * sin(p.x * 9 + p.y * 17 + 1) * min(min(p.x, 1 - p.x) * 8, 1), y: p.y + off * sin(p.x * 15 - p.y * 11 + 2) * min(min(p.y, 1 - p.y) * 8, 1))
        }
        var out = self
        for i in out.pieces.indices { out.pieces[i].points = out.pieces[i].points.map(move) }
        for i in out.trim.indices { out.trim[i].points = out.trim[i].points.map(move) }
        return out
    }
}
