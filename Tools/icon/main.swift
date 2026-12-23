// Draws the app icon: nine promises, eight kept, one honest miss.
//   swift Tools/icon/main.swift App/Assets.xcassets/AppIcon.appiconset
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
func draw(_ name: String, bg: (CGFloat, CGFloat, CGFloat), dot: (CGFloat, CGFloat, CGFloat), alpha: Bool = false) {
    let n = 1024, space = CGColorSpace(name: CGColorSpace.sRGB)!
    let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.setFillColor(red: bg.0, green: bg.1, blue: bg.2, alpha: 1)
    c.fill(CGRect(x: 0, y: 0, width: n, height: n))
    c.setFillColor(red: dot.0, green: dot.1, blue: dot.2, alpha: 1)
    c.setStrokeColor(red: dot.0, green: dot.1, blue: dot.2, alpha: 1)
    let step: CGFloat = 232, r: CGFloat = 84
    for i in 0..<9 {
        let x = 512 + CGFloat(i % 3 - 1) * step, y = 512 - CGFloat(i / 3 - 1) * step
        if i == 5 { c.setLineWidth(26); c.strokeEllipse(in: CGRect(x: x - r + 13, y: y - r + 13, width: 2 * r - 26, height: 2 * r - 26)) }
        else { c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
    }
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appending(path: name))
}
draw("icon.png", bg: (0.941, 0.267, 0.039), dot: (1, 1, 1))
draw("icon-dark.png", bg: (0.05, 0.05, 0.055), dot: (1, 0.361, 0.133))
draw("icon-tinted.png", bg: (0, 0, 0), dot: (0.92, 0.92, 0.92))
