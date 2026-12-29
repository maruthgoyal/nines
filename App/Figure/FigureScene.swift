import Foundation
import SceneKit
import simd
#if os(macOS)
import AppKit
typealias SceneColor = NSColor
#else
import UIKit
typealias SceneColor = UIColor
#endif

/// Builds and animates one exercise. Everything is generated: no downloaded models.
final class FigureScene: NSObject, SCNSceneRendererDelegate {
    let scene: SCNScene
    /// Everything this figure is made of.
    let root: SCNNode
    let camera = SCNNode()
    let movement: Movement
    private let shot: Shot, detail: Detail
    /// Where the camera should look: the middle of everything the movement passes through.
    var focus: V3 { framing.focus }
    /// What it looks at and turns around.
    let target: V3
    private var radius: Float { framing.radius }
    var isInWater: Bool { framing.water != nil }
    private let framing: Framing
    // SceneKit draws on a thread of its own, while the app presses pause or drags the thread along.
    @Guarded var playing = true
    @Guarded var speed = 1.0
    @Guarded var onPosition: ((Double) -> Void)?
    @Guarded private var told = 0.0

    /// How much of the scene to draw: the whole demo, or just the shape for a silhouette.
    enum Detail { case full, shape }
    /// Straight on from the side, or free to turn.
    enum Shot { case stage, orbit }

    private var joints: Joints?
    private var boneNodes: [SCNNode] = []
    private var moving: [(SCNNode, (Pose) -> Frame)] = []
    /// Bands, cables and rods, which stretch and turn between two places.
    private var pulled: [(Pose, Skeleton) -> Void] = []
    @Guarded private var clock = 0.0
    @Guarded private var last: TimeInterval?

    static let skin: Skin? = {
        guard let url = Bundle.main.url(forResource: "figure", withExtension: "mesh"), let d = try? Data(contentsOf: url) else { return nil }
        return Skin(data: d)
    }()

    /// In a scene of its own, which takes 200 KB. Those that are never drawn at the same time can be in one together, hidden until it's their turn.
    init(movement: Movement, look style: FigureLook, skin: Skin, shot: Shot = .orbit, detail: Detail = .full, in shared: SCNScene? = nil) {
        scene = shared ?? SCNScene()
        root = shared == nil ? scene.rootNode : SCNNode()
        self.movement = movement
        self.shot = shot
        self.detail = detail
        framing = Framing(movement, shot)
        target = framing.camera(CGSize(width: 1, height: 1)).target
        super.init()
        scene.background.contents = SceneColor.clear
        if shared != nil { root.isHidden = true; scene.rootNode.addChildNode(root) }
        addBody(skin, style)
        // Under a silhouette a mat would only be a line, a wall would swallow the person, and lane lines would strike them through.
        for p in movement.props where detail == .full || framing.water == nil && !p.isPlace { add(p, style) }
        if detail == .full {
            addLights(style)
            if let y = framing.water { addWater(y, style) } else if shot == .orbit { addFloor(style) }
            joints = Joints(movement: movement, scale: radius, middle: target, stage: shot == .stage, in: root)
        } else {
            root.enumerateHierarchy { n, _ in if let g = n.geometry, g.firstMaterial !== Self.white { g.materials = [Self.white] } }
        }
        addCamera()
        apply(movement.pose(at: 0))
    }

    // MARK: Animation

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        defer { last = time }
        guard let last else { return }
        if let eye = renderer.pointOfView { look(from: eye.presentation, over: time - last) }
        guard playing else { return }
        clock += min(time - last, 0.1) * speed
        apply(movement.pose(at: clock))
        if let onPosition, time - told > 0.1 {
            told = time
            onPosition(clock.truncatingRemainder(dividingBy: Double(movement.duration)) / Double(movement.duration))
        }
    }

    /// As it was when it was made, for whoever shows it next.
    func reset() {
        playing = true; speed = 1; onPosition = nil; told = 0; last = nil
        camera.camera?.fieldOfView = Self.angle
        aim(CGSize(width: 1, height: 1))
        for s in screens { s.hidFrom = nil }
        seek(0)
    }
    /// Which of the walls and backs around the body are only an outline now.
    var outlined: [Bool] { screens.map { $0.hidFrom != nil } }

    func seek(_ t: Double) { clock = t; apply(movement.pose(at: t)); look(from: camera) }

    /// Where it's seen from decides which side is near, how long the dashes are, and what's in the way of the body.
    private func look(from eye: SCNNode, over seconds: Double = 1) {
        let node = eye.simdWorldTransform, at = V3(node.columns.3.x, node.columns.3.y, node.columns.3.z)
        let t = tan(Float(eye.camera?.fieldOfView ?? Self.angle) * .pi / 360)
        joints?.look(body, node, tan: t, height: height)
        if let water { let d = at - water.simdPosition; if hypot(d.x, d.z) > 0.01 { water.simdOrientation = simd_quatf(angle: atan2(d.x, d.z), axis: V3(0, 1, 0)) } }
        for s in screens { s.look(from: at, body, seconds) }
    }
    @Guarded private var body = Pose.bind.solve()
    @Guarded private var height: Float = 1
    private var water: SCNNode?, screens: [Backdrop] = []

    private func apply(_ pose: Pose) {
        let s = pose.solve()
        // Better a moment behind than gone.
        guard s.isReal else { return }
        body = s
        joints?.follow(s)
        for (n, f) in zip(boneNodes, s.bones) { n.simdTransform = f.matrix }
        for (n, f) in moving { let f = f(pose); if f.isReal { n.simdTransform = f.matrix } }
        pulled.forEach { $0(pose, s) }
    }

    // MARK: Body

    /// The body's shape is the same in every scene, so they share it. That goes for how it hangs on its bones too: a skinner made
    /// from scratch takes its own copy of that, 400 KB, while a copy of a skinner shares it and only needs bones of its own.
    private struct Shape { var size: Int, positions, normals: SCNGeometrySource, element: SCNGeometryElement, skinner: SCNSkinner, bones: SCNNode }
    nonisolated(unsafe) private static var shape: Shape?
    private static let shapeLock = NSLock()

    private static func shape(_ skin: Skin) -> Shape {
        shapeLock.lock(); defer { shapeLock.unlock() }
        if let shape, shape.size == skin.positions.count { return shape }
        func source<T>(_ a: [T], _ semantic: SCNGeometrySource.Semantic, _ n: Int, _ stride: Int, float: Bool = true, bytes: Int = 4) -> SCNGeometrySource {
            SCNGeometrySource(data: a.withUnsafeBytes { Data($0) }, semantic: semantic, vectorCount: a.count, usesFloatComponents: float, componentsPerVector: n, bytesPerComponent: bytes, dataOffset: 0, dataStride: stride)
        }
        let positions = source(skin.positions, .vertex, 3, 16), normals = source(skin.normals, .normal, 3, 16), element = SCNGeometryElement(indices: skin.indices, primitiveType: .triangles)
        let root = SCNNode(), inverse = Pose.bind.solve().bones.map { NSValue(scnMatrix4: SCNMatrix4($0.matrix.inverse)) }
        let skinner = SCNSkinner(baseGeometry: SCNGeometry(sources: [positions, normals], elements: [element]), bones: bones(in: root), boneInverseBindTransforms: inverse,
                                 boneWeights: source(skin.weights, .boneWeights, 4, 16), boneIndices: source(skin.joints, .boneIndices, 4, 4, float: false, bytes: 1))
        skinner.skeleton = root
        let made = Shape(size: skin.positions.count, positions: positions, normals: normals, element: element, skinner: skinner, bones: root)
        shape = made
        return made
    }

    /// Named, so that a copied skinner finds its own.
    private static func bones(in root: SCNNode) -> [SCNNode] {
        Bone.allCases.map { b in let n = SCNNode(); n.name = "\(b)"; root.addChildNode(n); return n }
    }

    private func addBody(_ skin: Skin, _ look: FigureLook) {
        let shape = Self.shape(skin)
        let g = SCNGeometry(sources: [shape.positions, shape.normals], elements: [shape.element])
        let m = material(look.body, rough: Double(look.roughness))
        g.materials = [m]

        boneNodes = Self.bones(in: root)
        let skinner = shape.skinner.copy() as! SCNSkinner, body = SCNNode(geometry: g)
        skinner.skeleton = root
        body.skinner = skinner
        // Skinned bounds don't follow the pose; without this the body can vanish when zoomed in.
        body.boundingBox = (SCNVector3(-3, -3, -3), SCNVector3(3, 3, 3))
        root.addChildNode(body)
    }

    // MARK: Equipment

    private func material(_ c: SIMD3<Float>, rough: Double, metal: Double = 0) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = SceneColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
        m.roughness.contents = rough
        m.metalness.contents = metal
        return m
    }
    private func node(_ g: SCNGeometry, _ m: SCNMaterial, at p: V3 = .zero, along axis: V3? = nil) -> SCNNode {
        g.materials = [m]
        let n = SCNNode(geometry: g)
        n.simdPosition = p
        if let axis { n.simdOrientation = simd_quatf(from: V3(0, 1, 0), to: simd_normalize(axis)) }
        return n
    }
    private func rod(_ r: CGFloat, _ h: CGFloat) -> SCNCylinder { let c = SCNCylinder(radius: r, height: h); c.radialSegmentCount = 36; return c }
    /// A plate: a turned profile with soft edges. Its shape takes 250 KB once it's drawn and there are four on every barbell, so all of
    /// the same size and colour are one, with its material. Nobody may change it, as others may be drawing it.
    private func disc(_ r: CGFloat, _ look: FigureLook) -> SCNNode {
        Self.shapeLock.lock(); defer { Self.shapeLock.unlock() }
        let kind = Disc(radius: r, color: detail == .full ? look.rubber : nil)
        if let d = Self.discs[kind] { return SCNNode(geometry: d) }
        let path = CGMutablePath()
        path.addEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        #if os(macOS)
        let bezier = NSBezierPath(cgPath: path)
        #else
        let bezier = UIBezierPath(cgPath: path)
        #endif
        bezier.flatness = 0.002
        let s = SCNShape(path: bezier, extrusionDepth: 0.036)
        s.chamferRadius = 0.036 * 0.22
        s.materials = [detail == .full ? material(look.rubber, rough: 0.7) : Self.white]
        Self.discs[kind] = s
        return SCNNode(geometry: s)
    }
    private struct Disc: Hashable { var radius: CGFloat, color: SIMD3<Float>? }
    nonisolated(unsafe) private static var discs: [Disc: SCNShape] = [:]
    /// What outlines are drawn in.
    nonisolated(unsafe) private static let white = flat(.white)

    /// `long` is for a bar without plates: a cable's is only a little wider than the grip.
    private func barbell(_ look: FigureLook, plates: Bool, long: Float = 0.95) -> SCNNode {
        let n = SCNNode(), x = V3(1, 0, 0)
        let steel = material(look.metal, rough: 0.3, metal: 0.75)
        n.addChildNode(node(rod(0.0135, plates ? 1.5 : CGFloat(long)), steel, along: x))
        guard plates else { return n }
        for s: Float in [1, -1] {
            n.addChildNode(node(rod(0.024, 0.24), steel, at: V3(0.68 * s, 0, 0), along: x))
            for (off, r) in [(Float(0.60), CGFloat(0.21)), (0.645, 0.165)] {
                let d = disc(r, look)
                d.simdPosition = V3(off * s, 0, 0)
                d.simdOrientation = simd_quatf(angle: .pi / 2, axis: V3(0, 1, 0))
                n.addChildNode(d)
            }
        }
        return n
    }

    private func dumbbell(_ look: FigureLook, along axis: V3) -> SCNNode {
        let n = SCNNode(), inner = SCNNode()
        let steel = material(look.metal, rough: 0.3, metal: 0.75), rubber = material(look.rubber, rough: 0.7)
        inner.addChildNode(node(rod(0.014, 0.2), steel))
        for s: Float in [1, -1] {
            let g = SCNCylinder(radius: 0.05, height: 0.075)
            g.radialSegmentCount = 6
            inner.addChildNode(node(g, rubber, at: V3(0, 0.095 * s, 0)))
        }
        inner.simdOrientation = simd_quatf(from: V3(0, 1, 0), to: simd_normalize(axis))
        n.addChildNode(inner)
        return n
    }

    private func kettlebell(_ look: FigureLook) -> SCNNode {
        let n = SCNNode(), iron = material(look.rubber, rough: 0.5, metal: 0.2)
        let ball = SCNSphere(radius: 0.095)
        ball.segmentCount = 48
        n.addChildNode(node(ball, iron, at: V3(0, -0.15, 0)))
        let handle = SCNTorus(ringRadius: 0.062, pipeRadius: 0.0145)
        handle.ringSegmentCount = 48
        let h = node(handle, iron, at: V3(0, -0.045, 0))
        h.simdOrientation = simd_quatf(angle: .pi / 2, axis: V3(1, 0, 0))
        n.addChildNode(h)
        return n
    }

    private func pad(_ size: V3, _ look: FigureLook) -> SCNNode {
        node(SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: CGFloat(min(size.y, size.z) * 0.35)), material(look.pad, rough: 0.75))
    }
    private func leg(_ look: FigureLook, _ at: V3, _ height: Float) -> SCNNode {
        node(SCNBox(width: 0.045, height: CGFloat(height), length: 0.045, chamferRadius: 0.01), material(look.metal, rough: 0.35, metal: 0.6), at: V3(at.x, height / 2, at.z))
    }

    /// One node for each straight piece of a band, thinner the further it's pulled.
    private func band(_ b: Band, _ look: FigureLook) {
        let m = material(look.band, rough: 0.8), rest = movement.keys.map { b.length($0.pose) }.min() ?? 1, first = movement.keys[0].pose, flat = b.run(first, first.solve()).across != nil
        let parts = zip(b.run(first, first.solve()).points, b.run(first, first.solve()).points.dropFirst()).map { _ in node(flat ? SCNBox(width: 0.045, height: 1, length: 0.005, chamferRadius: 0.002) : rod(0.012, 1), m) }
        parts.forEach(root.addChildNode)
        pulled.append { p, s in
            let r = b.run(p, s), long = zip(r.points, r.points.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }, thin = simd_clamp((rest / max(long, 1e-3)).squareRoot(), 0.8, 1)
            for (n, (x, y)) in zip(parts, zip(r.points, r.points.dropFirst())) {
                let d = y - x, l = max(simd_length(d), 1e-4), up = d / l
                n.simdPosition = (x + y) / 2
                if let a = r.across {
                    let side = simd_normalize(a - up * simd_dot(a, up))
                    n.simdOrientation = simd_quatf(simd_float3x3(side, up, simd_cross(side, up)))
                } else { n.simdOrientation = simd_quatf(from: V3(0, 1, 0), to: up) }
                // A touch long, so the pieces meet around a curve.
                n.simdScale = V3(flat ? 1 : thin, l * (flat ? 1.05 : 1), flat ? 1 : thin)
            }
        }
        for at in b.path where at.part == nil { root.addChildNode(node(rod(0.03, 0.03), material(look.metal, rough: 0.3, metal: 0.75), at: at.at, along: V3(1, 0, 0))) }
    }

    /// Lays a piece that's one metre long from one place to the other.
    private static func lay(_ n: SCNNode, _ a: V3, _ b: V3) {
        let d = b - a, l = max(simd_length(d), 1e-4)
        n.simdPosition = a + d / 2
        n.simdOrientation = simd_quatf(from: V3(0, 1, 0), to: d / l)
        n.simdScale = V3(1, l, 1)
    }

    private func cable(_ c: Cable, _ look: FigureLook) {
        let steel = material(look.metal, rough: 0.3, metal: 0.75), dark = material(look.rubber, rough: 0.7), first = movement.keys[0].pose, r = c.run(first, first.solve()), rope = c.end == .rope
        func piece(_ g: SCNGeometry, _ m: SCNMaterial) -> SCNNode { let n = node(g, m); root.addChildNode(n); return n }
        let line = piece(rod(0.0045, 1), steel)
        let soft = r.soft.map { _ in piece(rod(rope ? 0.012 : 0.006, 1), rope ? material(look.band, rough: 0.9) : dark) }
        // The first of a close handle are its two grips, and the rest is the frame between them.
        let hard = r.hard.indices.map { i in c.end == .cuff ? piece(rod(0.053, 1), material(look.band, rough: 0.9)) : piece(rod(c.end == .closeHandle && i > 1 ? 0.007 : 0.0145, 1), steel) }
        let ends = r.ends.map { _ in piece(SCNSphere(radius: 0.021), dark) }
        pulled.append { p, s in
            let r = c.run(p, s)
            Self.lay(line, r.line.0, r.line.1)
            for (n, x) in zip(soft, r.soft) { Self.lay(n, x.0, x.1) }
            for (n, x) in zip(hard, r.hard) { Self.lay(n, x.0, x.1) }
            for (n, x) in zip(ends, r.ends) { n.simdPosition = x }
        }
        root.addChildNode(node(rod(0.045, 0.03), steel, at: c.from, along: V3(1, 0, 0)))
        // A low pulley sits on a post. A high one hangs from a column that stands clear of the body.
        guard let foot = movement.column(c) else { if c.from.y > 0.1 { root.addChildNode(leg(look, V3(c.from.x, 0, c.from.z + 0.07), c.from.y + 0.06)) }; return }
        let frame = material(look.metal, rough: 0.35, metal: 0.6), top = c.from.y + 0.07, along = V3(c.from.x, 0, c.from.z) - foot, far = simd_length(along), sideways = abs(along.x) > abs(along.z)
        root.addChildNode(node(SCNBox(width: 0.06, height: CGFloat(top + 0.03), length: 0.06, chamferRadius: 0.01), frame, at: foot + V3(0, (top + 0.03) / 2, 0)))
        root.addChildNode(node(SCNBox(width: sideways ? 0.09 : 0.5, height: 0.04, length: sideways ? 0.5 : 0.09, chamferRadius: 0.01), frame, at: foot + V3(0, 0.02, 0)))
        root.addChildNode(node(SCNBox(width: CGFloat(sideways ? far : 0.05), height: 0.05, length: CGFloat(sideways ? 0.05 : far), chamferRadius: 0.01), frame, at: foot + along / 2 + V3(0, top, 0)))
        root.addChildNode(node(rod(0.006, 0.07), steel, at: c.from + V3(0, 0.035, 0)))
    }

    /// A block this high is a counter or a wall.
    private static let counter: Float = 0.6

    private func add(_ p: Prop, _ look: FigureLook) {
        func follow(_ n: SCNNode, _ at: Spot, _ turn: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)) {
            root.addChildNode(n)
            pulled.append { p, s in n.simdPosition = at.point(p, s); n.simdOrientation = turn }
        }
        func track(_ n: SCNNode, _ f: @escaping (Pose) -> Frame) { root.addChildNode(n); moving.append((n, f)) }
        func middle(_ p: Pose) -> V3 { (p.handL.at + p.handR.at) / 2 }
        let level = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        switch p {
        case .barbell(let plates):
            let grip = movement.keys.map { simd_distance($0.pose.handL.at, $0.pose.handR.at) }.max() ?? 0.5, isPulled = movement.props.contains { if case .cable = $0 { true } else { false } }
            track(barbell(look, plates: plates, long: isPulled ? grip + 0.2 : 0.95)) { Frame(origin: middle($0), rotation: level) }
        case .barbellOnBack:
            track(barbell(look, plates: true)) { Frame(origin: middle($0), rotation: level) }
        case .barbellOnHips:
            track(barbell(look, plates: true)) { Frame(origin: $0.pelvisFrame.point(V3(0, 0.03, 0.13)), rotation: level) }
        case .dumbbells, .dumbbell:
            // The handle runs through the fist, whichever way that is.
            for left in [true, false] {
                if case .dumbbell(_, let one) = p, one != left { continue }
                let n = dumbbell(look, along: V3(0, 0, 1))
                root.addChildNode(n)
                pulled.append { p, s in n.simdPosition = left ? p.handL.at : p.handR.at; n.simdOrientation = s[left ? .handL : .handR].rotation }
            }
        case .ball:
            let b = SCNSphere(radius: 0.12)
            b.segmentCount = 48
            track(node(b, material(look.rubber, rough: 0.8))) { Frame(origin: middle($0), rotation: level) }
        case .box(let at, let size, let isPad):
            if isPad {
                let n = pad(V3(size.x, 0.075, size.z), look)
                n.simdPosition = V3(at.x, size.y - 0.0375, at.z)
                root.addChildNode(n)
                for x: Float in [-1, 1] { for z: Float in [-1, 1] { root.addChildNode(leg(look, V3(at.x + x * max(0.03, size.x / 2 - 0.06), 0, at.z + z * max(0.03, size.z / 2 - 0.1)), max(0.02, size.y - 0.075))) } }
            } else {
                let n = node(SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: 0.012), material(size.y >= Self.counter ? look.wall : look.pad, rough: 0.8), at: V3(at.x, size.y / 2, at.z))
                root.addChildNode(n)
                if size.y >= Self.counter { screens.append(Backdrop(n, size, look)) }
            }
        case .kettlebell(let left):
            track(kettlebell(look)) { pose in
                let m = left.map { $0 ? pose.handL.at : pose.handR.at } ?? middle(pose), s = left.map { pose.shoulder($0 ? 1 : -1) } ?? (pose.shoulder(1) + pose.shoulder(-1)) / 2
                return Frame(origin: m, rotation: simd_quatf(from: V3(0, -1, 0), to: simd_normalize(m - s)))
            }
        case .goblet:
            track(dumbbell(look, along: V3(0, 1, 0)), \.goblet)
        case .bench(let from, let to, let top):
            let n = pad(V3(0.29, 0.075, to - from), look)
            n.simdPosition = V3(0, top - 0.0375, (from + to) / 2)
            root.addChildNode(n)
            for z in [from + 0.12, to - 0.12] { for x: Float in [-0.1, 0.1] { root.addChildNode(leg(look, V3(x, 0, z), top - 0.075)) } }
        case .benchAcross(let z, let top):
            let n = pad(V3(0.95, 0.075, 0.29), look)
            n.simdPosition = V3(0, top - 0.0375, z)
            root.addChildNode(n)
            for x: Float in [-0.36, 0.36] { for d: Float in [-0.1, 0.1] { root.addChildNode(leg(look, V3(x, 0, z + d), top - 0.075)) } }
        case .incline(let hinge, let angle):
            let seat = pad(V3(0.29, 0.075, 0.3), look)
            seat.simdPosition = hinge + V3(0, -0.0375, 0.13)
            let back = SCNNode()
            back.simdPosition = hinge + V3(0, -0.0375, 0)
            back.simdOrientation = simd_quatf(angle: angle * .pi / 180, axis: V3(1, 0, 0))
            let b = pad(V3(0.29, 0.075, 0.82), look)
            b.simdPosition = V3(0, 0, -0.4)
            back.addChildNode(b)
            root.addChildNode(seat)
            root.addChildNode(back)
            let a = angle * .pi / 180
            for (z, h) in [(hinge.z + 0.2, hinge.y - 0.075), (hinge.z - 0.5 * cos(a), hinge.y + 0.5 * sin(a) - 0.065)] { for x: Float in [-0.1, 0.1] { root.addChildNode(leg(look, V3(x, 0, z), h)) } }
        case .overheadBar(let y, let z):
            let steel = material(look.metal, rough: 0.3, metal: 0.75)
            root.addChildNode(node(rod(0.0155, 1.3), steel, at: V3(0, y, z), along: V3(1, 0, 0)))
            for x: Float in [-0.65, 0.65] { root.addChildNode(node(rod(0.02, CGFloat(y)), steel, at: V3(x, y / 2, z))) }
        case .landmine(let from, let hand):
            let n = SCNNode(), steel = material(look.metal, rough: 0.3, metal: 0.75)
            n.addChildNode(node(rod(0.0135, 1.8), steel, at: V3(0, 0.9, 0)))
            n.addChildNode(node(rod(0.024, 0.42), steel, at: V3(0, 1.97, 0)))
            for (y, r) in [(Float(1.79), CGFloat(0.21)), (1.835, 0.165)] {
                let d = disc(r, look)
                d.simdPosition = V3(0, y, 0)
                d.simdOrientation = simd_quatf(angle: .pi / 2, axis: V3(1, 0, 0))
                n.addChildNode(d)
            }
            track(n) { p in
                let h = hand == "left" ? p.handL.at : hand == "right" ? p.handR.at : middle(p)
                return Frame(origin: from, rotation: simd_quatf(from: V3(0, 1, 0), to: simd_normalize(h - from)))
            }
        case .cable(let c): cable(c, look)
        case .footplate(let ankle, let pitch):
            // Against the soles, on two struts and a rail back to the seat.
            let turn = simd_quatf(angle: pitch * .pi / 180, axis: V3(1, 0, 0)), at = ankle + turn.act(V3(0, -Body.ankle - 0.012, 0.05))
            let n = node(SCNBox(width: 0.46, height: 0.024, length: 0.32, chamferRadius: 0.01), material(look.pad, rough: 0.8), at: at)
            n.simdOrientation = turn
            root.addChildNode(n)
            for x: Float in [-0.15, 0.15] { let p = at + turn.act(V3(0, -0.02, 0)); root.addChildNode(leg(look, V3(x, 0, p.z + 0.02), p.y)) }
            root.addChildNode(node(SCNBox(width: 0.06, height: 0.04, length: CGFloat(at.z + 0.6), chamferRadius: 0.01), material(look.metal, rough: 0.35, metal: 0.6), at: V3(0, 0.02, (at.z + 0.6) / 2 - 0.13)))
        case .wall(let z):
            // The hands on one in front of the body show through.
            let size = V3(1.7, 1.75, 0.05), n = node(SCNBox(width: 1.7, height: 1.75, length: 0.05, chamferRadius: 0.02), material(look.wall, rough: 0.9), at: V3(0, 0.875, z + (z > 0 ? 0.025 : -0.025)))
            if z > 0 { n.castsShadow = false }
            root.addChildNode(n)
            screens.append(Backdrop(n, size, look, full: z > 0 ? 0.7 : 1))
        case .step(let z, let h):
            let n = pad(V3(0.6, h, 0.24), look)
            n.simdPosition = V3(0, h / 2, z + 0.1)
            root.addChildNode(n)
        case .mat:
            let n = node(SCNBox(width: 0.75, height: 0.012, length: 2.1, chamferRadius: 0.006), material(look.pad, rough: 0.95), at: V3(0, 0.0, 0))
            if movement.liesSideways { n.simdOrientation = simd_quatf(angle: .pi / 2, axis: V3(0, 1, 0)) }
            root.addChildNode(n)
        case .chair(let at, let turn, let seat, let arms):
            let n = SCNNode()
            for x in Prop.Chair.parts(seat: seat, arms: arms) {
                let part = node(SCNBox(width: CGFloat(x.size.x), height: CGFloat(x.size.y), length: CGFloat(x.size.z), chamferRadius: CGFloat(x.size.min()) * 0.35), x.soft ? material(look.pad, rough: 0.75) : material(look.metal, rough: 0.35, metal: 0.6), at: x.at)
                n.addChildNode(part)
                if x.name == "back of the chair" { screens.append(Backdrop(part, x.size, look, legsOnly: true)) }
            }
            n.simdPosition = at
            n.simdOrientation = simd_quatf(angle: turn * .pi / 180, axis: V3(0, 1, 0))
            root.addChildNode(n)
        case .band(let b): band(b, look)
        case .rod(let from, let to, let r):
            let n = node(rod(CGFloat(r), 1), material(look.metal, rough: 0.3, metal: 0.75))
            root.addChildNode(n)
            // One that stands in the room only has to be put there once.
            if from.part == nil, to.part == nil { Self.lay(n, from.at, to.at) } else { pulled.append { p, s in Self.lay(n, from.point(p, s), to.point(p, s)) } }
        case .disc(let at, let axis, let r): follow(node(rod(CGFloat(r), 0.03), material(look.rubber, rough: 0.7)), at, simd_quatf(from: V3(0, 1, 0), to: simd_normalize(axis)))
        case .sphere(let at, let r, let to):
            let b = SCNSphere(radius: CGFloat(r))
            // The floats on a lane rope are tiny and there are dozens.
            b.segmentCount = r < 0.05 ? 12 : 48
            let n = node(b, material(look.metal, rough: 0.8))
            guard let to else { return follow(n, at) }
            root.addChildNode(n)
            pulled.append { p, s in
                // Between the skin on either side. What it loses in width it gains all round.
                let a = at.point(p, s), b = to.point(p, s), d = b - a, long = max(simd_length(d), 1e-4)
                let half = max(0.3 * r, (long - (at.round(p, s)?.thick ?? 0) - (to.round(p, s)?.thick ?? 0)) / 2), thin = min(1, half / r)
                n.simdPosition = (a + b) / 2
                n.simdOrientation = simd_quatf(from: V3(0, 1, 0), to: d / long)
                n.simdScale = V3(1 / thin.squareRoot(), thin, 1 / thin.squareRoot())
            }
        case .ring(let at, let axis, let r):
            let t = SCNTorus(ringRadius: CGFloat(r), pipeRadius: 0.013)
            t.ringSegmentCount = 96
            follow(node(t, material(look.metal, rough: 0.3, metal: 0.75)), at, simd_quatf(from: V3(0, 1, 0), to: simd_normalize(axis)))
        case .water: break
        case .block(let at, let size, let turn, let slope):
            let tall = at.part == nil && at.at.y + size.y / 2 >= Self.counter, n = node(SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: CGFloat(size.min()) * 0.25), material(tall ? look.wall : look.pad, rough: 0.8))
            if tall { screens.append(Backdrop(n, size, look)) }
            follow(n, at, Prop.turned(turn, slope))
        }
    }

    // MARK: Light, floor, camera

    static func flat(_ c: SceneColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = c
        return m
    }

    private func addLights(_ look: FigureLook) {
        func light(_ type: SCNLight.LightType, _ intensity: Float, from: V3) -> SCNNode {
            let n = SCNNode()
            n.light = SCNLight()
            n.light!.type = type
            n.light!.intensity = CGFloat(intensity)
            n.simdPosition = focus + from
            n.simdLook(at: focus)
            root.addChildNode(n)
            return n
        }
        let key = light(.directional, look.key, from: V3(-2.2, 4.2, 2.2)).light!
        key.castsShadow = true
        key.shadowMode = .forward
        key.shadowSampleCount = 24
        key.shadowRadius = 9
        key.shadowMapSize = CGSize(width: 2048, height: 2048)
        key.shadowColor = SceneColor(white: 0, alpha: CGFloat(look.shadow))
        key.orthographicScale = CGFloat(radius * 1.8)
        _ = light(.directional, look.rim, from: V3(2.4, 2.4, -2.8))
        _ = light(.directional, look.fill, from: V3(-3, 1.2, -1.5))
        _ = light(.ambient, look.ambient, from: V3(0, 3, 0))
    }

    /// A round of darker cloth to stand on.
    private func addFloor(_ look: FigureLook) {
        let c = SceneColor(red: CGFloat(look.floor.x), green: CGFloat(look.floor.y), blue: CGFloat(look.floor.z), alpha: 1)
        // Right under the soles, or they seem to float over their shadow. A mat lies on it.
        let floor: Float = movement.props.contains(.mat) ? -0.008 : -0.001
        let rug = rod(CGFloat(radius * 1.25), 0.004)
        rug.radialSegmentCount = 120
        let n = node(rug, Self.flat(c), at: V3(focus.x, floor - 0.004, focus.z))
        n.castsShadow = false
        root.addChildNode(n)
        let m = SCNMaterial()
        m.lightingModel = .shadowOnly
        let shade = node(rod(CGFloat(radius * 1.25), 0.001), m, at: V3(focus.x, floor, focus.z))
        shade.castsShadow = false
        root.addChildNode(shade)
    }

    /// A see-through sheet that starts a little behind the swimmer and comes all the way to the camera, so from any side it fills
    /// the picture from the surface down. Its far edge is the waterline.
    private func addWater(_ y: Float, _ look: FigureLook) {
        let c = SceneColor(red: CGFloat(look.band.x), green: CGFloat(look.band.y), blue: CGFloat(look.band.z), alpha: 1), m = Self.flat(c)
        m.transparency = 0.14
        m.isDoubleSided = true
        m.writesToDepthBuffer = false
        let n = SCNNode(), sheet = node(SCNBox(width: 60, height: 0.002, length: 30, chamferRadius: 0), m, at: V3(0, 0, 15 - 1.6))
        n.simdPosition = V3(focus.x, y, focus.z)
        sheet.castsShadow = false
        sheet.renderingOrder = 10
        n.addChildNode(sheet)
        root.addChildNode(n)
        water = n
    }

    private static let angle: CGFloat = 28

    private func addCamera() {
        let c = SCNCamera()
        c.fieldOfView = Self.angle
        c.zNear = 0.05
        c.zFar = 40
        c.wantsHDR = false
        camera.camera = c
        root.addChildNode(camera)
        aim(CGSize(width: 1, height: 1))
    }

    /// Steps back far enough for the whole movement to fit a view of this shape.
    func aim(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let c = framing.camera(size), t = c.tan
        height = Float(size.height)
        screens.forEach { $0.line(c.point) }
        camera.simdTransform = c.node
        look(from: camera)
        let v = camera.simdTransform.inverse * SIMD4(focus.x, framing.water ?? 0, focus.z, 1)
        floorLine = CGFloat(0.5 - v.y / -v.z / t / 2)
    }
    /// One hand up close, for judging a grip. The camera stays there until the next `aim`.
    func closeUp(left: Bool, at t: Double, of m: Movement) {
        seek(t)
        let p = m.pose(at: t), hand = left ? p.handL.at : p.handR.at
        camera.simdPosition = hand + simd_normalize(V3(left ? 0.75 : -0.75, 0.35, 0.65)) * 0.95
        camera.simdLook(at: hand)
    }
    /// Where the floor meets the figure's feet, or the surface of the water, down from the top of the view, 0 to 1.
    private(set) var floorLine: CGFloat = 0.9
}

extension FigureScene {
    /// The line ends at what the hand holds, or at the wrist when the hand lies flat: a dot at the fingertips would make a straight arm look bent.
    static func lineEnd(_ s: Skeleton, _ elbow: Bone, _ hand: Bone) -> V3 {
        let wrist = s[hand].origin, grip = s[hand].point(V3(0, -Body.grip, 0)), out = simd_normalize(grip - wrist)
        let bent = acos(simd_clamp(simd_dot(out, simd_normalize(wrist - s[elbow].origin)), -1, 1)) * 180 / .pi
        let low = 1 - simd_smoothstep(0.07, 0.12, max(grip.y, wrist.y)), level = 1 - simd_smoothstep(0.3, 0.5, abs(out.y))
        return simd_mix(grip, wrist, V3(repeating: max(simd_smoothstep(20, 40, bent), low * level)))
    }
}

/// A wall, a counter or the back of a chair. When it comes between the camera and the body, only its outline stays.
private final class Backdrop {
    private let node: SCNNode, fill = SCNNode(), size: V3, full: CGFloat, legsOnly: Bool, edges: SCNNode, bars: [(SCNNode, Float)]
    @Guarded private var shown: Double = 1
    /// Where it was looked at from when it last hid them.
    @Guarded var hidFrom: V3?

    init(_ node: SCNNode, _ size: V3, _ look: FigureLook, full: CGFloat = 1, legsOnly: Bool = false) {
        self.node = node; self.size = size; self.full = full; self.legsOnly = legsOnly
        // The fill fades, and the outline beside it doesn't.
        edges = SCNNode()
        let m = FigureScene.flat(SceneColor(red: CGFloat(look.band.x), green: CGFloat(look.band.y), blue: CGFloat(look.band.z), alpha: 1)), h = size / 2
        // All round a block, or once around something thin.
        let thin = (0..<3).first { size[$0] < 0.1 }
        var made: [(SCNNode, Float)] = []
        for way in 0..<3 where way != thin {
            let others = (0..<3).filter { $0 != way }
            for a: Float in [-1, 1] { for b: Float in [-1, 1] {
                if thin == others[0], a > 0 { continue }
                if thin == others[1], b > 0 { continue }
                var at = V3.zero, axis = V3.zero
                at[others[0]] = thin == others[0] ? 0 : a * h[others[0]]; at[others[1]] = thin == others[1] ? 0 : b * h[others[1]]; axis[way] = 1
                let c = SCNCylinder(radius: 1, height: 1)
                c.radialSegmentCount = 8
                c.materials = [m]
                let n = SCNNode(geometry: c)
                n.simdPosition = at; n.simdOrientation = simd_quatf(from: V3(0, 1, 0), to: axis); n.castsShadow = false
                edges.addChildNode(n)
                made.append((n, size[way]))
            } }
        }
        bars = made
        edges.opacity = 0
        node.addChildNode(edges)
        // After the body, which has to be there to show through.
        fill.renderingOrder = 5
        fill.geometry = node.geometry
        node.geometry = nil
        fill.castsShadow = node.castsShadow
        fill.opacity = full
        node.addChildNode(fill)
        line(0.004)
    }

    /// Two points wide, where one point is this many metres.
    func line(_ point: Float) { for (n, long) in bars { n.simdScale = V3(point, long, point) } }

    /// Fades in 0.2 seconds.
    func look(from eye: V3, _ s: Skeleton, _ seconds: Double) {
        let legs: [Bone] = [.shinL, .shinR, .footL, .footR], all = legsOnly ? legs : legs + [.pelvis, .chest, .head]
        let turned = node.simdWorldTransform.inverse, from = turned * SIMD4(eye, 1), a = V3(from.x, from.y, from.z)
        let hidden = all.contains { bone in let q = turned * SIMD4(s[bone].origin, 1); return crosses(a, V3(q.x, q.y, q.z)) }
        // A body moving in and out from behind it would make it blink with every repetition, so it only comes back once it's looked at from elsewhere.
        if hidden { hidFrom = eye } else if let h = hidFrom, simd_distance(h, eye) > 0.02 { hidFrom = nil }
        let step = seconds / 0.2, want: Double = hidFrom == nil ? 1 : 0
        shown = want > shown ? min(want, shown + step) : max(want, shown - step)
        fill.opacity = 0.08 + (full - 0.08) * CGFloat(shown)
        edges.opacity = CGFloat(1 - shown)
    }

    /// Whether the line from one to the other goes through the block.
    private func crosses(_ a: V3, _ b: V3) -> Bool {
        let d = b - a, h = size / 2
        var low: Float = 0, high: Float = 1
        for i in 0..<3 {
            if abs(d[i]) < 1e-6 { if abs(a[i]) > h[i] { return false }; continue }
            let x = (-h[i] - a[i]) / d[i], y = (h[i] - a[i]) / d[i]
            low = max(low, min(x, y)); high = min(high, max(x, y))
        }
        return low < high
    }
}

/// White lines from joint to joint, drawn over the body, with the path of the joint that leads.
private final class Joints {
    private struct Side { var parts: [SCNNode], sign: Float }
    private struct Trail { var node: SCNNode, points: [V3], sign: Float }
    private var sides: [Side] = [], trails: [Trail] = []
    private let root = SCNNode()
    /// Every bone's line is the same shape, and so is every dot and every dash.
    private let line: SCNGeometry, dot: SCNGeometry, dash: SCNGeometry, order: Int, middle: V3
    private struct View { var eye: simd_float4x4, tan: Float, height: Float }
    @Guarded private var seen: View?

    init(movement: Movement, scale: Float, middle: V3, stage: Bool, in parent: SCNNode) {
        self.middle = middle
        let size = CGFloat(max(scale, 0.7))
        func bar(_ r: CGFloat, _ alpha: CGFloat) -> SCNGeometry { let c = SCNCylinder(radius: r, height: 1); c.radialSegmentCount = 12; return Self.painted(c, alpha) }
        line = bar(size * 0.0062, 1)
        dash = bar(size * 0.0062 * 0.9, stage ? 0.55 : 1)
        order = stage ? 10 : 20
        dot = Self.painted(SCNSphere(radius: size * 0.021), 1)
        parent.addChildNode(root)
        for (sign, points) in Lead(movement)?.paths ?? [] {
            let n = SCNNode()
            root.addChildNode(n)
            trails.append(Trail(node: n, points: points, sign: sign))
        }
        for sign: Float in [1, -1] {
            let parts = Self.links.map { _ in node(line, 20) } + Self.dots.map { _ in node(dot, 20) }
            parts.forEach(root.addChildNode)
            sides.append(Side(parts: parts, sign: sign))
        }
    }

    // head, neck, shoulder, elbow, hand, hip, knee, ankle, toe
    private static let links = [(0, 2), (2, 3), (3, 4), (2, 5), (5, 6), (6, 7), (7, 8)], dots = [2, 3, 4, 5, 6, 7]

    private static func points(_ s: Skeleton, _ sign: Float) -> [V3] {
        let b: [Bone] = sign > 0 ? [.upperArmL, .forearmL, .handL, .thighL, .shinL, .footL] : [.upperArmR, .forearmR, .handR, .thighR, .shinR, .footR]
        return [s[.head].point(V3(0, 0.09, 0)), s[.neck].origin, s[b[0]].origin, s[b[1]].origin, FigureScene.lineEnd(s, b[1], b[2]),
                s[b[3]].origin, s[b[4]].origin, s[b[5]].origin, s[b[5]].point(V3(0, -Body.ankle * 0.55, 0.15))]
    }

    private static func painted(_ g: SCNGeometry, _ alpha: CGFloat) -> SCNGeometry {
        let m = FigureScene.flat(SceneColor(white: 1, alpha: alpha))
        m.readsFromDepthBuffer = false
        m.writesToDepthBuffer = false
        g.materials = [m]
        return g
    }
    private func node(_ g: SCNGeometry, _ order: Int) -> SCNNode {
        let n = SCNNode(geometry: g)
        n.renderingOrder = order
        n.castsShadow = false
        return n
    }
    private func place(_ n: SCNNode, _ a: V3, _ b: V3) {
        let d = b - a, l = max(simd_length(d), 1e-4)
        n.simdPosition = (a + b) / 2
        n.simdOrientation = simd_quatf(from: V3(0, 1, 0), to: d / l)
        let w = width(n.simdPosition)
        n.simdScale = V3(w, l, w)
    }

    /// Something nearer looks bigger, like the hand of a swimmer coming at you. Lines and dots are as thick as they'd be in the middle, wherever they are.
    private func width(_ at: V3) -> Float {
        guard let eye = seen?.eye else { return 1 }
        let e = V3(eye.columns.3.x, eye.columns.3.y, eye.columns.3.z), back = V3(eye.columns.2.x, eye.columns.2.y, eye.columns.2.z), far = simd_dot(e - middle, back)
        return far > 0.1 ? max(simd_dot(e - at, back), 0.05) / far : 1
    }

    func follow(_ s: Skeleton) {
        for side in sides {
            let p = Self.points(s, side.sign)
            for (n, l) in zip(side.parts, Self.links) { place(n, p[l.0], p[l.1]) }
            for (n, d) in zip(side.parts.dropFirst(Self.links.count), Self.dots) { n.simdPosition = p[d]; n.simdScale = V3(repeating: width(p[d])) }
        }
    }

    /// The side facing the camera is drawn in full and the far one faintly. Seen from in front, both count.
    func look(_ s: Skeleton, _ eye: simd_float4x4, tan: Float, height: Float) {
        let back = V3(eye.columns.2.x, eye.columns.2.y, eye.columns.2.z), across = simd_dot(back, s[.pelvis].rotation.act(V3(1, 0, 0)))
        for side in sides {
            let show = CGFloat(0.4 + 0.6 * simd_smoothstep(-0.35, -0.15, across * side.sign))
            for n in side.parts { n.opacity = show; n.renderingOrder = show < 1 ? 19 : 20 }
        }
        let side: Float = trails.count == 1 ? trails[0].sign : across > 0 ? 1 : -1
        for t in trails { t.node.isHidden = t.sign != side }
        if let v = seen, v.eye == eye, v.tan == tan, v.height == height { return }
        seen = View(eye: eye, tan: tan, height: height)
        follow(s)
        let into = eye.inverse, k = height / 2 / tan
        for t in trails {
            // The bars that are there are moved, not replaced: see Figures.
            let bars = Lead.dashes(t.points) { let v = into * SIMD4($0, 1); return SIMD2(v.x, v.y) * k / max(-v.z, 0.05) }, had = t.node.childNodes
            for (i, b) in bars.enumerated() {
                let n = i < had.count ? had[i] : node(dash, order)
                place(n, b.0, b.1)
                if i >= had.count { t.node.addChildNode(n) }
            }
            for (i, n) in had.enumerated() { n.isHidden = i >= bars.count }
        }
    }
}

/// A value that two threads use. Whoever asks gets all of the old one or all of the new one.
@propertyWrapper final class Guarded<T> {
    private let lock = NSLock()
    private var value: T
    init(wrappedValue: T) { value = wrappedValue }
    var wrappedValue: T {
        get { lock.withLock { value } }
        // What's let go is let go outside of the lock, as that can run code of its own.
        set { let old = lock.withLock { let v = value; value = newValue; return v }; withExtendedLifetime(old) {} }
    }
}
