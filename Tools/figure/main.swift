// Bakes the body mesh and renders contact sheets of every movement for review.
//   Tools/figure.sh bake           → App/Resources/figure.mesh
//   Tools/figure.sh sheet out.png [dark] [ids…]
import AppKit
import SceneKit
import Metal

let args = CommandLine.arguments
let meshURL = URL(fileURLWithPath: "App/Resources/figure.mesh")
switch args.dropFirst().first {
case "bake":
    let s = Skin.sculpt()
    try! s.data.write(to: meshURL)
    print("vertices \(s.positions.count), triangles \(s.indices.count / 3), \(s.data.count / 1024) KB")
case "sheet":
    let skin = Skin(data: try! Data(contentsOf: meshURL))!
    let dark = args.contains("dark")
    let ids = args.dropFirst(3).filter { $0 != "dark" }
    let list = MovementLibrary.all.filter { ids.isEmpty || ids.contains($0.id) }
    let frames = ids.isEmpty ? 2 : 4, cell = ids.isEmpty ? 300 : 420, perRow = ids.isEmpty ? 3 : 1
    let rows = (list.count + perRow - 1) / perRow
    let image = NSImage(size: NSSize(width: cell * frames * perRow, height: cell * rows))
    let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    image.lockFocus()
    (dark ? NSColor.black : NSColor.white).setFill()
    NSRect(origin: .zero, size: image.size).fill()
    for (i, m) in list.enumerated() {
        var worst: Float = 0
        for k in m.keys { worst = max(worst, k.pose.solve().error) }
        let low = m.keys.flatMap { k in k.pose.solve().bones.map(\.origin.y) }.min()!
        if worst > 0.012 || low < 0.02 { print("\(m.id): reach error \(worst), lowest joint \(low)") }
        let f = FigureScene(movement: m, look: dark ? .dark : .light, skin: skin)
        r.scene = f.scene
        r.pointOfView = f.camera
        for n in 0..<frames {
            f.seek(Double(m.duration) * (Double(n) / Double(frames) + (frames == 2 ? 0.02 : 0)))
            let shot = r.snapshot(atTime: 0, with: CGSize(width: cell * 2, height: cell * 2), antialiasingMode: .multisampling4X)
            let x = (i % perRow) * frames * cell + n * cell, y = (rows - 1 - i / perRow) * cell
            shot.draw(in: NSRect(x: x, y: y, width: cell, height: cell))
            if n == 0 { (m.id as NSString).draw(at: NSPoint(x: x + 8, y: y + 8), withAttributes: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: dark ? NSColor.white : NSColor.black]) }
        }
    }
    image.unlockFocus()
    let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
default: print("bake | sheet out.png [dark] [ids]")
}
