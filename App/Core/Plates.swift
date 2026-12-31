import Foundation

/// How an exercise is loaded. Weights on sets are always the total, bar included.
struct BarLoad: Codable, Equatable {
    /// Empty weight of the bar, sled or carriage. nil means the person's usual bar.
    var weight: Double?
    /// 2 loads both ends alike, 1 loads one end, 0 takes no plates at all.
    /// With one end only the plates count: nobody weighs a landmine's bar, so its own weight is ignored.
    var sides = 2

    init(weight: Double? = nil, sides: Int = 2) { self.weight = weight; self.sides = min(max(sides, 0), 2) }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(weight: try c.decodeIfPresent(Double.self, forKey: .weight), sides: try c.decodeIfPresent(Int.self, forKey: .sides) ?? 2)
    }

    static let noPlates = BarLoad(sides: 0)

    func empty(on rack: Rack) -> Double { sides == 1 ? 0 : weight ?? rack.bar }
}

/// The bar and plates they train with, in one unit.
struct Rack: Codable, Equatable {
    var bar: Double
    var plates: [Plate]

    struct Plate: Codable, Equatable {
        var weight: Double
        /// How many pairs there are. nil means plenty.
        var pairs: Int?
    }

    static func usual(_ unit: String) -> Rack {
        unit == "lb" ? Rack(bar: 45, plates: [45, 35, 25, 10, 5, 2.5].map { Plate(weight: $0) })
            : Rack(bar: 20, plates: [25, 20, 15, 10, 5, 2.5, 1.25].map { Plate(weight: $0) })
    }
}

/// Plates on each loaded end, heaviest first, and what the whole thing weighs.
struct PlateStack: Equatable {
    var total: Double
    var plates: [Double]
    var sides: Int
    /// The empty bar's weight.
    var bar: Double

    /// "45 ×4 + 25 each side". The count comes after the plate, so it can't read as reps × weight.
    var line: String {
        guard !plates.isEmpty else { return bar > 0 ? "Just the bar" : "No plates on" }
        return "\(Self.list(plates)) \(sides == 1 ? "on one end" : "each side")"
    }

    static func list(_ plates: [Double]) -> String {
        groups(plates).map { $0.count == 1 ? weight($0.plate) : "\(weight($0.plate)) ×\($0.count)" }.joined(separator: " + ")
    }
    static func groups(_ plates: [Double]) -> [(plate: Double, count: Int)] {
        plates.reduce(into: []) { out, p in
            if out.last?.plate == p { out[out.count - 1].count += 1 } else { out.append((p, 1)) }
        }
    }
    /// Plates go down to 1.25, one more decimal than anything else in the app.
    static func weight(_ w: Double) -> String { w.formatted(.number.precision(.fractionLength(0...2))) }

    /// What to do at the bar to get from this to the next set. Anything more than adding or taking off is the whole line.
    func change(to next: PlateStack) -> String {
        guard let (off, on) = swap(to: next) else { return next.line }
        return switch (off.isEmpty, on.isEmpty) {
        case (true, true): "Same plates"
        case (true, false): "Add \(Self.list(on)) \(place)"
        case (false, true): "Take \(Self.list(off)) off \(place)"
        case (false, false): next.line
        }
    }
    private var place: String { sides == 1 ? "on one end" : "each side" }

    /// What comes off and what goes on. Nothing for another kind of bar.
    private func swap(to next: PlateStack) -> (off: [Double], on: [Double])? {
        guard sides == next.sides, bar == next.bar else { return nil }
        var off = plates, on: [Double] = []
        for p in next.plates { if let i = off.firstIndex(of: p) { off.remove(at: i) } else { on.append(p) } }
        return (off, on)
    }

    /// The same said out loud, to go on from "Rest 90 seconds": "add 10 to each side". Nothing when the plates stay.
    func spokenChange(to next: PlateStack, _ unit: String) -> String? {
        let end = sides == 1 ? "one end" : "each side"
        return switch swap(to: next) {
        case let (off, on)? where off.isEmpty && on.isEmpty: nil
        case let (off, on)? where off.isEmpty: "add \(Self.said(on, unit)) to \(end)"
        case let (off, on)? where on.isEmpty: "take \(Self.said(off, unit)) off \(end)"
        default: next.plates.isEmpty ? "leave \(next.held(unit))" : "load \(next.held(unit))"
        }
    }

    /// "45 and 10", "two 45-pound plates and a 25".
    private static func said(_ plates: [Double], _ unit: String) -> String {
        let all = groups(plates), several = all.contains { $0.count > 1 }
        return all.map { p, n in n > 1 ? "\(count(n)) \(weight(p))-\(name(unit)) plates" : several ? "a \(weight(p))" : weight(p) }
            .formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
    }
    private static func count(_ n: Int) -> String { n < 7 ? ["no", "one", "two", "three", "four", "five", "six"][n] : "\(n)" }
    private static func name(_ unit: String) -> String { unit == "lb" ? "pound" : unit == "kg" ? "kilo" : unit }

    /// "45 and 10 on each side", "just the bar".
    func held(_ unit: String) -> String {
        plates.isEmpty ? (bar > 0 ? "just the bar" : "no plates on") : "\(Self.said(plates, unit)) on \(sides == 1 ? "one end" : "each side")"
    }

    /// "Load 45 and 10 on each side. 45 pound bar."
    func spoken(_ unit: String) -> String {
        let rest = sides == 1 ? "Plates only." : bar > 0 ? "\(Self.weight(bar)) \(Self.name(unit)) bar." : ""
        return "\(plates.isEmpty ? held(unit).capitalizedFirst : "Load \(held(unit))"). \(rest)".trimmingCharacters(in: .whitespaces)
    }
}

/// What can be done with one weight on one bar. Never rounds: it says so when a weight can't be made.
enum Loading: Equatable {
    case loaded(PlateStack)
    case cannot(below: PlateStack?, above: PlateStack?)

    var stack: PlateStack? { if case .loaded(let s) = self { s } else { nil } }

    /// Everything one bar can weigh with a rack's plates, worked out in whole steps so nothing drifts.
    private struct Table {
        let sizes: [(steps: Int, plate: Double, most: Int?)]
        /// Hundredths of the unit on one end, per step.
        let step: Int
        let bar: Int, sides: Int
        /// fewest[i][s]: the fewest plates that make s steps using sizes i and lighter.
        let fewest: [[Int?]]

        init?(bar: Double, sides: Int, rack: Rack, upTo perEnd: Int) {
            guard sides > 0 else { return nil }
            var seen = Set<Int>()
            let plates = rack.plates.sorted { $0.weight > $1.weight }.compactMap { p -> (Int, Double, Int?)? in
                let h = Loading.hundredths(p.weight)
                guard h > 0, p.pairs != 0, seen.insert(h).inserted else { return nil }
                return (h, p.weight, p.pairs.map { sides == 1 ? $0 * 2 : $0 })
            }
            let step = max(plates.reduce(0) { Self.gcd($0, $1.0) }, 1)
            let sizes = plates.map { (steps: $0.0 / step, plate: $0.1, most: $0.2) }
            self.step = step; self.sizes = sizes; self.sides = sides
            self.bar = Loading.hundredths(bar)
            // One of the heaviest past the target is enough to find the next weight up.
            let last = sizes.isEmpty ? 0 : max(perEnd, 0) / step + sizes[0].steps + 1
            var rows = [[Int?]](repeating: [Int?](repeating: nil, count: last + 1), count: sizes.count + 1)
            rows[sizes.count][0] = 0
            for i in sizes.indices.reversed() {
                let w = sizes[i].steps
                for s in 0...last {
                    var best = rows[i + 1][s]
                    if let most = sizes[i].most {
                        var k = 1
                        while k <= most, k * w <= s { if let rest = rows[i + 1][s - k * w] { best = min(best ?? .max, rest + k) }; k += 1 }
                    } else if s >= w, let rest = rows[i][s - w] { best = min(best ?? .max, rest + 1) }
                    rows[i][s] = best
                }
            }
            fewest = rows
        }

        private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }

        var reachable: [Int] { fewest[0].indices.filter { fewest[0][$0] != nil } }
        func total(_ s: Int) -> Int { bar + s * step * sides }

        /// The fewest plates, and the heaviest first among equals.
        func stack(_ s: Int) -> PlateStack {
            var left = s, out: [Double] = []
            for i in sizes.indices {
                let w = sizes[i].steps
                var k = min(left / w, sizes[i].most ?? .max)
                while k > 0, fewest[i + 1][left - k * w].map({ $0 + k }) != fewest[i][left] { k -= 1 }
                out += Array(repeating: sizes[i].plate, count: k)
                left -= k * w
            }
            return PlateStack(total: Double(total(s)) / 100, plates: out, sides: sides, bar: Double(bar) / 100)
        }
    }

    fileprivate static func hundredths(_ w: Double) -> Int { Int((min(max(w, 0), 5000) * 100).rounded()) }

    private static func table(_ total: Double, bar: BarLoad, rack: Rack) -> Table? {
        let empty = bar.empty(on: rack)
        guard bar.sides > 0 else { return nil }
        return Table(bar: empty, sides: bar.sides, rack: rack, upTo: (hundredths(total) - hundredths(empty)) / bar.sides)
    }

    /// nil when the exercise takes no plates.
    static func of(_ total: Double, bar: BarLoad, rack: Rack) -> Loading? {
        guard let t = table(total, bar: bar, rack: rack) else { return nil }
        let want = hundredths(total), all = t.reachable
        if let s = all.first(where: { t.total($0) == want }) { return .loaded(t.stack(s)) }
        return .cannot(below: all.last { t.total($0) < want }.map(t.stack), above: all.first { t.total($0) > want }.map(t.stack))
    }

    /// The next weight this bar can really be loaded to, in either direction.
    static func next(from total: Double, up: Bool, bar: BarLoad, rack: Rack) -> Double? {
        guard let t = table(total, bar: bar, rack: rack) else { return nil }
        let now = hundredths(total), all = t.reachable.map(t.total)
        return (up ? all.first { $0 > now } : all.last { $0 < now }).map { Double($0) / 100 }
    }
}

extension Profile {
    func rack(_ unit: String) -> Rack { racks?[unit] ?? .usual(unit) }
    /// What the plan says, or what's been remembered for that exercise. nil means nobody has said.
    func bar(for e: Exercise) -> BarLoad? { e.bar ?? bars?[e.name.lowercased()] }

    /// How to load the bar for a set, or nil when it takes no plates or nobody knows yet.
    func loading(_ set: WorkSet, of e: Exercise) -> Loading? {
        guard let w = set.actualWeight ?? set.weight, w > 0, let bar = bar(for: e) else { return nil }
        return Loading.of(w, bar: bar, rack: rack(set.weightUnit ?? weightUnit))
    }

    /// One line for the Lock Screen, only when the weight can be made.
    func plates(_ set: WorkSet, of e: Exercise) -> String? { loading(set, of: e)?.stack?.line }

    /// What to change on the bar during a rest. A different exercise gets its whole line.
    func plateChange(in s: Session, after setID: String) -> String? {
        guard let next = s.current, let to = loading(s.shown(next), of: next.exercise)?.stack else { return nil }
        guard let last = s.step(setID), last.exercise.id == next.exercise.id, let from = loading(last.set, of: last.exercise)?.stack else { return to.line }
        return from.change(to: to)
    }

    /// The same for hands-free. Nothing when it stays as it is, or when it's another exercise.
    func spokenPlateChange(in s: Session, after setID: String) -> String? {
        guard let next = s.current, let last = s.step(setID), last.exercise.id == next.exercise.id else { return nil }
        let set = s.shown(next)
        guard let from = loading(last.set, of: last.exercise)?.stack, let to = loading(set, of: next.exercise)?.stack else { return nil }
        return from.spokenChange(to: to, set.weightUnit ?? "kg")
    }
}

extension Exercise {
    var hasWeight: Bool { sets.contains { ($0.actualWeight ?? $0.weight ?? 0) > 0 } }
    /// Worth asking about when nobody has said how it's loaded.
    var mayUsePlates: Bool {
        let n = name.lowercased()
        return hasWeight && !["dumbbell", "kettlebell", "cable", "goblet", "band", "carry", "medicine", "vest", "pulldown", "pushdown"].contains { n.contains($0) }
    }
}

extension Store {
    /// Weighted exercises, in the plan or running now, that nobody has said how to load.
    var unknownBars: [String] {
        let all = (plan?.workouts.flatMap(\.exercises) ?? []) + (activeSession?.blocks.flatMap(\.exercises) ?? [])
        var seen = Set<String>()
        return all.flatMap(\.versions).filter { $0.hasWeight && profile.bar(for: $0) == nil && seen.insert($0.name.lowercased()).inserted }.map(\.name)
    }

    /// Planned weights their plates can't make, with the nearest ones that can, for the coach to put right.
    func cantLoad(_ exercises: [Exercise]) -> [String] {
        var seen = Set<String>()
        return exercises.flatMap(\.versions).flatMap { e in
            e.sets.filter { $0.status == .pending && $0.actualWeight == nil }.compactMap { set in
                guard case .cannot(let below, let above)? = profile.loading(set, of: e) else { return nil }
                let near = [below, above].compactMap { $0.map { PlateStack.weight($0.total) } }.joined(separator: " or ")
                let line = "\(e.name) \(PlateStack.weight(set.weight ?? 0)) \(set.weightUnit ?? profile.weightUnit)\(near.isEmpty ? "" : ", nearest \(near)")"
                return seen.insert(line).inserted ? line : nil
            }
        }
    }

    /// Kept by exercise name, so it holds for plans saved before this and for next time.
    func setBar(_ bar: BarLoad?, for name: String) {
        updateProfile { $0.bars = ($0.bars ?? [:]).filter { $0.key != name.lowercased() }.merging(bar.map { [name.lowercased(): $0] } ?? [:]) { $1 } }
        onSession?(activeSession)
    }
    func setRack(_ rack: Rack, unit: String) {
        updateProfile { $0.racks = ($0.racks ?? [:]).merging([unit: rack]) { $1 } }
        onSession?(activeSession)
    }
}
