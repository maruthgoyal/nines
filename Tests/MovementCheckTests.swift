import XCTest
@testable import Coach

final class MovementCheckTests: XCTestCase {
    /// The limits are only worth something if real exercises stay inside them.
    func testEveryBuiltInExercisePasses() {
        for m in MovementLibrary.all {
            let p = DrillCheck(m).findings
            XCTAssertTrue(p.isEmpty, "\(m.id): " + p.map { "\($0.kind) \($0.amount) \($0.text)" }.joined(separator: " | "))
        }
    }
}
