import Foundation

// How promises and workouts turn into pieces of cloth.

/// One promise in a day's block.
struct DayPiece: Identifiable, Equatable {
    var id: String { commitment.id }
    let commitment: Commitment
    let outcome: Occurrence.Outcome
    var cloth: Cloth { commitment.cloth ?? .teal }
}

extension [Commitment] {
    /// Gives a cloth to every promise that has none. Only active ones count as using theirs.
    mutating func fillCloths(today: Day = .today) {
        guard contains(where: { $0.cloth == nil }) else { return }
        for i in indices where self[i].cloth == nil {
            self[i].cloth = Cloth.leastUsed(in: enumerated().compactMap { $0.offset != i && $0.element.isCurrent(today) ? $0.element.cloth : nil })
        }
    }

    /// With eight or fewer promises a taken cloth is swapped, so none repeat.
    /// With more they have to, so nobody else changes.
    mutating func choose(_ cloth: Cloth, for id: String, today: Day = .today) {
        guard let i = firstIndex(where: { $0.id == id }), self[i].cloth != cloth else { return }
        let old = self[i].cloth
        self[i].cloth = cloth
        guard count(where: { $0.isCurrent(today) }) <= Cloth.allCases.count else { return }
        for j in indices where j != i && self[j].cloth == cloth && self[j].isCurrent(today) { self[j].cloth = old }
        fillCloths(today: today)
    }
}

extension Commitment {
    /// Has a schedule now or later: active, paused or not started yet, but not retired.
    func isCurrent(_ today: Day = .today) -> Bool { isActive(on: today) || phases.contains { $0.from > today && $0.schedule != nil } }
}

extension Store {
    /// The day's promises in the order they're sewn: training first, then plan order as it
    /// stood when the day began, so a change to the plan never shuffles a day under way.
    func pieces(on day: Day, today: Day = .today) -> [DayPiece] {
        let due = due(on: day, today: today)
        let then = planVersions.first { $0.date > day.start }?.plan.commitments.map(\.id) ?? []
        func place(_ i: Int) -> (Int, Int, Int) {
            let c = due[i].commitment
            return (c.isWorkout ? 0 : 1, then.firstIndex(of: c.id) ?? then.count, i)
        }
        return due.indices.sorted { place($0) < place($1) }.map { DayPiece(commitment: due[$0].commitment, outcome: due[$0].outcome) }
    }
}

extension Session {
    private static func isWarmup(_ b: Block) -> Bool { b.role.lowercased().filter(\.isLetter) == "warmup" }
    private static func isCooldown(_ b: Block) -> Bool { b.role.lowercased().filter(\.isLetter) == "cooldown" }

    /// Each exercise's cloth, by exercise id. One added along the way takes the least used.
    var cloths: [String: Cloth] {
        var out: [String: Cloth] = [:]
        let main = blocks.filter { !Self.isWarmup($0) && !Self.isCooldown($0) }.flatMap(\.exercises)
        var used = main.compactMap(\.cloth)
        for e in main {
            let c = e.cloth ?? Cloth.exercises.min { a, b in used.count { $0 == a } < used.count { $0 == b } }!
            if e.cloth == nil { used.append(c) }
            out[e.id] = c
        }
        for b in blocks where Self.isWarmup(b) || Self.isCooldown(b) { for e in b.exercises { out[e.id] = Self.isWarmup(b) ? .crimson : .plum } }
        return out
    }

    /// Fixes the cloths so far, so later changes don't move them around.
    mutating func settleCloths() {
        let c = cloths
        for b in blocks.indices where !Self.isWarmup(blocks[b]) && !Self.isCooldown(blocks[b]) {
            for e in blocks[b].exercises.indices { blocks[b].exercises[e].cloth = c[blocks[b].exercises[e].id] }
        }
    }

    /// Warm-up in the middle, a strip for each set, cool-down last. Very long workouts
    /// get a strip for each exercise instead, divided into its sets.
    var cabin: LogCabin {
        let cloths = cloths, now = current?.id
        func patch(_ e: Exercise, _ s: WorkSet) -> LogCabin.Patch {
            .init(id: s.id, cloth: cloths[e.id]!, state: s.status == .done ? .done : s.status == .missed ? .missed : s.id == now ? .now : .pending)
        }
        /// One patch for a whole exercise.
        func whole(_ e: Exercise) -> LogCabin.Patch {
            let state: LogCabin.Patch.State = e.sets.contains { $0.id == now } ? .now : e.sets.contains { $0.status == .pending } ? .pending : e.sets.contains { $0.status == .done } ? .done : .missed
            return .init(id: e.id, cloth: cloths[e.id]!, state: state)
        }
        var centre = blocks.filter(Self.isWarmup).flatMap(\.exercises).filter { !$0.sets.isEmpty }.map(whole)
        let main = steps.filter { !Self.isWarmup($0.block) && !Self.isCooldown($0.block) }
        let cool = blocks.filter(Self.isCooldown).flatMap(\.exercises).filter { !$0.sets.isEmpty }.map(whole)
        var strips = main.map { [patch($0.exercise, $0.set)] }
        if strips.count > 30 {
            var order: [String] = []
            for s in main where !order.contains(s.exercise.id) { order.append(s.exercise.id) }
            strips = order.map { id in main.filter { $0.exercise.id == id }.map { patch($0.exercise, $0.set) } }
        }
        if !cool.isEmpty { strips.append(cool) }
        // Nothing to warm up with: the first set is the centre.
        if centre.isEmpty, !strips.isEmpty { centre = strips.removeFirst() }
        return LogCabin(centre: centre, strips: strips)
    }
}
