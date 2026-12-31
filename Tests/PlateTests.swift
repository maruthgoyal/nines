import XCTest
@testable import Coach

final class PlateTests: XCTestCase {
    private let lb = Rack.usual("lb"), kg = Rack.usual("kg")

    private func line(_ w: Double, _ bar: BarLoad = .init(), _ rack: Rack? = nil) -> String? { Loading.of(w, bar: bar, rack: rack ?? lb)?.stack?.line }

    func testTheUsualLoads() {
        XCTAssertEqual(line(45), "Just the bar")
        XCTAssertEqual(line(135), "45 each side")
        XCTAssertEqual(line(155), "45 + 10 each side")
        XCTAssertEqual(line(455), "45 ×4 + 25 each side")
        XCTAssertEqual(line(62.5, .init(), kg), "20 + 1.25 each side")
        XCTAssertEqual(line(100, .init(), kg), "25 + 15 each side")
        XCTAssertEqual(line(95, .init(weight: 35)), "25 + 5 each side")
        XCTAssertEqual(line(90, .init(weight: 0)), "45 each side", "a machine where only the plates count")
        XCTAssertEqual(line(0, .init(weight: 0)), "No plates on")
        XCTAssertEqual(line(35, .init(sides: 1)), "35 on one end")
        XCTAssertEqual(line(35, .init(weight: 45, sides: 1)), "35 on one end", "a landmine counts the plates only, whatever the bar weighs")
        XCTAssertEqual(Loading.next(from: 35, up: true, bar: .init(sides: 1), rack: lb), 37.5)
        XCTAssertNil(Loading.of(50, bar: .noPlates, rack: lb), "dumbbells take no plates")
    }

    func testAWeightThatCannotBeMadeSaysSoWithTheNearest() {
        guard case .cannot(let below, let above)? = Loading.of(132, bar: .init(), rack: lb) else { return XCTFail("132 can't be loaded") }
        XCTAssertEqual(below?.total, 130); XCTAssertEqual(above?.total, 135)
        guard case .cannot(let none, let empty)? = Loading.of(40, bar: .init(), rack: lb) else { return XCTFail("lighter than the bar") }
        XCTAssertNil(none); XCTAssertEqual(empty?.total, 45)
    }

    func testOnlyThePlatesTheyHave() {
        let home = Rack(bar: 45, plates: [.init(weight: 45, pairs: 1), .init(weight: 25, pairs: 1), .init(weight: 10, pairs: 2), .init(weight: 5, pairs: nil)])
        XCTAssertEqual(line(225, .init(), home), "45 + 25 + 10 ×2 each side")
        // The biggest first would leave a gap here: 35 a side is only 25 + 10.
        XCTAssertEqual(line(115, .init(), home), "25 + 10 each side")
        // One pair is two plates when only one end is loaded.
        XCTAssertEqual(line(90, .init(sides: 1), home), "45 ×2 on one end")
        let odd = Rack(bar: 20, plates: [.init(weight: 20, pairs: 1), .init(weight: 15, pairs: 2)])
        XCTAssertEqual(line(80, .init(), odd), "15 ×2 each side", "greedy would stop at 20")
        guard case .cannot(let below, let above)? = Loading.of(200, bar: .init(), rack: odd) else { return XCTFail("more than they own") }
        XCTAssertEqual(below?.total, 120); XCTAssertNil(above)
        XCTAssertEqual(line(45, .init(), Rack(bar: 45, plates: [])), "Just the bar")
    }

    func testEveryLoadAddsUp() {
        for (rack, step) in [(lb, 5.0), (kg, 2.5)] {
            for w in stride(from: rack.bar, through: 700, by: step) {
                guard case .loaded(let s)? = Loading.of(w, bar: .init(), rack: rack) else { XCTFail("\(w)"); continue }
                XCTAssertEqual(rack.bar + 2 * s.plates.reduce(0, +), w, accuracy: 0.001)
                XCTAssertEqual(s.plates, s.plates.sorted(by: >), "\(w)")
            }
        }
    }

    func testPlusAndMinusGoToWeightsThatCanBeLoaded() {
        XCTAssertEqual(Loading.next(from: 135, up: true, bar: .init(), rack: lb), 140)
        XCTAssertEqual(Loading.next(from: 132, up: false, bar: .init(), rack: lb), 130)
        XCTAssertEqual(Loading.next(from: 30, up: true, bar: .init(), rack: lb), 45)
        XCTAssertNil(Loading.next(from: 45, up: false, bar: .init(), rack: lb))
        XCTAssertEqual(Loading.next(from: 45, up: true, bar: .init(), rack: Rack(bar: 45, plates: [.init(weight: 45)])), 135)
    }

    func testWhatToChangeBetweenSets() {
        func stack(_ w: Double) -> PlateStack { Loading.of(w, bar: .init(), rack: lb)!.stack! }
        XCTAssertEqual(stack(135).change(to: stack(155)), "Add 10 each side")
        XCTAssertEqual(stack(155).change(to: stack(135)), "Take 10 off each side")
        XCTAssertEqual(stack(95).change(to: stack(135)), "45 each side", "a swap is the whole line")
        XCTAssertEqual(stack(135).change(to: stack(45)), "Take 45 off each side")
        XCTAssertEqual(stack(135).change(to: stack(135)), "Same plates")
        XCTAssertEqual(stack(155).spoken("lb"), "Load 45 and 10 on each side. 45 pound bar.")
        XCTAssertEqual(stack(455).spoken("lb"), "Load four 45-pound plates and a 25 on each side. 45 pound bar.")
    }

    func testEveryPlateHasItsColour() {
        func paints(_ w: [Double], _ unit: String) -> [PlateLook.Paint] { w.map { PlateLook.of($0, unit).paint } }
        XCTAssertEqual(paints([55, 45, 35, 25, 10, 5, 2.5], "lb"), [.red, .blue, .yellow, .green, .white, .red, .gray])
        XCTAssertEqual(paints([25, 20, 15, 10, 5, 2.5, 1.25], "kg"), [.red, .blue, .yellow, .green, .white, .red, .gray])
        XCTAssertEqual(PlateLook.of(50, "lb"), PlateLook(paint: .gray, width: 50, height: 88), "any other plate is gray, sized like the next lighter one")
        XCTAssertEqual(PlateLook.of(0.5, "kg"), PlateLook(paint: .gray, width: 40, height: 36))
        XCTAssertFalse(lb.plates.contains { $0.weight == 55 }, "55 starts as not owned")
        XCTAssertTrue(PlateLook.sizes("lb").contains(55))
    }

    func testPlansSavedBeforePlatesStillOpen() throws {
        let e = try JSON.decoder.decode(Exercise.self, from: Data(#"{"id":"a","name":"Bench press","sets":[{"reps":5,"weight":100}]}"#.utf8))
        XCTAssertNil(e.bar)
        XCTAssertNil(Profile().bar(for: e), "never guess a bar")
        let p = try JSON.decoder.decode(Profile.self, from: Data(#"{"name":"A","goals":[],"facts":[],"weightUnit":"lb","reliabilityTarget":0.9,"onboarded":true,"committed":true}"#.utf8))
        XCTAssertEqual(p.rack("lb"), lb)
        XCTAssertEqual(try JSON.decoder.decode(Profile.self, from: JSON.encoder.encode(p)), p)
    }
}

@MainActor
final class PlateToolTests: XCTestCase {
    private func box() throws -> Toolbox { Toolbox(store: Store(records: try RecordStore(name: nil)), services: ToolServices()) }

    func testTheCoachSaysHowThingsAreLoaded() async throws {
        let box = try box(), store = box.store
        store.updateProfile { $0.weightUnit = "lb" }
        let saved = await box.call("save_workout", ["workout": ["id": "a", "title": "A", "blocks": [["title": "Main", "role": "main", "exercises": [
            ["name": "Bench press", "bar": ["sides": 2], "sets": [["reps": 5, "weight": 155, "rest": 60], ["reps": 5, "weight": 175]]],
            ["name": "Front squat", "sets": [["reps": 5, "weight": 135]]],
            ["name": "Plank", "sets": [["seconds": 30]]],
        ]]]]])
        XCTAssertFalse(saved.isError, saved.outcome.result.text)
        XCTAssertEqual(store.unknownBars, ["Front squat"])
        XCTAssertTrue(Snapshot(store: store).brief.contains("Loading not known"))
        let known = await box.call("set_bars", ["exercises": [["name": "Front squat", "bar": ["weight": 35, "sides": 2]]]])
        XCTAssertFalse(known.isError, known.outcome.result.text)
        XCTAssertEqual(store.unknownBars, [])
        XCTAssertFalse(Snapshot(store: store).brief.contains("Loading not known"))

        try store.startWorkout(store.workout("a")!)
        var s = store.activeSession!
        XCTAssertEqual(LiveActivityController.state(s, profile: store.profile).plates, "45 + 10 each side")
        let first = s.current!.id
        s.mark(first, .done)
        XCTAssertEqual(store.profile.plateChange(in: s, after: first), "Add 10 each side")
        XCTAssertEqual(LiveActivityController.state(s, profile: store.profile).plateChange, "Add 10 each side")

        let gym = await box.call("set_plates", ["bar": 45, "plates": [["weight": 25], ["weight": 45, "pairs": 2]]])
        XCTAssertFalse(gym.isError, gym.outcome.result.text)
        XCTAssertEqual(store.profile.rack("lb").plates.map(\.weight), [45, 25])
        XCTAssertEqual(gym.outcome.result["cant_load_with_their_plates"]?.array?.compactMap(\.string), ["Bench press 155 lb, nearest 145 or 185", "Bench press 175 lb, nearest 145 or 185"], "the coach is told what can't be loaded")
        XCTAssertNil(LiveActivityController.state(store.activeSession!, profile: store.profile).plates, "155 can't be made any more")
        XCTAssertEqual(store.activeSession!.current!.set.weight, 155, "and the plan's weight is left alone")
    }
}
