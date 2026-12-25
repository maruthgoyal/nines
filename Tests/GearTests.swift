import XCTest
import simd
@testable import Coach

/// Bands, chairs, rails and the like, that the coach puts together as it needs.
final class GearTests: XCTestCase {
    private func drill(_ gear: [Drill.Gear], hands: Drill.Hand = .init(at: [0.3, 1.1, 0.3], elbow: [0.4, -0.5, -1])) -> Drill {
        Drill(name: "Test", steps: ["Stand."], keys: [.init(seconds: 2, hands: hands), .init(seconds: 2, spine: 1.4)], gear: gear)
    }
    private func problems(_ d: Drill) throws -> String { DrillCheck.problems(d, try XCTUnwrap(d.movement)).joined(separator: "\n") }

    private func says(_ all: String, _ words: String, line: UInt = #line) { XCTAssertTrue(all.contains(words), "\(words) isn't in: \(all)", line: line) }

    func testEveryKindOfGearSurvivesTheCoachsFormat() throws {
        for m in MovementLibrary.gentle {
            let d = try JSONDecoder().decode(Drill.self, from: JSONEncoder().encode(Drill(m))), back = try XCTUnwrap(d.movement, m.id)
            XCTAssertEqual(back.props, m.props, m.id)
            XCTAssertEqual(d.gear?.compactMap(\.problem), [], m.id)
        }
    }

    /// The node for each piece is made once, so the number of pieces can't change on the way.
    func testABandKeepsItsPiecesAndNeverJumps() {
        for m in MovementLibrary.gentle {
            for case .band(let band) in m.props {
                let first = m.pose(at: 0), n = band.run(first, first.solve()).points.count
                var last = band.run(first, first.solve()).points
                for i in 1...240 {
                    let p = m.pose(at: Double(m.duration) * Double(i) / 240), now = band.run(p, p.solve()).points
                    XCTAssertEqual(now.count, n, m.id)
                    XCTAssertTrue(now.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, m.id)
                    XCTAssertLessThan(zip(now, last).map { simd_distance($0, $1) }.max()!, 0.08, "\(m.id): a jump at \(i)")
                    last = now
                }
            }
        }
    }

    /// A band only works if it's pulled.
    func testBandsGetLongerWithTheEffort() {
        for m in MovementLibrary.gentle {
            for case .band(let band) in m.props {
                let long = m.keys.map { band.length($0.pose) }
                XCTAssertGreaterThan(long.max()!, long.min()! * 1.1, m.id)
            }
        }
    }

    func testALoopGoesAroundBothLegs() {
        let p = MovementLibrary.standing, s = p.solve(), run = Band(path: [.on(.leftKnee), .on(.rightKnee)], loop: true).run(p, s)
        XCTAssertNotNil(run.across); XCTAssertEqual(run.points.first, run.points.last)
        let knees = [s[.shinL].origin.x, s[.shinR].origin.x]
        XCTAssertGreaterThan(run.points.map(\.x).max()!, knees.max()! + 0.05); XCTAssertLessThan(run.points.map(\.x).min()!, knees.min()! - 0.05)
    }

    func testATurnedChairTurnsWhatCanBeBumpedInto() throws {
        // A quarter turn puts the back on the right of the seat instead of behind it.
        let back = try XCTUnwrap(Prop.chair(at: V3(1, 0, 1), turn: 90, seat: 0.45, arms: false).solids.first { $0.name.hasPrefix("back") }), x = back.local(V3(1 - 0.2275, 0.8, 1))
        XCTAssertTrue(x.z > back.low.z && x.z < back.high.z && x.x > back.low.x && x.x < back.high.x)
    }

    func testHandsOnAWallARailOrACaneHoldTheBody() throws {
        let away: (Float) -> Drill.Hand = { .init(at: [0.24, 1.3, 0.562 - $0], elbow: [0.8, -1, -0.2], fingers: [0, 1, 0.08]) }
        var d = drill([.init(type: .wall, at: [0, 0, 0.6])], hands: away(0))
        d.keys![0].hips = [0, 0.95, 0.11]; d.keys![0].lean = 15; d.keys![0].feet = .init(at: [0.1, 0.08, -0.12], knee: [0, 0, 1])
        d.touching = ["hands"]
        XCTAssertEqual(try problems(d), "")
        d.keys![0].hands = away(0.15)
        says(try problems(d), "hands should rest")
        d.keys![0].hands = .init(at: [0.24, 1.3, 0.72], elbow: [0.8, -1, -0.2])
        says(try problems(d), "into the wall")
        // A foot in front of the other, leaning well past them, with a rail to hold.
        let rail = Drill.Gear(type: .rod, path: [.init(at: [-0.6, 1, 0.8]), .init(at: [0.6, 1, 0.8])], radius: 0.02)
        var lean = drill([rail], hands: .init(at: [0.2, 1.04, 0.8], elbow: [0.5, -0.5, -1]))
        lean.keys![0].hips = [0, 0.87, 0.3]; lean.keys![0].lean = 50; lean.touching = ["hands"]
        XCTAssertEqual(try problems(lean), "")
        lean.gear = []
        says(try problems(lean), "fall forward")
    }

    func testABandThroughTheBodyIsCaught() throws {
        let behind = Drill.Gear(type: .band, path: [.init(on: "left_hand"), .init(at: [0, 1.2, -1])])
        says(try problems(drill([behind], hands: .init(at: [0.05, 1.2, 0.3], elbow: [0.6, -0.5, -1]))), "band goes")
    }

    /// A shin is thin, so a band right through it is never very deep.
    func testABandThroughAThinLimbIsCaught() throws {
        let across = Drill.Gear(type: .band, path: [.init(at: [-0.7, 0.3, 0]), .init(on: "left_ankle")])
        says(try problems(drill([across])), "right shin")
    }

    func testGearWithAPieceMissingSaysSo() throws {
        says(try problems(drill([.init(type: .band, path: [.init(on: "left_hand")])])), "at least 2 places")
        says(try problems(drill([.init(type: .band)])), "at least 2 places")
        says(try problems(drill([.init(type: .rod, path: [.init(on: "left_hand"), .init(on: "third_hand")])])), "a part of the body")
        says(try problems(drill([.init(type: .sphere)])), "1 place in path")
    }
}
