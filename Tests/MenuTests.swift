import XCTest
@testable import Coach

final class MenuTests: XCTestCase {
    private let room = CGRect(x: 20, y: 8, width: 362, height: 790), menu = CGSize(width: 272, height: 200)

    private func placed(_ a: CGRect, beside: Bool) -> CGRect { CGRect(origin: MenuPlace.place(menu, by: a, in: room, beside: beside), size: menu) }

    func testAMenuOpensNextToItsButton() {
        let top = CGRect(x: 340, y: 10, width: 48, height: 48), low = CGRect(x: 20, y: 740, width: 48, height: 48)
        XCTAssertEqual(placed(top, beside: false).minY, top.maxY + MenuPlace.gap); XCTAssertEqual(placed(top, beside: false).maxX, room.maxX)
        XCTAssertEqual(placed(low, beside: false).maxY, low.minY - MenuPlace.gap)
    }

    /// Wherever there's any room at all beside what's held, the menu leaves it uncovered.
    func testAHeldPieceStaysInSight() {
        for a in [CGRect(x: 0, y: 500, width: 402, height: 150), CGRect(x: 0, y: 60, width: 402, height: 200), CGRect(x: 300, y: 100, width: 102, height: 600)] {
            let m = placed(a, beside: true)
            XCTAssertFalse(m.intersects(a), "\(a)"); XCTAssertTrue(room.contains(m), "\(a)")
        }
    }

    func testAMenuNeverLeavesTheScreen() {
        for a in [CGRect(x: 0, y: 60, width: 402, height: 700), CGRect(x: 0, y: -300, width: 402, height: 900), CGRect(x: 380, y: 780, width: 60, height: 60)] {
            XCTAssertTrue(room.contains(placed(a, beside: true)), "\(a)"); XCTAssertTrue(room.contains(placed(a, beside: false)), "\(a)")
        }
    }
}
