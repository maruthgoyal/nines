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
    struct Look: Equatable {
        var body: SIMD3<Float>
        var accent: SIMD3<Float>
        var metal: SIMD3<Float>
        var pad: SIMD3<Float>
        var floor: SIMD3<Float>
        var dark: Bool

        static let light = Look(body: [0.80, 0.80, 0.81], accent: [1.0, 0.27, 0.05], metal: [0.20, 0.20, 0.22], pad: [0.55, 0.55, 0.58], floor: [0.97, 0.97, 0.98], dark: false)
        static let dark = Look(body: [0.46, 0.46, 0.48], accent: [1.0, 0.30, 0.07], metal: [0.62, 0.62, 0.65], pad: [0.20, 0.20, 0.22], floor: [0.12, 0.12, 0.13], dark: true)
    }

    let scene = SCNScene()
    let camera = SCNNode()
    let movement: Movement
    /// Where the camera should look: the middle of everything the movement passes through.
    private(set) var focus = V3(0, 0.9, 0)
    private(set) var radius: Float = 1
    var playing = true
    var speed = 1.0

    private var boneNodes: [SCNNode] = []
    private var moving: [(SCNNode, (Pose) -> Frame)] = []
    private var cable: (SCNNode, V3, (Pose) -> V3)?
    private var clock = 0.0
    private var last: TimeInterval?

    static let skin: Skin? = {
        guard let url = Bundle.main.url(forResource: "figure", withExtension: "mesh"), let d = try? Data(contentsOf: url) else { return nil }
        return Skin(data: d)
    }()

    init(movement: Movement, look: Look, skin: Skin) {
        self.movement = movement
        super.init()
        scene.background.contents = SceneColor.clear
        addBody(skin, look)
        for p in movement.props { add(p, look) }
        addStage(look)
        frameCamera()
        apply(movement.pose(at: 0))
    }

    // MARK: Animation

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        defer { last = time }
        guard let last, playing else { return }
        clock += min(time - last, 0.1) * speed
        apply(movement.pose(at: clock))
    }

    func seek(_ t: Double) { clock = t; apply(movement.pose(at: t)) }

    private func apply(_ pose: Pose) {
        let s = pose.solve()
        for (n, f) in zip(boneNodes, s.bones) { n.simdTransform = f.matrix }
        for (n, f) in moving { n.simdTransform = f(pose).matrix }
        if let (n, from, to) = cable {
            let b = to(pose), d = b - from
            n.simdPosition = (from + b) / 2
            n.simdOrientation = simd_quatf(from: V3(0, 1, 0), to: simd_normalize(d))
            n.simdScale = V3(1, simd_length(d), 1)
        }
    }

    // MARK: Body

    /// Soft spots on the skin for each muscle, as offsets from a bone in the bind pose.
    private static func regions(_ m: Muscle) -> [(Bone, V3, V3)] {
        func both(_ l: Bone, _ r: Bone, _ o: V3, _ s: V3) -> [(Bone, V3, V3)] { [(l, o, s), (r, V3(-o.x, o.y, o.z), s)] }
        // Limb bones run down -Y, so a negative y is further along the limb.
        switch m {
        case .chest: return [(.chest, V3(0.075, 0.155, 0.1), V3(0.1, 0.075, 0.07)), (.chest, V3(-0.075, 0.155, 0.1), V3(0.1, 0.075, 0.07))]
        case .shoulders: return both(.upperArmL, .upperArmR, V3(0, -0.015, 0), V3(0.085, 0.1, 0.09))
        case .triceps: return both(.upperArmL, .upperArmR, V3(0, -0.15, -0.045), V3(0.06, 0.12, 0.05))
        case .biceps: return both(.upperArmL, .upperArmR, V3(0, -0.165, 0.045), V3(0.055, 0.1, 0.045))
        case .forearms: return both(.forearmL, .forearmR, V3(0, -0.09, 0), V3(0.06, 0.12, 0.06))
        case .upperBack: return [(.chest, V3(0, 0.19, -0.11), V3(0.17, 0.13, 0.07))]
        case .lats: return [(.chest, V3(0.11, 0.06, -0.07), V3(0.08, 0.15, 0.08)), (.chest, V3(-0.11, 0.06, -0.07), V3(0.08, 0.15, 0.08))]
        case .core: return [(.spine, V3(0, 0.125, 0.09), V3(0.08, 0.17, 0.06))]
        case .obliques: return [(.spine, V3(0.115, 0.12, 0.02), V3(0.05, 0.12, 0.08)), (.spine, V3(-0.115, 0.12, 0.02), V3(0.05, 0.12, 0.08))]
        case .lowerBack: return [(.spine, V3(0, 0.1, -0.085), V3(0.09, 0.12, 0.055))]
        case .glutes: return [(.pelvis, V3(0.075, -0.05, -0.1), V3(0.095, 0.1, 0.08)), (.pelvis, V3(-0.075, -0.05, -0.1), V3(0.095, 0.1, 0.08))]
        case .quads: return both(.thighL, .thighR, V3(0.005, -0.2, 0.06), V3(0.075, 0.2, 0.06))
        case .hamstrings: return both(.thighL, .thighR, V3(0, -0.23, -0.06), V3(0.07, 0.17, 0.05))
        case .calves: return both(.shinL, .shinR, V3(0, -0.13, -0.045), V3(0.06, 0.12, 0.055))
        case .hipFlexors: return both(.thighL, .thighR, V3(-0.01, -0.02, 0.075), V3(0.07, 0.09, 0.06))
        }
    }

    private func addBody(_ skin: Skin, _ look: Look) {
        let bind = Pose.bind.solve()
        func spots(_ ms: [Muscle]) -> [(V3, simd_quatf, V3)] {
            ms.flatMap(Self.regions).map { b, o, s in (bind[b].point(o), bind[b].rotation, s) }
        }
        let main = spots(movement.primary), minor = spots(movement.secondary)
        func heat(_ p: V3, _ list: [(V3, simd_quatf, V3)]) -> Float {
            list.reduce(0) { best, e in
                let q = e.1.inverse.act(p - e.0) / e.2
                return max(best, 1 - simd_smoothstep(0.55, 1.12, simd_length(q)))
            }
        }
        var colors: [SIMD4<Float>] = []
        colors.reserveCapacity(skin.positions.count)
        for p in skin.positions {
            let h = max(heat(p, main), heat(p, minor) * 0.42)
            colors.append(SIMD4(simd_mix(look.body, look.accent, V3(repeating: h)), 1))
        }

        func source<T>(_ a: [T], _ semantic: SCNGeometrySource.Semantic, _ n: Int, _ stride: Int, float: Bool = true, bytes: Int = 4) -> SCNGeometrySource {
            SCNGeometrySource(data: a.withUnsafeBytes { Data($0) }, semantic: semantic, vectorCount: a.count, usesFloatComponents: float, componentsPerVector: n, bytesPerComponent: bytes, dataOffset: 0, dataStride: stride)
        }
        let element = SCNGeometryElement(indices: skin.indices, primitiveType: .triangles)
        let g = SCNGeometry(sources: [source(skin.positions, .vertex, 3, 16), source(skin.normals, .normal, 3, 16), source(colors, .color, 4, 16)], elements: [element])
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = SceneColor.white
        m.roughness.contents = 0.62
        m.metalness.contents = 0.0
        g.materials = [m]

        boneNodes = Bone.allCases.map { _ in SCNNode() }
        boneNodes.forEach(scene.rootNode.addChildNode)
        let inverse = bind.bones.map { NSValue(scnMatrix4: SCNMatrix4($0.matrix.inverse)) }
        let skinner = SCNSkinner(baseGeometry: g, bones: boneNodes, boneInverseBindTransforms: inverse,
                                 boneWeights: source(skin.weights, .boneWeights, 4, 16),
                                 boneIndices: source(skin.joints, .boneIndices, 4, 4, float: false, bytes: 1))
        let body = SCNNode(geometry: g)
        body.skinner = skinner
        skinner.skeleton = scene.rootNode
        // Skinned bounds don't follow the pose; without this the body can vanish when zoomed in.
        body.boundingBox = (SCNVector3(-3, -3, -3), SCNVector3(3, 3, 3))
        scene.rootNode.addChildNode(body)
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
    private func disc(_ r: CGFloat, _ h: CGFloat) -> SCNGeometry {
        // A turned profile with soft edges.
        let path = CGMutablePath()
        path.addEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        #if os(macOS)
        let bezier = NSBezierPath(cgPath: path)
        #else
        let bezier = UIBezierPath(cgPath: path)
        #endif
        bezier.flatness = 0.002
        let s = SCNShape(path: bezier, extrusionDepth: h)
        s.chamferRadius = h * 0.22
        return s
    }

    private func barbell(_ look: Look, plates: Bool) -> SCNNode {
        let n = SCNNode(), x = V3(1, 0, 0)
        let steel = material(look.metal, rough: 0.3, metal: 0.75), rubber = material(look.dark ? [0.26, 0.26, 0.28] : [0.16, 0.16, 0.18], rough: 0.7)
        n.addChildNode(node(rod(0.0135, plates ? 1.5 : 0.95), steel, along: x))
        guard plates else { return n }
        for s: Float in [1, -1] {
            n.addChildNode(node(rod(0.024, 0.24), steel, at: V3(0.68 * s, 0, 0), along: x))
            for (off, r) in [(Float(0.60), CGFloat(0.21)), (0.645, 0.165)] {
                let d = node(disc(r, 0.036), rubber, at: V3(off * s, 0, 0))
                d.simdOrientation = simd_quatf(angle: .pi / 2, axis: V3(0, 1, 0))
                n.addChildNode(d)
            }
        }
        return n
    }

    private func dumbbell(_ look: Look, along axis: V3) -> SCNNode {
        let n = SCNNode(), inner = SCNNode()
        let steel = material(look.metal, rough: 0.3, metal: 0.75), rubber = material(look.dark ? [0.26, 0.26, 0.28] : [0.16, 0.16, 0.18], rough: 0.7)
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

    private func kettlebell(_ look: Look) -> SCNNode {
        let n = SCNNode(), iron = material(look.dark ? [0.28, 0.28, 0.30] : [0.16, 0.16, 0.18], rough: 0.5, metal: 0.2)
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

    private func pad(_ size: V3, _ look: Look) -> SCNNode {
        node(SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: CGFloat(min(size.y, size.z) * 0.35)), material(look.pad, rough: 0.75))
    }
    private func leg(_ look: Look, _ at: V3, _ height: Float) -> SCNNode {
        node(SCNBox(width: 0.045, height: CGFloat(height), length: 0.045, chamferRadius: 0.01), material(look.metal, rough: 0.35, metal: 0.6), at: V3(at.x, height / 2, at.z))
    }

    private func add(_ p: Prop, _ look: Look) {
        func track(_ n: SCNNode, _ f: @escaping (Pose) -> Frame) { scene.rootNode.addChildNode(n); moving.append((n, f)) }
        func middle(_ p: Pose) -> V3 { (p.handL.at + p.handR.at) / 2 }
        let level = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        switch p {
        case .barbell(let plates):
            track(barbell(look, plates: plates)) { Frame(origin: middle($0), rotation: level) }
        case .barbellOnBack:
            track(barbell(look, plates: true)) { Frame(origin: middle($0), rotation: level) }
        case .barbellOnHips:
            track(barbell(look, plates: true)) { Frame(origin: $0.pelvisFrame.point(V3(0, 0.03, 0.13)), rotation: level) }
        case .dumbbells(let axis):
            let oneSided = movement.id == "one-arm-dumbbell-row"
            if !oneSided { track(dumbbell(look, along: axis)) { Frame(origin: $0.handL.at, rotation: level) } }
            track(dumbbell(look, along: axis)) { Frame(origin: $0.handR.at, rotation: level) }
        case .kettlebell:
            track(kettlebell(look)) { pose in
                let m = middle(pose), s = (pose.shoulder(1) + pose.shoulder(-1)) / 2
                return Frame(origin: m, rotation: simd_quatf(from: V3(0, -1, 0), to: simd_normalize(m - s)))
            }
        case .goblet:
            track(dumbbell(look, along: V3(0, 1, 0))) { Frame(origin: middle($0) + $0.chestFrame.rotation.act(V3(0, -0.03, 0.035)), rotation: $0.chestFrame.rotation) }
        case .bench(let from, let to, let top):
            let n = pad(V3(0.29, 0.075, to - from), look)
            n.simdPosition = V3(0, top - 0.0375, (from + to) / 2)
            scene.rootNode.addChildNode(n)
            for z in [from + 0.12, to - 0.12] { for x: Float in [-0.1, 0.1] { scene.rootNode.addChildNode(leg(look, V3(x, 0, z), top - 0.075)) } }
        case .benchAcross(let z, let top):
            let n = pad(V3(0.95, 0.075, 0.29), look)
            n.simdPosition = V3(0, top - 0.0375, z)
            scene.rootNode.addChildNode(n)
            for x: Float in [-0.36, 0.36] { for d: Float in [-0.1, 0.1] { scene.rootNode.addChildNode(leg(look, V3(x, 0, z + d), top - 0.075)) } }
        case .incline(let hinge, let angle):
            let seat = pad(V3(0.29, 0.075, 0.3), look)
            seat.simdPosition = hinge + V3(0, -0.0375, 0.13)
            let back = SCNNode()
            back.simdPosition = hinge + V3(0, -0.0375, 0)
            back.simdOrientation = simd_quatf(angle: angle * .pi / 180, axis: V3(1, 0, 0))
            let b = pad(V3(0.29, 0.075, 0.82), look)
            b.simdPosition = V3(0, 0, -0.4)
            back.addChildNode(b)
            scene.rootNode.addChildNode(seat)
            scene.rootNode.addChildNode(back)
            for (z, h) in [(hinge.z + 0.2, hinge.y - 0.075), (hinge.z - 0.42, hinge.y + 0.2)] { for x: Float in [-0.1, 0.1] { scene.rootNode.addChildNode(leg(look, V3(x, 0, z), h)) } }
        case .overheadBar(let y, let z):
            let steel = material(look.metal, rough: 0.3, metal: 0.75)
            scene.rootNode.addChildNode(node(rod(0.0155, 1.3), steel, at: V3(0, y, z), along: V3(1, 0, 0)))
            for x: Float in [-0.65, 0.65] { scene.rootNode.addChildNode(node(rod(0.02, CGFloat(y)), steel, at: V3(x, y / 2, z))) }
        case .cable(let from):
            let steel = material(look.metal, rough: 0.3, metal: 0.75)
            let line = node(rod(0.0045, 1), steel)
            scene.rootNode.addChildNode(line)
            cable = (line, from, middle)
            scene.rootNode.addChildNode(node(rod(0.045, 0.03), steel, at: from, along: V3(1, 0, 0)))
        case .wall(let z):
            let n = node(SCNBox(width: 1.7, height: 1.75, length: 0.05, chamferRadius: 0.02), material(look.pad, rough: 0.9), at: V3(0, 0.875, z - 0.025))
            scene.rootNode.addChildNode(n)
        case .step(let z, let h):
            let n = pad(V3(0.6, h, 0.24), look)
            n.simdPosition = V3(0, h / 2, z + 0.1)
            scene.rootNode.addChildNode(n)
        case .mat:
            let n = node(SCNBox(width: 0.75, height: 0.012, length: 2.1, chamferRadius: 0.006), material(look.pad, rough: 0.95), at: V3(0, 0.0, 0))
            if movement.id == "side-plank" { n.simdOrientation = simd_quatf(angle: .pi / 2, axis: V3(0, 1, 0)) }
            scene.rootNode.addChildNode(n)
        }
    }

    // MARK: Light, floor, camera

    private static let fade: CGImage = {
        let n = 512
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let colors = [1, 0.9, 0.35, 0].map { CGColor(red: 1, green: 1, blue: 1, alpha: $0) } as CFArray
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.35, 0.72, 1])!
        let mid = CGPoint(x: n / 2, y: n / 2)
        c.drawRadialGradient(g, startCenter: mid, startRadius: 0, endCenter: mid, endRadius: CGFloat(n) / 2, options: [])
        return c.makeImage()!
    }()

    private func addStage(_ look: Look) {
        // The floor fades into whatever is behind the view, so there's no disc edge.
        let ground = node(SCNPlane(width: 4.4, height: 4.4), material(look.floor, rough: 1), at: V3(0, -0.007, 0))
        ground.simdOrientation = simd_quatf(angle: -.pi / 2, axis: V3(1, 0, 0))
        ground.geometry!.firstMaterial!.transparent.contents = Self.fade
        ground.geometry!.firstMaterial!.transparencyMode = .aOne
        ground.geometry!.firstMaterial!.writesToDepthBuffer = false
        ground.renderingOrder = -1
        scene.rootNode.addChildNode(ground)

        func light(_ type: SCNLight.LightType, _ intensity: CGFloat, from: V3, _ color: SceneColor = .white) -> SCNNode {
            let n = SCNNode()
            n.light = SCNLight()
            n.light!.type = type
            n.light!.intensity = intensity
            n.light!.color = color
            n.simdPosition = from
            n.simdLook(at: V3(0, 0.6, 0))
            return n
        }
        let key = light(.directional, look.dark ? 800 : 560, from: V3(2, 4, 2.6))
        key.light!.castsShadow = true
        key.light!.shadowMode = .forward
        key.light!.shadowSampleCount = 24
        key.light!.shadowRadius = 9
        key.light!.shadowMapSize = CGSize(width: 2048, height: 2048)
        key.light!.shadowColor = SceneColor(white: 0, alpha: look.dark ? 0.55 : 0.28)
        key.light!.orthographicScale = 2.2
        scene.rootNode.addChildNode(key)
        scene.rootNode.addChildNode(light(.directional, look.dark ? 420 : 150, from: V3(-3, 2, -2.5)))
        scene.rootNode.addChildNode(light(.directional, look.dark ? 130 : 90, from: V3(-3, 1.5, 3)))
        scene.rootNode.addChildNode(light(.ambient, look.dark ? 230 : 330, from: V3(0, 3, 0)))
    }

    private func frameCamera() {
        var lo = V3(repeating: 9), hi = V3(repeating: -9)
        for k in movement.keys {
            for f in k.pose.solve().bones { lo = simd_min(lo, f.origin - 0.1); hi = simd_max(hi, f.origin + 0.1) }
            let head = k.pose.solve()[.head].point(V3(0, 0.2, 0))
            lo = simd_min(lo, head); hi = simd_max(hi, head)
        }
        focus = (lo + hi) / 2
        radius = simd_length(hi - lo) / 2
        camera.camera = SCNCamera()
        camera.camera!.fieldOfView = 28
        camera.camera!.zNear = 0.05
        camera.camera!.zFar = 40
        camera.camera!.wantsHDR = false
        let d = radius / sin(14 * .pi / 180) * 1.02
        let a = movement.view * .pi / 180, up: Float = 14 * .pi / 180
        camera.simdPosition = focus + V3(sin(a) * cos(up), sin(up), cos(a) * cos(up)) * d
        camera.simdLook(at: focus)
        scene.rootNode.addChildNode(camera)
    }
}
