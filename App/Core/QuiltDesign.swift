import CoreGraphics
import Foundation

/// The pictures that days are sewn into. Every piece is one day, so a week's star has seven points and a year has 365 patches.
struct QuiltDesign: Equatable {
    struct Piece: Equatable {
        /// Four corners in a unit square, clockwise. A triangle repeats its last one.
        var points: [CGPoint]
        /// Pieces with the same number like to share a cloth: a roof, a ring, a sail.
        var group: Int
    }
    /// Parts of the picture that aren't a day, such as a mast.
    struct Trim: Equatable {
        enum Tone { case dark, light, first }
        var points: [CGPoint], tone: Tone
    }
    var name: String
    /// In the order they're sewn.
    var pieces: [Piece]
    var trim: [Trim] = []
    /// Too many small pieces to give each day its own cloth: a ring or a branch keeps to one, or there'd be no picture.
    var isFine = false
    /// Each piece has a second cloth down one side.
    var isSplit = false

    static let star: QuiltDesign = {
        let step = 2 * Double.pi / 7
        return .init(name: "Star", pieces: (0..<7).map { i in
            let a = Double(i) * step
            return Piece(points: [CGPoint(x: 0.5, y: 0.5), polar(0.2, a - step / 2), polar(0.45, a), polar(0.2, a + step / 2)], group: i)
        }, isSplit: true)
    }()

    /// Seven up, seven down, each with sky on both sides.
    static let geese: QuiltDesign = {
        var out = QuiltDesign(name: "Flying geese", pieces: [])
        let h = 0.84 / 7, w = 0.41
        for column in 0..<2 {
            let x = column == 0 ? 0.08 : 0.51
            for i in 0..<7 {
                let y = 0.08 + Double(column == 0 ? 6 - i : i) * h
                func p(_ a: Double, _ b: Double) -> CGPoint { CGPoint(x: x + a * w, y: y + b * h) }
                if column == 0 {
                    out.pieces.append(.init(points: [p(0.5, 0), p(1, 1), p(0, 1), p(0, 1)], group: i % 4))
                    out.trim += [.init(points: [p(0, 0), p(0.5, 0), p(0, 1)], tone: .light), .init(points: [p(0.5, 0), p(1, 0), p(1, 1)], tone: .light)]
                } else {
                    out.pieces.append(.init(points: [p(0, 0), p(1, 0), p(0.5, 1), p(0.5, 1)], group: (i + 2) % 4))
                    out.trim += [.init(points: [p(0, 0), p(0.5, 1), p(0, 1)], tone: .light), .init(points: [p(1, 0), p(1, 1), p(0.5, 1)], tone: .light)]
                }
            }
        }
        return out
    }()

    /// A new one each month, thirty pieces each.
    static let months: [QuiltDesign] = [
        picture("House", ["..db..", ".d##b.", "d####b", "######", "#o##o#", "##xx##", "##xx##"],
                       ["..00..", ".0000.", "000000", "111111", "1.11.1", "11..11", "11..11"]),
        picture("Heart", ["d#bd#b", "######", "######", "p####q", ".p##q.", "..pq.."],
                         ["000111", "000111", "222111", "222333", ".2233.", "..23.."]),
        picture("Sailboat", ["....xb..", "...dx#..", "...#x#b.", "..d#x##.", ".d##x##b", "p######q", ".p####q."],
                            [".....1..", "...0.1..", "...0.11.", "..00.11.", ".000.111", "22222222", ".333333."]),
        picture("Butterfly", ["#b.....d#", "###b.d###", "p###x###q", ".d##x##b.", ".pq.x.pq."],
                           ["00.....00", "0000.0000", "1111.1111", ".222.222.", ".22...22."]),
        picture("Dumbbell", [".#.....#.", "##.....##", "#########", "#########", "##.....##", ".#.....#."],
                            [".0.....0.", "10.....01", "102222201", "102222201", "10.....01", ".0.....0."]),
        picture("Tulip", [".b.#.d.", ".#####.", ".#####.", ".p###q.", "...x...", "b..x..d", "#b.x.d#", "p##x##q"],
                         [".0.1.0.", ".00100.", ".00100.", ".01110.", ".......", "2.....2", "22...22", "222.222"]),
        picture("Fish", [".d##b...", "d####b.d", "########", "p####q.p", ".p##q..."],
                        [".0123...", "001230.1", "00123011", "001230.1", ".0123..."]),
        picture("Mountains", ["........db", "...db...pq", "..d##bdb..", ".d######b.", "d########b"],
                           ["........22", "...22...22", "..000022..", ".00000111.", "0000001111"]),
        picture("Crown", ["...db...", "b..##..d", "#bd##bd#", "########", "########"],
                       ["...00...", "1..00..1", "11100111", "22222222", "33333333"]),
    ]

    /// Eighty-four leaves and a trunk of six.
    static let tree: QuiltDesign = {
        let widths = [2, 4, 6, 4, 6, 8, 6, 8, 10, 8, 10, 12]
        func centred(_ s: String) -> String { let pad = String(repeating: ".", count: (12 - s.count) / 2); return pad + s + pad }
        let rows = widths.map { centred("d" + String(repeating: "#", count: $0 - 2) + "b") } + Array(repeating: centred("##"), count: 3)
        let groups = widths.enumerated().map { centred(String(repeating: String($0 / 3 % 3), count: $1)) } + Array(repeating: centred("33"), count: 3)
        var out = picture("Tree of life", rows, groups)
        out.isFine = true
        return out
    }()

    /// Nine rings of twenty petals.
    static let dahlia: QuiltDesign = {
        let half = Double.pi / 20
        func radius(_ k: Int) -> Double { 0.07 * pow(0.47 / 0.07, Double(k) / 10) }
        var out = QuiltDesign(name: "Dahlia", pieces: (0..<180).map { n in
            let k = n / 20, a = Double(n % 20) * 2 * half + (k % 2 == 1 ? half : 0)
            return Piece(points: [polar(radius(k), a), polar(radius(k + 1), a - half), polar(radius(k + 2), a), polar(radius(k + 1), a + half)], group: k)
        }, isFine: true)
        out.trim = [.init(points: (0..<20).flatMap { [polar(radius(0), Double($0) * 2 * half), polar(radius(1), Double($0) * 2 * half + half)] }, tone: .first)]
        return out
    }()

    /// The old pattern of that name: one patch in the middle and thirteen rings around it, which comes to exactly 365.
    static let trip: QuiltDesign = {
        let q = 0.93 / 27
        var out = QuiltDesign(name: "Trip around the world", pieces: [], isFine: true)
        for k in 0...13 {
            var ring: [(x: Int, y: Int)] = (-k...k).flatMap { x -> [(x: Int, y: Int)] in k == abs(x) ? [(x: x, y: 0)] : [(x: x, y: k - abs(x)), (x: x, y: abs(x) - k)] }
            ring.sort { atan2(Double($0.x), Double(-$0.y)) < atan2(Double($1.x), Double(-$1.y)) }
            out.pieces += ring.map { c in
                let x = 0.5 + Double(c.x - c.y) * q, y = 0.5 + Double(c.x + c.y) * q
                return Piece(points: [CGPoint(x: x, y: y - q), CGPoint(x: x + q, y: y), CGPoint(x: x, y: y + q), CGPoint(x: x - q, y: y)], group: k)
            }
        }
        return out
    }()

    private static func polar(_ r: Double, _ a: Double) -> CGPoint { CGPoint(x: 0.5 + r * sin(a), y: 0.5 - r * cos(a)) }

    /// `#` is a whole piece, `x` is dark trim, `o` is light, and b, d, p and q are triangles with their square corner where the letter has its stem.
    /// The same rows in digits say which pieces go together. Sewn from the bottom up.
    private static func picture(_ name: String, _ rows: [String], _ groups: [String]) -> QuiltDesign {
        let rows = rows.map(Array.init), groups = groups.map(Array.init), w = rows[0].count, h = rows.count
        let s = 0.84 / Double(max(w, h)), left = 0.5 - Double(w) * s / 2, top = 0.5 - Double(h) * s / 2
        var out = QuiltDesign(name: name, pieces: [])
        for y in rows.indices.reversed() {
            for x in rows[y].indices {
                let corners: [(Double, Double)]
                switch rows[y][x] {
                case "#", "x", "o": corners = [(0, 0), (1, 0), (1, 1), (0, 1)]
                case "q": corners = [(0, 0), (1, 0), (0, 1), (0, 1)]
                case "p": corners = [(0, 0), (1, 0), (1, 1), (1, 1)]
                case "b": corners = [(0, 0), (1, 1), (0, 1), (0, 1)]
                case "d": corners = [(1, 0), (1, 1), (0, 1), (0, 1)]
                default: continue
                }
                let points = corners.map { CGPoint(x: left + (Double(x) + $0.0) * s, y: top + (Double(y) + $0.1) * s) }
                if "xo".contains(rows[y][x]) { out.trim.append(.init(points: points, tone: rows[y][x] == "x" ? .dark : .light)) }
                else { out.pieces.append(.init(points: points, group: groups[y][x].wholeNumberValue ?? 0)) }
            }
        }
        return out
    }
}
