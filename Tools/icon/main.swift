// Draws the app icon: a log cabin block of nine pieces, the same one the coach wears.
//   swiftc Tools/icon/main.swift Shared/Cloth.swift Shared/Patchwork.swift -o build/icon && build/icon App/Assets.xcassets/AppIcon.appiconset
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1]), side: CGFloat = 1024
func rgb(_ hex: Int) -> CGColor { CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }

let order: [Cloth] = [.crimson, .mustard, .mustard, .navy, .navy, .pink, .pink, .teal, .teal]
let patches = order.enumerated().map { LogCabin.Patch(id: "\($0)", cloth: $1, state: .done) }
let pieces = LogCabin(centre: [patches[0]], strips: patches.dropFirst().map { [$0] }).pieces

func draw(_ name: String, seam: Int, colors: [Cloth: Int], lightThread: Set<Cloth> = [.crimson, .navy, .teal]) {
    let c = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.translateBy(x: 0, y: side); c.scaleBy(x: 1, y: -1)
    c.setFillColor(rgb(seam)); c.fill(CGRect(x: 0, y: 0, width: side, height: side))
    // Runs past the edge a little, so the corners iOS rounds off never show a seam.
    let area = CGRect(x: -10, y: -10, width: side + 20, height: side + 20)
    for p in pieces {
        let f = CGRect(x: area.minX + p.frame.minX * area.width, y: area.minY + p.frame.minY * area.height, width: p.frame.width * area.width, height: p.frame.height * area.height).insetBy(dx: 9, dy: 9)
        c.setFillColor(rgb(colors[p.patch.cloth]!)); c.fill(f)
        c.setStrokeColor(lightThread.contains(p.patch.cloth) ? CGColor(gray: 1, alpha: 0.5) : rgb(0x1D1519).copy(alpha: 0.42)!)
        c.setLineWidth(9); c.setLineCap(.round); c.setLineDash(phase: 0, lengths: [26, 24])
        c.stroke(f.insetBy(dx: 30, dy: 30))
    }
    try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: out.appending(path: name))
}
draw("icon.png", seam: 0xF3F0F2, colors: [.crimson: 0xB3173A, .mustard: 0xE9B324, .navy: 0x24398A, .pink: 0xF3A9BA, .teal: 0x17584F])
draw("icon-dark.png", seam: 0x140E12, colors: [.crimson: 0xC41F44, .mustard: 0xE9B324, .navy: 0x2F49B0, .pink: 0xF3A9BA, .teal: 0x1D6B5F])
draw("icon-tinted.png", seam: 0x000000, colors: [.crimson: 0xF2F2F2, .mustard: 0xC4C4C4, .navy: 0x6A6A6A, .pink: 0xD8D8D8, .teal: 0x8A8A8A], lightThread: [.navy, .teal])
