import Foundation

/// A workout in progress (or finished). It's a copy of the plan's workout, so
/// changes mid-session never touch the plan unless the coach says so.
struct Session: Codable, Equatable, Identifiable {
    var id = newID()
    var workoutID: String?
    /// The promise this is, when it was planned for this very day. Missing means whichever promise starts this workout.
    var promiseID: String?
    var title: String
    var day: Day
    var startedAt = Date.now
    var endedAt: Date?
    var blocks: [Block]
    /// Set the person jumped to. Ignored once it's finished.
    var focus: String?
    var timer: SetTimer?
    var note: String?
    var ask: [FeltQuestion]?
    /// How the whole thing felt.
    var felt: [Felt]?
    /// Questions they answered or skipped.
    var asked: [String]?
    /// The set whose real distance is still worth asking for.
    var howFar: String?
    /// Reps done last time, set by set, for each exercise by lowercased name.
    var lastReps: [String: [Int?]]?

    struct SetTimer: Codable, Equatable {
        enum Kind: String, Codable {
            case rest, hold
            /// Counts up from `startedAt`, for a distance or an effort as long as it takes. It never runs out.
            case count
        }
        var kind: Kind
        var setID: String
        var startedAt: Date
        var endsAt: Date
        /// Non-nil while paused.
        var pausedRemaining: Double?
        /// The same for one that counts up: the time so far.
        var pausedElapsed: Double?
        var isPaused: Bool { pausedRemaining != nil || pausedElapsed != nil }
        /// How long one that counts up has been going.
        func elapsed(at now: Date) -> Double { pausedElapsed ?? max(0, now.timeIntervalSince(startedAt)) }

        func remaining(at now: Date) -> Double { pausedRemaining ?? max(0, endsAt.timeIntervalSince(now)) }
        var length: Double { endsAt.timeIntervalSince(startedAt) }
    }

    struct Step: Equatable, Identifiable {
        var id: String { self.set.id }
        let block: Block
        let exercise: Exercise
        let set: WorkSet
        /// 1-based position among this exercise's sets.
        let number: Int
    }

    init(workout: Workout, day: Day = .today, now: Date = .now) {
        workoutID = workout.id
        title = workout.title
        self.day = day
        startedAt = now
        ask = workout.ask
        blocks = workout.blocks.map { b in
            var b = b
            b.exercises = b.exercises.map { e in
                var e = e
                e.sets = e.sets.map { $0.fresh() }
                return e
            }
            return b
        }
        settleCloths()
    }

    // MARK: Order

    /// Every set in the order it should be done. Alternating blocks go round-robin.
    var steps: [Step] {
        blocks.flatMap { block -> [Step] in
            func step(_ e: Exercise, _ i: Int) -> Step { Step(block: block, exercise: e, set: e.sets[i], number: i + 1) }
            if block.alternate {
                // Versions of one exercise take turns as one.
                var turns: [[Step]] = [], slots: [String: Int] = [:]
                for e in block.exercises {
                    let mine = e.sets.indices.map { step(e, $0) }
                    if let s = e.slot, let at = slots[s] { turns[at] += mine; continue }
                    if let s = e.slot { slots[s] = turns.count }
                    turns.append(mine)
                }
                return (0..<(turns.map(\.count).max() ?? 0)).flatMap { r in turns.compactMap { r < $0.count ? $0[r] : nil } }
            }
            return block.exercises.flatMap { e in e.sets.indices.map { step(e, $0) } }
        }
    }

    var current: Step? {
        let s = steps
        return s.first { $0.id == focus && $0.set.status == .pending } ?? s.first { $0.set.status == .pending }
    }

    var next: Step? {
        guard let c = current else { return nil }
        let s = steps
        let after = s.drop { $0.id != c.id }.dropFirst()
        return after.first { $0.set.status == .pending } ?? s.first { $0.set.status == .pending && $0.id != c.id }
    }

    func step(_ setID: String) -> Step? { steps.first { $0.id == setID } }

    var doneCount: Int { steps.filter { $0.set.status == .done }.count }
    var missedCount: Int { steps.filter { $0.set.status == .missed }.count }
    var totalCount: Int { steps.count }
    var isComplete: Bool { !steps.isEmpty && current == nil }
    var isActive: Bool { endedAt == nil }
    /// When the training was over. Someone who forgets to tap Finish until the next day didn't train all night.
    var stoppedAt: Date? {
        guard let endedAt else { return nil }
        guard let last = steps.compactMap(\.set.finishedAt).max(), last > startedAt, endedAt.timeIntervalSince(last) > 1800 else { return endedAt }
        return last
    }

    /// Showing up and doing most of it counts as kept; less than that is honest partial credit.
    var credit: LogEntry.Status {
        guard doneCount > 0 else { return .missed }
        return fraction >= 0.8 ? .kept : .partial
    }
    var fraction: Double { totalCount == 0 ? 0 : Double(doneCount) / Double(totalCount) }

    /// Time and distance of the sport in it, when all of it is known. A plank on the side doesn't count.
    var effort: (seconds: Int?, meters: Double?) {
        let done = steps.filter { $0.set.status == .done && $0.exercise.sport != nil }.map(\.set)
        guard !done.isEmpty else { return (nil, nil) }
        let times = done.map { $0.actualSeconds ?? $0.seconds }, ways = done.map { $0.distanceUnknown == true ? nil : $0.actualMeters ?? $0.meters }
        return (times.contains(nil) ? nil : times.reduce(0) { $0 + $1! }, ways.contains(nil) ? nil : ways.reduce(0) { $0 + $1! })
    }

    var volume: Double {
        steps.filter { $0.set.status == .done }.reduce(0) { $0 + Double($1.set.actualReps ?? $1.set.reps ?? 0) * ($1.set.actualWeight ?? $1.set.weight ?? 0) }
    }

    // MARK: The number on screen

    /// The set as shown: before it's done it carries the one number that Done will log.
    func shown(_ step: Step) -> WorkSet {
        var s = step.set
        if s.status == .pending, s.actualReps == nil {
            if let done = step.exercise.sets.filter({ $0.isPlanned(like: s) && ($0.actualReps ?? 0) > 0 }).max(by: { ($0.finishedAt ?? .distantPast) < ($1.finishedAt ?? .distantPast) }) {
                // What they just managed says more than the plan or last time.
                s.actualReps = done.actualReps
            } else {
                let last = lastReps?[step.exercise.name.lowercased()] ?? []
                s.actualReps = s.startingReps(last: last.isEmpty ? nil : last[min(step.number - 1, last.count - 1)])
            }
        }
        return s
    }

    /// Looks up last time for any exercise it hasn't yet, including ones the coach just added.
    mutating func recall(_ sets: (String) -> [WorkSet]) {
        for name in Set(blocks.flatMap(\.exercises).map(\.name)) where lastReps?[name.lowercased()] == nil {
            lastReps = (lastReps ?? [:]).merging([name.lowercased(): sets(name).map { $0.actualReps ?? $0.reps }]) { a, _ in a }
        }
    }

    /// Changes what a set that's still to do will log.
    mutating func adjust(_ setID: String, reps: Int? = nil, weight: Double? = nil) {
        guard step(setID)?.set.status == .pending else { return }
        _ = edit(setID) { if let reps { $0.actualReps = reps }; if let weight { $0.actualWeight = weight } }
    }

    // MARK: Doing it

    mutating func edit(_ setID: String, _ change: (inout WorkSet) -> Void) -> Bool {
        for b in blocks.indices {
            for e in blocks[b].exercises.indices {
                if let s = blocks[b].exercises[e].sets.firstIndex(where: { $0.id == setID }) {
                    change(&blocks[b].exercises[e].sets[s])
                    return true
                }
            }
        }
        return false
    }

    /// Marks a set. Marking one that's already finished only updates it, so a double
    /// tap on the Lock Screen can't skip ahead.
    @discardableResult
    mutating func mark(_ setID: String, _ status: WorkSet.Status, reps: Int? = nil, weight: Double? = nil, seconds: Int? = nil, meters: Double? = nil, distanceUnknown: Bool = false, now: Date = .now) -> Bool {
        guard let step = step(setID) else { return false }
        let before = step.set, showing = shown(step)
        _ = edit(setID) {
            $0.status = status
            if status == .pending {
                $0.actualReps = nil; $0.actualWeight = nil; $0.actualSeconds = nil; $0.actualMeters = nil; $0.distanceUnknown = nil; $0.finishedAt = nil
            } else {
                if let reps { $0.actualReps = reps }
                // Never the plan's range: whoever tapped Done saw one number.
                else if before.status == .pending, status == .done { $0.actualReps = showing.actualReps }
                if let weight { $0.actualWeight = weight }
                if let seconds { $0.actualSeconds = seconds }
                if let meters { $0.actualMeters = meters; $0.distanceUnknown = nil }
                if distanceUnknown { $0.actualMeters = nil; $0.distanceUnknown = true }
                if before.status == .pending { $0.finishedAt = now }
            }
        }
        if status == .pending { reopen(step.exercise) }
        // Fixing a finished set's numbers leaves the rest timer alone.
        if before.status == .pending || status == .pending { timer = nil }
        if focus == setID { focus = nil }
        if before.status == .pending, status == .done, let rest = before.rest, rest > 0, current != nil {
            timer = SetTimer(kind: .rest, setID: setID, startedAt: now, endsAt: now.addingTimeInterval(Double(rest)))
        }
        return true
    }

    mutating func undo() {
        guard let last = steps.filter({ $0.set.finishedAt != nil }).max(by: { $0.set.finishedAt! < $1.set.finishedAt! }) else { return }
        mark(last.id, .pending)
        timer = nil
        if howFar == last.id { howFar = nil }
        focus = last.id
    }

    mutating func startHold(now: Date = .now, leadIn: Double = 3) {
        guard let c = current, let s = c.set.seconds else { return }
        let start = now.addingTimeInterval(leadIn)
        timer = SetTimer(kind: .hold, setID: c.id, startedAt: start, endsAt: start.addingTimeInterval(Double(s)))
    }

    /// Counts up from a saved moment, so locking the phone or closing the app takes nothing off it.
    mutating func startCount(now: Date = .now) {
        guard let c = current else { return }
        timer = SetTimer(kind: .count, setID: c.id, startedAt: now, endsAt: now.addingTimeInterval(Double(c.set.seconds ?? 0)))
    }

    /// Done with the time it really took, and the planned distance until they say otherwise.
    mutating func stopCount(now: Date = .now) {
        guard let t = timer, t.kind == .count else { return }
        if step(t.setID)?.asksHowFar == true { howFar = t.setID }
        mark(t.setID, .done, seconds: max(1, Int(t.elapsed(at: now).rounded(.down))), now: now)
    }

    mutating func startRest(seconds: Int, now: Date = .now) {
        let id = steps.last { $0.set.status != .pending }?.id ?? current?.id ?? ""
        timer = SetTimer(kind: .rest, setID: id, startedAt: now, endsAt: now.addingTimeInterval(Double(seconds)))
    }

    mutating func pauseTimer(now: Date = .now) {
        guard var t = timer, !t.isPaused else { return }
        if t.kind == .count { t.pausedElapsed = t.elapsed(at: now) } else { t.pausedRemaining = min(t.remaining(at: now), t.length) }
        timer = t
    }

    mutating func resumeTimer(now: Date = .now) {
        if var t = timer, let so = t.pausedElapsed {
            let length = t.length
            t.startedAt = now.addingTimeInterval(-so)
            t.endsAt = t.startedAt.addingTimeInterval(length)
            t.pausedElapsed = nil
            timer = t
            return
        }
        guard var t = timer, let left = t.pausedRemaining else { return }
        let length = t.length
        t.endsAt = now.addingTimeInterval(left)
        t.startedAt = t.endsAt.addingTimeInterval(-length)
        t.pausedRemaining = nil
        timer = t
    }

    mutating func extendTimer(by seconds: Double) {
        guard var t = timer, t.kind != .count else { return }
        if let left = t.pausedRemaining { t.pausedRemaining = max(0, left + seconds) }
        t.endsAt = max(t.startedAt, t.endsAt.addingTimeInterval(seconds))
        timer = t
    }

    /// Stopping a hold early keeps the time you did.
    mutating func stopHold(now: Date = .now) {
        guard let t = timer, t.kind == .hold else { return }
        let held = Int((t.length - t.remaining(at: now)).rounded(.down))
        if held <= 0 { timer = nil } else { mark(t.setID, .done, seconds: held, now: now) }
    }

    /// Settles any timer that has run out, including while the app was suspended.
    /// Returns what finished so the caller can make a sound.
    mutating func settle(now: Date = .now) -> SetTimer.Kind? {
        guard let t = timer, t.kind != .count, t.pausedRemaining == nil, t.endsAt <= now else { return nil }
        if t.kind == .hold {
            mark(t.setID, .done, seconds: Int(t.length.rounded()), now: t.endsAt)
            // Its set is gone or was settled some other way. Left running, it would ring again and again.
            if timer == t { timer = nil }
            if let r = timer, r.kind == .rest, r.endsAt <= now { timer = nil }
        } else {
            timer = nil
        }
        return t.kind
    }
}

// MARK: - Changing a workout, live or planned

/// Edits the coach can make to any list of blocks. Finished sets are never lost.
enum WorkoutEdit: Equatable {
    case replaceExercise(id: String, with: Exercise)
    case addExercise(blockID: String, afterID: String?, Exercise)
    case removeExercise(id: String)
    case moveExercise(id: String, blockID: String, position: Int)
    case setSets(exerciseID: String, [WorkSet])
    case addBlock(Block, position: Int?)
    case removeBlock(id: String)
    case updateBlock(id: String, title: String?, note: String?, alternate: Bool?)
    case replaceAll([Block])

    struct Failure: LocalizedError, Equatable {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }

    func apply(to blocks: inout [Block]) throws {
        func find(_ id: String) throws -> (Int, Int) {
            for b in blocks.indices {
                if let e = blocks[b].exercises.firstIndex(where: { $0.id == id }) { return (b, e) }
            }
            throw Failure("No exercise with id \(id). Read the workout again for current ids.")
        }
        func block(_ id: String) throws -> Int {
            guard let i = blocks.firstIndex(where: { $0.id == id }) else { throw Failure("No block with id \(id). Read the workout again for current ids.") }
            return i
        }
        func finished(_ e: Exercise) -> Exercise? {
            var e = e
            e.sets.removeAll { $0.status == .pending }
            return e.sets.isEmpty ? nil : e
        }

        switch self {
        case .replaceExercise(let id, var new):
            let (b, e) = try find(id)
            let old = blocks[b].exercises[e]
            // Same place in the block, same cloth.
            new.cloth = old.cloth
            if let kept = finished(old) {
                if new.id == id { new.id = newID() }
                blocks[b].exercises.replaceSubrange(e...e, with: [kept, new])
            } else {
                blocks[b].exercises[e] = new
            }
        case .addExercise(let blockID, let after, let new):
            let b = try block(blockID)
            if let after {
                let (ab, ae) = try find(after)
                guard ab == b else { throw Failure("Exercise \(after) isn't in block \(blockID).") }
                blocks[b].exercises.insert(new, at: ae + 1)
            } else {
                blocks[b].exercises.append(new)
            }
        case .removeExercise(let id):
            let (b, e) = try find(id)
            if let kept = finished(blocks[b].exercises[e]) { blocks[b].exercises[e] = kept } else { blocks[b].exercises.remove(at: e) }
        case .moveExercise(let id, let blockID, let position):
            let (b, e) = try find(id)
            _ = try block(blockID)
            let ex = blocks[b].exercises.remove(at: e)
            let t = try block(blockID)
            blocks[t].exercises.insert(ex, at: min(max(position, 0), blocks[t].exercises.count))
        case .setSets(let id, let sets):
            let (b, e) = try find(id)
            blocks[b].exercises[e].sets = blocks[b].exercises[e].sets.filter { $0.status != .pending } + sets
        case .addBlock(let new, let position):
            blocks.insert(new, at: min(max(position ?? blocks.count, 0), blocks.count))
        case .removeBlock(let id):
            let b = try block(id)
            let kept = blocks[b].exercises.compactMap(finished)
            if kept.isEmpty { blocks.remove(at: b) } else { blocks[b].exercises = kept }
        case .updateBlock(let id, let title, let note, let alternate):
            let b = try block(id)
            if let title { blocks[b].title = title }
            if let note { blocks[b].note = note }
            if let alternate { blocks[b].alternate = alternate }
        case .replaceAll(let new):
            let kept = blocks.compactMap { b -> Block? in
                var b = b
                b.exercises = b.exercises.compactMap(finished)
                return b.exercises.isEmpty ? nil : b
            }
            blocks = kept + new
        }
        blocks.removeAll { $0.exercises.isEmpty }
        blocks.makeIDsUnique()
        guard blocks.contains(where: { $0.exercises.contains { !$0.sets.isEmpty } }) else { throw Failure("That would leave the workout with no sets.") }
    }
}

extension [Block] {
    /// The coach writes ids by hand sometimes. Duplicates would make one tap mark two sets.
    mutating func makeIDsUnique() {
        var seen = Set<String>()
        for b in indices {
            if !seen.insert(self[b].id).inserted { self[b].id = newID(); seen.insert(self[b].id) }
            for e in self[b].exercises.indices {
                if !seen.insert(self[b].exercises[e].id).inserted { self[b].exercises[e].id = newID(); seen.insert(self[b].exercises[e].id) }
                for s in self[b].exercises[e].sets.indices where !seen.insert(self[b].exercises[e].sets[s].id).inserted {
                    self[b].exercises[e].sets[s].id = newID()
                    seen.insert(self[b].exercises[e].sets[s].id)
                }
            }
        }
    }
}
