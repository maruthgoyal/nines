// Bakes the body mesh and renders contact sheets of every movement for review.
//   Tools/figure.sh bake           → App/Resources/figure.mesh
//   Tools/figure.sh sheet out.png [orbit] [ids…]
//   Tools/figure.sh drills out.png file.json [names…]    → exercises in the coach's format: what the checks say, then side and front views
//   Tools/figure.sh review folder [file.json] [ids or names…]    → a picture of each exercise to judge it by: 8 moments as the app shows it,
//                                                                4 from the front or side, its hands up close, and how smoothly it moves
//   Tools/figure.sh film out.mp4 id    → a made-up "set" for trying form check without filming anyone
import AppKit
import SceneKit
import Metal
import AVFoundation

// Bad input ends with Swift's message and an error code, not with a "quit unexpectedly" alert on the Mac.
signal(SIGTRAP) { _ in _exit(1) }

let args = CommandLine.arguments
let meshURL = URL(fileURLWithPath: "App/Resources/figure.mesh")
switch args.dropFirst().first {
case "bake":
    let s = Skin.sculpt()
    try! s.data.write(to: meshURL)
    print("vertices \(s.positions.count), triangles \(s.indices.count / 3), \(s.data.count / 1024) KB")
case "sheet":
    let skin = Skin(data: try! Data(contentsOf: meshURL))!
    let orbit = args.contains("orbit"), stage = V3(0.09, 0.345, 0.31)
    let ids = args.dropFirst(3).filter { $0 != "orbit" }
    let list = MovementLibrary.all.filter { ids.isEmpty || ids.contains($0.id) }
    let frames = ids.isEmpty ? 2 : 4, cell = ids.isEmpty ? 300 : 420, perRow = ids.isEmpty ? 3 : 1
    let rows = (list.count + perRow - 1) / perRow
    let image = NSImage(size: NSSize(width: cell * frames * perRow, height: cell * rows))
    let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    image.lockFocus()
    NSColor(srgbRed: 0.09, green: 0.345, blue: 0.31, alpha: 1).setFill()
    NSRect(origin: .zero, size: image.size).fill()
    for (i, m) in list.enumerated() {
        var worst: Float = 0
        for k in m.keys { worst = max(worst, k.pose.solve().error) }
        let low = m.keys.flatMap { k in k.pose.solve().bones.map(\.origin.y) }.min()!
        if worst > 0.012 || low < 0.02 { print("\(m.id): reach error \(worst), lowest joint \(low)") }
        for (i, k) in m.keys.enumerated() {
            let b = k.pose.solve(), toe = min(b[.footL].point(V3(0, -0.05, 0.16)).y, b[.footR].point(V3(0, -0.05, 0.16)).y), head = b[.head].point(V3(0, 0.1, 0.03)).y
            if toe < -0.015 || head < 0.085 { print("\(m.id) key \(i): through the floor, toes \(toe), head \(head)") }
        }
        let f = FigureScene(movement: m, look: FigureLook(stage: stage), skin: skin, shot: orbit ? .orbit : .stage)
        f.aim(CGSize(width: cell, height: cell))
        r.scene = f.scene
        r.pointOfView = f.camera
        for n in 0..<frames {
            f.seek(Double(m.duration) * (Double(n) / Double(frames) + (frames == 2 ? 0.02 : 0)))
            let shot = r.snapshot(atTime: 0, with: CGSize(width: cell * 2, height: cell * 2), antialiasingMode: .multisampling4X)
            let x = (i % perRow) * frames * cell + n * cell, y = (rows - 1 - i / perRow) * cell
            shot.draw(in: NSRect(x: x, y: y, width: cell, height: cell))
            if n == 0 { (m.id as NSString).draw(at: NSPoint(x: x + 8, y: y + 8), withAttributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.white]) }
        }
    }
    image.unlockFocus()
    let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
case "corners":
    // Draws every exercise at the size of a stage and measures how close it comes to the buttons in its corners.
    //   Tools/figure.sh corners width height top [drills.json]
    let skin = Skin(data: try! Data(contentsOf: meshURL))!, n = args.dropFirst(2).prefix(3).compactMap(Double.init), stage = CGSize(width: n[0], height: n[1])
    let made = args.count > 5 ? try! JSONDecoder().decode([Drill].self, from: Data(contentsOf: URL(fileURLWithPath: args[5]))).compactMap(\.movement) : []
    let corners = [CGRect(x: 8, y: 58, width: 48, height: 48), CGRect(x: stage.width - 68, y: 58, width: 60, height: 60)], r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    for m in MovementLibrary.all + made {
        let place = Framing.room(for: m, in: stage, from: n[2], corners: corners), size = CGSize(width: stage.width - place.sides * 2, height: stage.height - place.top)
        let f = FigureScene(movement: m, look: FigureLook(stage: V3(0.09, 0.345, 0.31)), skin: skin, shot: .stage)
        f.aim(size); r.scene = f.scene; r.pointOfView = f.camera
        var near = CGFloat.infinity
        for i in 0..<24 {
            f.seek(Double(m.duration) * Double(i) / 24)
            let shot = r.snapshot(atTime: 0, with: size, antialiasingMode: .none), w = Int(size.width), h = Int(size.height)
            var px = [UInt8](repeating: 0, count: w * h * 4)
            let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(shot.cgImage(forProposedRect: nil, context: nil, hints: nil)!, in: CGRect(x: 0, y: 0, width: w, height: h))
            for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 60 {
                let p = CGPoint(x: Double(x) + place.sides, y: Double(y) + place.top)
                for b in corners { near = min(near, hypot(max(b.minX - p.x, 0, p.x - b.maxX), max(b.minY - p.y, 0, p.y - b.maxY))) }
            } }
        }
        print("\(near < 12 ? "CLOSE" : "ok   ") \(m.id): \(Int(near)) pt, down \(Int(place.top)), in \(Int(place.sides))")
    }
case "drills":
    let skin = Skin(data: try! Data(contentsOf: meshURL))!, names = args.dropFirst(4).map { $0.lowercased() }
    let list = try! JSONDecoder().decode([Drill].self, from: Data(contentsOf: URL(fileURLWithPath: args[3]))).filter { d in names.isEmpty || names.contains { d.name.lowercased().contains($0) } }
    let cell = 260, frames = 4, image = NSImage(size: NSSize(width: cell * frames * 2, height: cell * list.count)), r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    image.lockFocus()
    NSColor(srgbRed: 0.09, green: 0.345, blue: 0.31, alpha: 1).setFill(); NSRect(origin: .zero, size: image.size).fill()
    for (i, d) in list.enumerated() {
        guard let m = d.movement else { do { _ = try Drill.poses(d.keys ?? []) } catch { print("\(d.name): \(error.localizedDescription)") }; continue }
        print("\(d.name): \(DrillCheck.problems(d, m).map { "\n  - " + $0 }.joined())")
        for (half, view) in [m.view, m.view > 45 ? 1 : 90].enumerated() {
            var turned = m; turned.view = view
            let f = FigureScene(movement: turned, look: FigureLook(stage: V3(0.09, 0.345, 0.31)), skin: skin, shot: .stage)
            f.aim(CGSize(width: cell, height: cell))
            r.scene = f.scene; r.pointOfView = f.camera
            for n in 0..<frames {
                f.seek(Double(m.duration) * Double(n) / Double(frames))
                r.snapshot(atTime: 0, with: CGSize(width: cell * 2, height: cell * 2), antialiasingMode: .multisampling4X).draw(in: NSRect(x: (half * frames + n) * cell, y: (list.count - 1 - i) * cell, width: cell, height: cell))
            }
        }
    }
    image.unlockFocus()
    try! NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
case "review":
    let skin = Skin(data: try! Data(contentsOf: meshURL))!, folder = URL(fileURLWithPath: args[2]), file = args.dropFirst(3).first { $0.hasSuffix(".json") }, names = args.dropFirst(3).filter { !$0.hasSuffix(".json") }.map { $0.lowercased() }
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let drills = file.map { try! JSONDecoder().decode([Drill].self, from: Data(contentsOf: URL(fileURLWithPath: $0))) }, r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    let list: [(Movement, [String])] = (drills.map { $0.compactMap { d in d.movement.map { ($0, DrillCheck.problems(d, $0)) } } } ?? MovementLibrary.all.map { ($0, DrillCheck($0).problems) }).filter { m, _ in names.isEmpty || names.contains(m.id) || (drills != nil && names.contains { m.name.lowercased().contains($0) }) }
    let cell = 400, ink: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 18, weight: .bold), .foregroundColor: NSColor.white]
    for (m, wrong) in list { autoreleasepool {
        // Two rows as the app shows it, one from the front (or the side, when the app shows the front), and one of each hand up close.
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: cell * 4, pixelsHigh: cell * 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        NSColor(srgbRed: 0.09, green: 0.345, blue: 0.31, alpha: 1).setFill(); NSRect(origin: .zero, size: image.size).fill()
        func draw(_ f: FigureScene, _ column: Int, _ row: Int, _ words: String) {
            r.scene = f.scene; r.pointOfView = f.camera
            let at = NSRect(x: column * cell, y: (3 - row) * cell, width: cell, height: cell)
            r.snapshot(atTime: 0, with: CGSize(width: cell, height: cell), antialiasingMode: .multisampling4X).draw(in: at)
            (words as NSString).draw(at: NSPoint(x: at.minX + 6, y: at.maxY - 26), withAttributes: ink)
        }
        let isSide = abs(m.view) >= 40 && abs(m.view) <= 100
        for v in 0..<2 {
            var seen = m
            if v == 1 { seen.view = isSide ? 1 : 90 }
            let f = FigureScene(movement: seen, look: FigureLook(stage: V3(0.09, 0.345, 0.31)), skin: skin, shot: .stage)
            f.aim(CGSize(width: cell, height: cell))
            for i in stride(from: 0, to: 8, by: v + 1) {
                f.seek(Double(m.duration) * Double(i) / 8)
                if v == 0 { draw(f, i % 4, i / 4, "\(m.id) \(i + 1)") } else { draw(f, i / 2, 2, "\(isSide ? "front" : "side") \(i + 1)") }
            }
            guard v == 1 else { continue }
            f.scene.rootNode.enumerateHierarchy { n, _ in if let x = n.geometry?.firstMaterial, x.lightingModel == .constant, !x.readsFromDepthBuffer { n.isHidden = true } }
            for i in 0..<4 {
                let side: Float = i < 2 ? -1 : 1, t = i % 2 == 0 ? 0 : Double(m.duration) * m.hardest
                f.seek(t)
                let p = m.pose(at: t), hand = side > 0 ? p.handL.at : p.handR.at
                f.camera.simdPosition = hand + simd_normalize(V3(0.75 * side, 0.35, 0.65)) * 0.95; f.camera.simdLook(at: hand)
                draw(f, i, 3, "\(side < 0 ? "right" : "left") hand, \(i % 2 == 0 ? "start" : "far end")")
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try! image.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(m.id + ".png"))
        print("\(m.id): \(MotionCheck(m).words)\(wrong.map { "\n  - " + $0 }.joined())")
    } }
case "stand":
    // The neutral figure's shape, for tracing the sewing pattern in `PatternFigure`.
    let m = Movement(id: "stand", name: "", aliases: [], primary: [], secondary: [], steps: [], props: [], keys: [(1, MovementLibrary.standing)], view: 62)
    let f = FigureScene(movement: m, look: FigureLook(stage: .zero), skin: Skin(data: try! Data(contentsOf: meshURL))!, shot: .stage, detail: .shape)
    let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    r.scene = f.scene; r.pointOfView = f.camera
    let rep = NSBitmapImageRep(data: r.snapshot(atTime: 0, with: CGSize(width: 1200, height: 1200), antialiasingMode: .multisampling4X).tiffRepresentation!)!
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
case "film":
    let m = MovementLibrary.movement(args[3])!, size = CGSize(width: 720, height: 1280), url = URL(fileURLWithPath: args[2])
    let f = FigureScene(movement: m, look: FigureLook(stage: V3(0.86, 0.84, 0.8)), skin: Skin(data: try! Data(contentsOf: meshURL))!, shot: .stage)
    // The drawn-on lines would give the joints away.
    f.scene.rootNode.enumerateHierarchy { n, _ in if n.geometry?.firstMaterial?.lightingModel == .constant { n.isHidden = true } }
    f.scene.background.contents = NSColor(white: 0.8, alpha: 1)
    let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    r.scene = f.scene; r.pointOfView = f.camera
    try? FileManager.default.removeItem(at: url)
    let w = try! AVAssetWriter(url: url, fileType: .mp4), input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height])
    let feed = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height])
    w.add(input); w.startWriting(); w.startSession(atSourceTime: .zero)
    for i in 0..<180 {
        f.seek(Double(i) / 30)
        let shot = r.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        var b: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, feed.pixelBufferPool!, &b)
        CVPixelBufferLockBaseAddress(b!, [])
        let c = CGContext(data: CVPixelBufferGetBaseAddress(b!), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b!), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        c.draw(shot.cgImage(forProposedRect: nil, context: nil, hints: nil)!, in: CGRect(origin: .zero, size: size))
        CVPixelBufferUnlockBaseAddress(b!, [])
        while !input.isReadyForMoreMediaData { usleep(2000) }
        feed.append(b!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30))
    }
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0); w.finishWriting { done.signal() }; done.wait()
default: print("bake | sheet out.png [orbit] [ids]")
}
