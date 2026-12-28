import SceneKit
import SwiftUI

extension FigureLook {
    init(_ cloth: Cloth, dark: Bool) {
        let h = dark ? cloth.hue.dark : cloth.hue.light
        self.init(stage: SIMD3(Float(h >> 16 & 255), Float(h >> 8 & 255), Float(h & 255)) / 255)
    }
}

/// The figure moving, on a clear background.
struct FigureView: UIViewRepresentable {
    let movement: Movement
    var cloth = Cloth.teal
    var shot = FigureScene.Shot.orbit
    var playing = true
    var speed = 1.0
    /// Holds the movement here instead of playing it, 0 to 1.
    var position: Double?
    /// Told where the figure's feet are, down from the top, 0 to 1.
    var onFloor: ((CGFloat) -> Void)?
    /// Told how far through the movement it is, 0 to 1, a few times a second.
    var onPosition: ((Double) -> Void)?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    final class Holder { var scene: FigureScene?; var key = ""; var pool: String? }
    func makeCoordinator() -> Holder { Holder() }

    final class Canvas: SCNView {
        var onLayout: ((CGSize) -> Void)?
        var onFront: (() -> Void)?
        private var laid = CGSize.zero
        override init(frame: CGRect, options: [String: Any]? = nil) {
            super.init(frame: frame, options: options)
            NotificationCenter.default.addObserver(self, selector: #selector(cameToFront), name: UIApplication.didBecomeActiveNotification, object: nil)
        }
        required init?(coder: NSCoder) { fatalError() }
        @objc private func cameToFront() { onFront?() }
        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.size != laid { laid = bounds.size; onLayout?(laid) }
        }
    }

    func makeUIView(context: Context) -> Canvas {
        let v = Canvas(frame: .zero)
        v.backgroundColor = .clear
        v.antialiasingMode = .multisampling4X
        v.rendersContinuously = true
        v.isPlaying = true
        v.preferredFramesPerSecond = 60
        return v
    }

    func updateUIView(_ v: Canvas, context: Context) {
        let held = context.coordinator
        update(v, held)
        // One that came up behind the Lock Screen gets its figure now.
        v.onFront = { [weak v, weak held] in if let v, let held { update(v, held) } }
    }

    private func update(_ v: Canvas, _ held: Holder) {
        let key = "\(movement.id)-\(cloth)-\(scheme)"
        if held.key != key, !Pictures.isBehind(), let skin = FigureScene.skin {
            Pictures.setUp()
            let pool = "\(key)-\(shot)", old = (scene: held.scene, pool: held.pool)
            let s = Figures.take(movement, pool) { FigureScene(movement: movement, look: FigureLook(cloth, dark: scheme == .dark), skin: skin, shot: shot) }
            let pov = held.scene?.movement.id == movement.id ? v.pointOfView?.simdTransform : nil
            defer { if let o = old.scene, let p = old.pool { Figures.giveBack(o, p) } }
            held.scene = s
            held.pool = pool
            held.key = key
            v.scene = s.scene
            v.delegate = s
            v.pointOfView = s.camera
            aim(s, v.bounds.size)
            if let pov { s.camera.simdTransform = pov }
        }
        v.onLayout = { [weak held] size in if let s = held?.scene { aim(s, size) } }
        let turns = shot == .orbit
        v.allowsCameraControl = turns
        v.isUserInteractionEnabled = turns
        if turns {
            let c = v.defaultCameraController
            c.interactionMode = .orbitTurntable
            // From under the surface there'd be nothing to see.
            c.minimumVerticalAngle = held.scene?.isInWater == true ? 4 : -4
            c.maximumVerticalAngle = 85
            c.inertiaEnabled = true
            if let f = held.scene?.target { c.target = SCNVector3(f) }
        }
        if let s = held.scene {
            s.playing = playing && position == nil && !reduceMotion
            s.speed = speed
            s.onPosition = onPosition.map { run in { p in DispatchQueue.main.async { run(p) } } }
            if let position { s.seek(position * Double(movement.duration)) }
            // Without motion, show the hard part instead of the start.
            else if reduceMotion { s.seek(Double(movement.duration) * 0.55) }
        }
        v.isAccessibilityElement = true
        v.accessibilityLabel = "Demo of \(movement.name)"
    }

    private func aim(_ s: FigureScene, _ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        s.aim(size)
        let line = s.floorLine
        if let onFloor { DispatchQueue.main.async { onFloor(line) } }
    }

    static func dismantleUIView(_ v: Canvas, coordinator: Holder) {
        v.delegate = nil
        v.isPlaying = false
        v.scene = nil
        if let s = coordinator.scene, let p = coordinator.pool { Figures.giveBack(s, p) }
        coordinator.scene = nil
    }
}

/// The figure on its cloth: flat colour, a darker strip of floor.
struct FigureStage: View {
    let movement: Movement?
    let cloth: Cloth
    var playing = true
    /// Room kept clear for controls and the status bar.
    var top: CGFloat = 0
    /// Buttons on top of it, which the figure stays 12 pt clear of all through the movement.
    var corners: ((CGFloat) -> [CGRect])?
    @State private var floor: CGFloat = 0.9
    @State private var room = Room()
    private var swims: Bool { movement?.props.contains { if case .water = $0 { true } else { false } } == true }

    /// Worked out once for each movement and size.
    private final class Room {
        var key = "", value: (top: CGFloat, sides: CGFloat) = (0, 0)
        func find(_ m: Movement, _ size: CGSize, _ top: CGFloat, _ corners: [CGRect]) -> (top: CGFloat, sides: CGFloat) {
            let k = "\(m.id) \(size) \(top)"
            if k != key { key = k; value = Framing.room(for: m, in: size, from: top, corners: corners) }
            return value
        }
    }

    var body: some View {
        GeometryReader { g in
            let place = movement.flatMap { m in corners.map { room.find(m, g.size, top, $0(g.size.width)) } } ?? (top, 0), h = g.size.height - place.top
            ZStack(alignment: .top) {
                cloth.color
                // Water has its own colour, down to the bottom edge.
                if !swims { cloth.floor.frame(height: max(0, h * (1 - floor) + h * 0.045)).frame(maxHeight: .infinity, alignment: .bottom) }
                if let movement {
                    FigureView(movement: movement, cloth: cloth, shot: .stage, playing: playing, onFloor: { floor = $0 })
                        .padding(.top, place.top).padding(.horizontal, place.sides).allowsHitTesting(false)
                }
            }
        }
    }
}

/// Keeps every figure that was made, and shows it again instead of making another.
/// When a node goes away, SceneKit tells every renderer in the app at once, on whichever thread that happened to be, without
/// waiting for one that's in the middle of drawing. The app crashed there: a view let go of an old figure while an outline was
/// being drawn. So no figure ever goes away. They share the body, plates and more, and all outlines are in one scene, which leaves little to keep.
enum Figures {
    nonisolated(unsafe) private static var idle: [String: [FigureScene]] = [:]
    private static let lock = NSLock()

    static func take(_ m: Movement, _ name: String, make: () -> FigureScene) -> FigureScene {
        lock.lock()
        // An exercise the coach makes again after everything was erased can have the name of an old one.
        let i = idle[name]?.lastIndex { $0.movement.looksLike(m) }, had = i.flatMap { idle[name]?.remove(at: $0) }
        lock.unlock()
        had?.reset()
        return had ?? make()
    }

    static func giveBack(_ s: FigureScene, _ name: String) {
        s.onPosition = nil
        lock.lock(); defer { lock.unlock() }
        idle[name, default: []].append(s)
    }
}

private extension Movement {
    func looksLike(_ m: Movement) -> Bool {
        view == m.view && props == m.props && cycles == m.cycles && through == m.through && keys.count == m.keys.count && zip(keys, m.keys).allSatisfy { $0.seconds == $1.seconds && $0.pose == $1.pose }
    }
}

/// Draws 3D pictures off screen, one at a time.
/// SceneKit sets itself up when it first draws, and crashed when two threads got there together. So one small picture
/// is drawn first, and nothing else in 3D starts, on screen or off, until it's done.
enum Pictures {
    private static let queue = DispatchQueue(label: "pictures", qos: .userInitiated)
    /// Swift runs this once. Anyone else who asks meanwhile waits for it.
    private static let isSetUp: Bool = autoreleasepool {
        guard let skin = FigureScene.skin, let r = renderer, let m = MovementLibrary.all.first else { return false }
        let s = FigureScene(movement: m, look: FigureLook(stage: .zero), skin: skin)
        Figures.giveBack(s, "first")
        r.scene = s.scene
        r.pointOfView = s.camera
        _ = r.snapshot(atTime: 0, with: CGSize(width: 64, height: 64), antialiasingMode: .multisampling4X)
        return true
    }

    /// One for all of them, and only for the queue: it never goes away either.
    static let renderer = MTLCreateSystemDefaultDevice().map { SCNRenderer(device: $0) }

    /// Where all the outlines are, for the queue as well.
    static let scene = SCNScene()

    @discardableResult static func setUp() -> Bool { isSetUp }
    /// Ahead of time, so the first figure on screen doesn't have to wait. Only with the app in front: drawing isn't allowed behind.
    static func setUpEarly() { queue.async { setUp() } }

    static func draw<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await inFront()
        return await withCheckedContinuation { c in queue.async { setUp(); c.resume(returning: autoreleasepool(invoking: work)) } }
    }

    /// iOS drops everything an app draws in 3D while it's in the background. For a figure's first drawing that includes its shape and
    /// colours, which SceneKit sends only once, so it stayed invisible from then on. Starting the next set from the Lock Screen did that.
    @MainActor static var isBehind: () -> Bool = { UIApplication.shared.applicationState == .background }

    /// Not a sleep, which is over at once in a task that's been cancelled.
    @MainActor private static func inFront() async {
        while isBehind() {
            await withCheckedContinuation { c in
                nonisolated(unsafe) var watch: NSObjectProtocol?
                watch = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
                    guard let w = watch else { return }
                    watch = nil
                    NotificationCenter.default.removeObserver(w)
                    c.resume()
                }
            }
        }
    }
}

/// Just the shape of an exercise at its hardest point, in one colour.
struct FigureSilhouette: View {
    let movement: Movement
    var color: Color
    @State private var image: UIImage?

    private static var made: [String: UIImage] = [:]

    var body: some View {
        ZStack {
            if let image = image ?? Self.made[movement.id] {
                Image(uiImage: image).renderingMode(.template).resizable().scaledToFit().foregroundStyle(color)
            } else { Color.clear }
        }
        .task(id: movement.id) {
            if let done = Self.made[movement.id] { image = done; return }
            let movement = movement
            await Self.prepare(movement)
            image = Self.made[movement.id]
        }
        .accessibilityHidden(true)
    }

    /// Has it ready, for a picture that's drawn in one go.
    static func prepare(_ m: Movement) async { if made[m.id] == nil { made[m.id] = await picture(m) } }

    nonisolated static func picture(_ m: Movement) async -> UIImage? {
        await Pictures.draw { draw(m) }
    }

    private nonisolated static func draw(_ m: Movement) -> UIImage? {
        guard let skin = FigureScene.skin, let r = Pictures.renderer else { return nil }
        let name = "\(m.id)-shape", s = Figures.take(m, name) { FigureScene(movement: m, look: FigureLook(stage: .zero), skin: skin, shot: .stage, detail: .shape, in: Pictures.scene) }
        s.root.isHidden = false
        defer { s.root.isHidden = true; Figures.giveBack(s, name) }
        s.seek(Double(m.duration) * m.hardest)
        r.scene = s.scene
        r.pointOfView = s.camera
        let big = r.snapshot(atTime: 0, with: CGSize(width: 480, height: 480), antialiasingMode: .multisampling4X)
        // Trim to the figure so it can be placed by its edges.
        guard let c = big.cgImage, let box = c.opaqueBounds, let cut = c.cropping(to: box) else { return big }
        return UIImage(cgImage: cut, scale: big.scale, orientation: .up)
    }
}

private extension CGImage {
    var opaqueBounds: CGRect? {
        var px = [UInt8](repeating: 0, count: width * height)
        guard let c = CGContext(data: &px, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
        c.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
        var l = width, r = -1, t = height, b = -1
        for y in 0..<height { for x in 0..<width where px[y * width + x] > 20 { l = min(l, x); r = max(r, x); t = min(t, y); b = max(b, y) } }
        return r < l ? nil : CGRect(x: l, y: t, width: r - l + 1, height: b - t + 1)
    }
}

extension Exercise {
    /// Its 3D demo, or nil when there's none that matches exactly.
    var demo: Movement? { MovementLibrary.movement(movement) ?? MovementLibrary.match(name: name) ?? sportDemo }

    /// "800 m repeats" is running, whatever it's called. Drills and other strokes have the sport too but move differently, and a wrong demo is worse than none.
    private var sportDemo: Movement? {
        guard let sport, sets.contains(where: { $0.reps == nil && ($0.meters != nil || ($0.seconds ?? 0) >= 60) }) else { return nil }
        let other: Set<Substring> = ["skip", "skips", "skipping", "drill", "drills", "kick", "kicks", "kicking", "knee", "knees", "bound", "bounds", "bounding", "shuffle", "carioca", "backward", "backwards", "retro", "sideways", "side", "lunge", "lunges", "lunging",
            "back", "backstroke", "breast", "breaststroke", "fly", "butterfly", "medley", "im", "pull", "sculling", "sidestroke", "catch", "arm", "arms", "hand", "leg", "legged", "legs", "one", "single", "standing", "heel", "heels", "toe", "toes", "sled", "stairs", "water", "aqua", "pole", "nordic", "carry"]
        guard Set(name.lowercased().split { !$0.isLetter }).isDisjoint(with: other) else { return nil }
        let id = ["running": "running", "walking": "walking", "cycling": "cycling", "swimming": "freestyle-swim", "rowing": "rowing-machine"].first { Sport.same($0.key, sport) }?.value
        return MovementLibrary.movement(id)
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
