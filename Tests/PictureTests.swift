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

    /// Keeping every figure has to stay cheap: this is each exercise once on screen and once as an outline, made the way the app does.
    func testKeptFiguresAreSmall() throws {
        let skin = try XCTUnwrap(FigureScene.skin)
        // What's asked for and not given back. The memory the whole app takes up says little: new figures often fit where something else was before.
        func inUse() -> Int {
            var zones: UnsafeMutablePointer<vm_address_t>?, n: UInt32 = 0, all = 0
            malloc_get_all_zones(mach_task_self_, nil, &zones, &n)
            for i in 0..<Int(n) { if let z = zones.flatMap({ UnsafeMutablePointer<malloc_zone_t>(bitPattern: $0[i]) }) { var s = malloc_statistics_t(); malloc_zone_statistics(z, &s); all += s.size_in_use } }
            return all
        }
        // The middle one of five, as other tests may still be tidying up.
        let shared = SCNScene(), look = FigureLook(.teal, dark: false)
        let each = (0..<5).map { _ in
            let before = inUse()
            var kept: [FigureScene] = []
            for m in MovementLibrary.all { autoreleasepool {
                kept.append(FigureScene(movement: m, look: look, skin: skin))
                kept.append(FigureScene(movement: m, look: look, skin: skin, shot: .stage, detail: .shape, in: shared))
            } }
            return (inUse() - before) / kept.count
        }.sorted()
        print("KEPT \(each.map { $0 / 1024 }) KB each")
        XCTAssertLessThan(each[2], 300 * 1024)
    }

    /// They share how the body hangs on its bones, but not the bones.
    func testEachFigureMovesByItself() async throws {
        let skin = try XCTUnwrap(FigureScene.skin), m = try XCTUnwrap(MovementLibrary.movement("bodyweight-squat")), low = Double(m.duration) * m.hardest
        let made = await Pictures.draw { () -> [Data?] in
            let a = FigureScene(movement: m, look: FigureLook(.teal, dark: false), skin: skin, shot: .stage), b = FigureScene(movement: m, look: FigureLook(.teal, dark: false), skin: skin, shot: .stage)
            func picture(_ s: FigureScene) -> Data? { Pictures.renderer?.scene = s.scene; Pictures.renderer?.pointOfView = s.camera; return Pictures.renderer?.snapshot(atTime: 0, with: CGSize(width: 120, height: 120), antialiasingMode: .none).pngData() }
            a.seek(0); b.seek(low)
            let up = picture(a), down = picture(b)
            a.seek(low)
            return [up, down, picture(a), picture(b)]
        }
        XCTAssertNotNil(made[0]); XCTAssertNotEqual(made[0], made[1]); XCTAssertEqual(made[2], made[1]); XCTAssertEqual(made[3], made[1])
    }

    /// Every barbell has the same plates. They're big once drawn, and they were gone from the picture once without a test to notice.
    func testPlatesAreSharedAndSeen() async throws {
        let skin = try XCTUnwrap(FigureScene.skin), m = try XCTUnwrap(MovementLibrary.movement("deadlift")), n = try XCTUnwrap(MovementLibrary.movement("bench-press"))
        func plates(_ s: FigureScene) -> [SCNGeometry] { var g: [SCNGeometry] = []; s.root.enumerateHierarchy { n, _ in if let x = n.geometry as? SCNShape { g.append(x) } }; return g }
        let look = FigureLook(.teal, dark: false), a = plates(FigureScene(movement: m, look: look, skin: skin)), b = plates(FigureScene(movement: n, look: look, skin: skin))
        XCTAssertEqual(a.count, 4); XCTAssertEqual(Set(a.map(ObjectIdentifier.init)).count, 2); XCTAssertEqual(Set(a.map(ObjectIdentifier.init)), Set(b.map(ObjectIdentifier.init)))
        // An outline's are white, and that leaves the others alone.
        let c = plates(FigureScene(movement: m, look: look, skin: skin, shot: .stage, detail: .shape))
        XCTAssertEqual(c.count, 4); XCTAssertTrue(Set(c.map(ObjectIdentifier.init)).isDisjoint(with: a.map(ObjectIdentifier.init))); XCTAssertEqual(a[0].firstMaterial?.lightingModel, .physicallyBased)
        func width(_ m: Movement) async throws -> Int { let i = await FigureSilhouette.picture(m); return try XCTUnwrap(i?.cgImage).width }
        let bare = Movement(id: "bare-deadlift", name: m.name, aliases: [], primary: [], secondary: [], steps: [], props: [.barbell(plates: false)], keys: m.keys, view: m.view)
        let with = try await width(m), without = try await width(bare)
        XCTAssertGreaterThan(with, without + 20)
    }

    // MARK: Nobody goes missing

    /// How much of a square picture the body alone covers.
    private nonisolated static func cover(_ f: FigureScene, _ r: SCNRenderer) -> Double {
        var others: [SCNNode] = []
        f.root.enumerateHierarchy { n, _ in if n.geometry != nil, n.skinner == nil, !n.isHidden { others.append(n) } }
        others.forEach { $0.isHidden = true }
        defer { others.forEach { $0.isHidden = false } }
        r.scene = f.scene; r.pointOfView = f.camera
        return solid(r.snapshot(atTime: 0, with: CGSize(width: 160, height: 160), antialiasingMode: .none))
    }
    private nonisolated static func solid(_ i: UIImage) -> Double {
        guard let c = i.cgImage else { return 0 }
        let w = 160, h = 160
        var px = [UInt8](repeating: 0, count: w * h)
        CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)?.draw(c, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Double(px.count { $0 > 200 }) / Double(w * h)
    }

    /// The body is there all through every exercise, the ones the coach made too.
    func testEveryFigureIsSeenAllTheWayThrough() async throws {
        let url = try XCTUnwrap(Bundle(for: PictureTests.self).url(forResource: "drills", withExtension: "json"))
        let made = try JSONDecoder().decode([Drill].self, from: Data(contentsOf: url)).compactMap(\.movement), all = MovementLibrary.all + made, skin = try XCTUnwrap(FigureScene.skin)
        XCTAssertGreaterThanOrEqual(made.count, 10)
        let least = await Pictures.draw { all.map { m -> (String, Double) in autoreleasepool {
            guard let r = Pictures.renderer else { return (m.id, 0) }
            let f = FigureScene(movement: m, look: FigureLook(.teal, dark: false), skin: skin, shot: .stage)
            Figures.giveBack(f, "seen")
            f.aim(CGSize(width: 160, height: 160))
            return (m.id, (0..<24).map { f.seek(Double(m.duration) * Double($0) / 24); return Self.cover(f, r) }.min()!)
        } } }
        for (id, x) in least { XCTAssertGreaterThan(x, 0.02, id) }
        print("SEEN \(least.count) exercises, least \(least.min { $0.1 < $1.1 }!)")
    }

    /// The next set started from the Lock Screen. iOS drops what's drawn then, and SceneKit doesn't send a figure's shape and colours
    /// again, so it stayed invisible once the app was open. No figure may be drawn before that.
    @MainActor func testAFigureThatComesUpBehindTheLockScreenWaitsToBeDrawn() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first), m = try XCTUnwrap(MovementLibrary.movement("goblet-squat"))
        let window = UIWindow(windowScene: scene), was = Pictures.isBehind
        defer { window.isHidden = true; Pictures.isBehind = was }
        func find(_ v: UIView) -> SCNView? { (v as? SCNView) ?? v.subviews.lazy.compactMap(find).first }
        Pictures.isBehind = { true }
        window.rootViewController = UIHostingController(rootView: FigureView(movement: m, cloth: .lilac, shot: .stage))
        window.isHidden = false
        let isDrawn = Guarded(wrappedValue: false)
        let outline = Task { let i = await FigureSilhouette.picture(m); isDrawn.wrappedValue = true; return i }
        try await Task.sleep(for: .seconds(0.5))
        let view = try XCTUnwrap(find(window))
        XCTAssertNil(view.scene, "The figure is drawn too early"); XCTAssertFalse(isDrawn.wrappedValue, "The outline is drawn too early")
        Pictures.isBehind = was
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: UIApplication.shared)
        let picture = await outline.value
        XCTAssertGreaterThan(try Self.solid(XCTUnwrap(picture)), 0.1, "The outline is gone")
        let f = try XCTUnwrap(view.delegate as? FigureScene, "The figure never came"), covered = await Pictures.draw { Pictures.renderer.map { Self.cover(f, $0) } ?? 0 }
        XCTAssertTrue(view.scene === f.scene); XCTAssertGreaterThan(covered, 0.02, "The figure is gone")
    }
}
