import XCTest
@testable import Coach

final class PictureTests: XCTestCase {
    /// Two pictures drawn at the same moment could crash the app inside SceneKit, most easily the first two after it starts.
    func testManyPicturesAtOnce() async {
        let made = await withTaskGroup(of: Bool.self) { g in
            for m in MovementLibrary.all { g.addTask(priority: .userInitiated) { await FigureSilhouette.picture(m) != nil } }
            return await g.reduce(into: 0) { $0 += $1 ? 1 : 0 }
        }
        XCTAssertEqual(made, MovementLibrary.all.count)
    }
}
