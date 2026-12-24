import SwiftUI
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

    /// A figure starting on screen holds the main thread until the 3D setup is done, so the setup must never need the main thread.
    @MainActor func testSetUpDoesNotNeedTheMainThread() {
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async { if Pictures.setUp() { done.signal() } }
        XCTAssertEqual(done.wait(timeout: .now() + 30), .success)
    }

    /// Figures starting on screen while pictures are drawn, over and over.
    @MainActor func testFiguresStartWhilePicturesAreDrawn() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        async let pictures = withTaskGroup(of: Bool.self) { g in
            for m in MovementLibrary.all { g.addTask(priority: .userInitiated) { await FigureSilhouette.picture(m) != nil } }
            return await g.reduce(into: 0) { $0 += $1 ? 1 : 0 }
        }
        for m in MovementLibrary.all.prefix(12) {
            window.rootViewController = UIHostingController(rootView: FigureView(movement: m).id(m.id))
            window.isHidden = false
            try await Task.sleep(for: .milliseconds(120))
        }
        let made = await pictures
        XCTAssertEqual(made, MovementLibrary.all.count)
    }
}
