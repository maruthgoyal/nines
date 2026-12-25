import SceneKit
import SwiftUI
import XCTest
@testable import Coach

final class PictureTests: XCTestCase {
    /// Seen from behind the chair, the body comes and goes behind its back with every repetition.
    func testWhatIsInTheWayDoesNotBlink() throws {
        let skin = try XCTUnwrap(FigureScene.skin)
        for id in ["supported-heel-raise", "pendulum", "supported-mini-squat", "wall-push-up"] {
            var m = try XCTUnwrap(MovementLibrary.movement(id))
            for view: Float in [0, 25, 180] {
                m.view = view
                let f = FigureScene(movement: m, look: FigureLook(.teal, dark: false), skin: skin, shot: .orbit)
                var was = f.outlined, turns = 0
                for i in 0...60 { f.seek(Double(m.duration) * Double(i) / 30); if f.outlined != was { turns += 1; was = f.outlined } }
                XCTAssertLessThanOrEqual(turns, 1, "\(id) from \(view)")
            }
        }
    }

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

    /// Counts the nodes SceneKit says are going away. Any one of them can crash a renderer that's drawing.
    private final class Goodbyes: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        var count: Int { lock.lock(); defer { lock.unlock() }; return n }
        func one() { lock.lock(); n += 1; lock.unlock() }
        private let center = CFNotificationCenterGetLocalCenter()
        init() {
            CFNotificationCenterAddObserver(center, Unmanaged.passUnretained(self).toOpaque(), { _, me, _, _, _ in Unmanaged<Goodbyes>.fromOpaque(me!).takeUnretainedValue().one() },
                                            "kC3DNotificationNodeWillDie" as CFString, nil, .deliverImmediately)
        }
        func stop() { CFNotificationCenterRemoveEveryObserver(center, Unmanaged.passUnretained(self).toOpaque()) }
    }

    private struct Three: View {
        var movements: [Movement], cloth: Cloth, turn: Int
        var body: some View { VStack { ForEach(0..<3, id: \.self) { n in FigureView(movement: movements[n], cloth: cloth).id("\(turn) \(n)") } } }
    }

    /// Three figures on screen, each replaced many times a second, while outlines are drawn behind them and some change color.
    /// Letting go of one figure while another was being drawn crashed the app inside SceneKit, rarely.
    @MainActor func testNoFigureGoesAwayWhileOthersAreDrawn() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene), all = Array(MovementLibrary.all.prefix(20))
        defer { window.isHidden = true }
        let gone = Goodbyes()
        defer { gone.stop() }
        autoreleasepool { _ = SCNNode() }
        try await Task.sleep(for: .seconds(0.3)) // It tells a moment later.
        XCTAssertEqual(gone.count, 1, "It still hears about nodes")
        window.isHidden = false
        let pictures = Task.detached { var n = 0; while !Task.isCancelled { for m in all where !Task.isCancelled { if await FigureSilhouette.picture(m) != nil { n += 1 } } }; return n }
        var host: UIHostingController<Three>?
        for i in 0..<80 {
            // Four at a time stay the same view with another exercise in it.
            let shown = Three(movements: [0, 5, 10].map { all[(i + $0) % all.count] }, cloth: i % 2 == 0 ? .teal : .plum, turn: i / 4)
            if let host { host.rootView = shown } else { host = UIHostingController(rootView: shown); window.rootViewController = host }
            try await Task.sleep(for: .milliseconds(i % 3 == 0 ? 60 : 25))
        }
        window.rootViewController = nil
        host = nil
        pictures.cancel()
        let made = await pictures.value
        XCTAssertGreaterThan(made, 10)
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertEqual(gone.count, 1, "Nodes that went away")
    }

    /// A figure that's used again starts as if it was new.
    @MainActor func testAFigureUsedAgainIsLikeNew() throws {
        let m = try XCTUnwrap(MovementLibrary.movement("goblet-squat")), skin = try XCTUnwrap(FigureScene.skin)
        func make() -> FigureScene { FigureScene(movement: m, look: FigureLook(.teal, dark: false), skin: skin) }
        let a = Figures.take(m, "test", make: make), fresh = make()
        a.playing = false; a.speed = 0.4; a.seek(1.2); a.camera.simdPosition = .zero; a.camera.camera?.fieldOfView = 50
        Figures.giveBack(a, "test")
        let b = Figures.take(m, "test", make: make)
        XCTAssertTrue(a === b)
        XCTAssertTrue(b.playing); XCTAssertEqual(b.speed, 1); XCTAssertEqual(b.camera.camera?.fieldOfView, fresh.camera.camera?.fieldOfView)
        XCTAssertEqual(b.camera.simdTransform, fresh.camera.simdTransform)
        let nodes = { (s: FigureScene) in var t: [simd_float4x4] = []; s.scene.rootNode.enumerateHierarchy { n, _ in if !n.isHidden { t.append(n.simdWorldTransform) } }; return t }
        XCTAssertEqual(nodes(b), nodes(fresh))
        XCTAssertFalse(Figures.take(m, "test", make: make) === b, "One that's on screen isn't shown twice")
        // Same name, other poses.
        var other = m; other.view += 10
        Figures.giveBack(b, "test")
        XCTAssertFalse(Figures.take(other, "test") { FigureScene(movement: other, look: FigureLook(.teal, dark: false), skin: skin) } === b)
    }

    /// Keeping every figure has to stay cheap: this is each exercise once on screen and once as an outline.
    func testKeptFiguresAreSmall() async throws {
        let skin = try XCTUnwrap(FigureScene.skin)
        func memory() -> Int { var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4); _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }; return Int(i.phys_footprint) }
        // It's the whole app's memory, so what the tests before this one set going has to be done first.
        func settled() async throws -> Int {
            var last = memory(), still = 0
            for _ in 0..<100 where still < 5 { try await Task.sleep(for: .milliseconds(100)); let m = memory(); still = abs(m - last) < 200_000 ? still + 1 : 0; last = m }
            return last
        }
        let before = try await settled()
        var kept: [FigureScene] = []
        for m in MovementLibrary.all { autoreleasepool { kept.append(FigureScene(movement: m, look: FigureLook(.teal, dark: false), skin: skin)) } }
        let each = (try await settled() - before) / kept.count
        print("KEPT \(each / 1024) KB each")
        XCTAssertLessThan(each, 300 * 1024)
    }
}
