import AVFoundation
import CoreText
import SwiftUI
import UniformTypeIdentifiers

// Cuts the ad together from the filmed clips, with the app's own cloth, prints, stitches and sewing motion.
// Everything that's likely to change is in timeline.json. See film.sh for how to run it.

// MARK: - The timeline

struct Timeline: Decodable {
    /// A moment in a clip: seconds, or a mark the test wrote with an optional offset, such as "see-slider-0.2" or "slid+0.5".
    struct Shot: Decodable { var clip: String, from: String, to: String?, speed: Double?, len: Double, fade: Double? }
    /// Eases in to `x`, `y` (points on the phone's screen) and back out again. Seconds from the scene's start.
    struct Push: Decodable { var at: Double, over: Double?, zoom: Double, x: Double, y: Double, until: Double?, out: Double?
        /// The point of the screen that ends up right under the caption, to keep what's above it out of the picture.
        var top: Double?
    }
    struct Scene: Decodable { var at: Double, kind: String?, cloth: Cloth?, caption: String?, shots: [Shot]?, push: [Push]?, dots: Bool? }
    var length: Double
    var scenes: [Scene]
}

let W: CGFloat = 1080, H: CGFloat = 1920, fps = 60.0
let args = CommandLine.arguments
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let clips = root.appending(path: "build/film/clips")
let timeline = try! JSONDecoder().decode(Timeline.self, from: Data(contentsOf: root.appending(path: "Tools/film/timeline.json")))
CTFontManagerRegisterFontsForURL(root.appending(path: "Shared/Fonts/Gabarito.ttf") as CFURL, .process, nil)
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }
func clamp(_ x: Double, _ a: Double = 0, _ b: Double = 1) -> Double { min(max(x, a), b) }
func ease(_ x: Double) -> Double { let x = clamp(x); return x * x * x * (x * (x * 6 - 15) + 10) }
func easeOut(_ x: Double) -> Double { 1 - pow(1 - clamp(x), 3) }
func lerp(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat { a + (b - a) * t }

// MARK: - Clips

struct Touch { var t: Double, x: Double, y: Double }

final class Clip {
    let name: String, asset: AVURLAsset, track: AVAssetTrack, length: Double
    private(set) var marks: [String: Double] = [:]
    /// One finger from down to up.
    private(set) var touches: [[Touch]] = []

    init(_ name: String) {
        self.name = name
        asset = AVURLAsset(url: clips.appending(path: "\(name).mov"))
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var found: AVAssetTrack?, long = 0.0
        let a = asset
        Task.detached { found = try? await a.loadTracks(withMediaType: .video).first; long = ((try? await a.load(.duration))?.seconds) ?? 0; done.signal() }
        done.wait()
        guard let found else { fail("There's no clip called \(name)") }
        track = found; length = long
        func rows(_ file: String) -> [[String: Any]] {
            ((try? String(contentsOf: clips.appending(path: file), encoding: .utf8)) ?? "").split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        }
        let start = Double((try? String(contentsOf: clips.appending(path: "\(name).start"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        for r in rows("\(name).marks.jsonl") { marks[r["mark"] as! String] = (r["t"] as! Double) - start }
        for r in rows("\(name).touches.jsonl") {
            let p = Touch(t: (r["t"] as! Double) - start, x: r["x"] as! Double, y: r["y"] as! Double)
            if r["phase"] as! String == "down" || touches.isEmpty { touches.append([p]) } else { touches[touches.count - 1].append(p) }
        }
        // Each touch also has a mark of its own, named after the tap mark that follows it: `meet!` is when the finger came down.
        for f in touches { if let m = marks.filter({ $0.value >= f[0].t && !$0.key.hasPrefix("see-") && !$0.key.hasSuffix("!") }).min(by: { $0.value < $1.value }) { marks[m.key + "!"] = f[0].t } }
    }

    func time(_ s: String) -> Double {
        if let t = Double(s) { return t }
        if let t = marks[s] { return t }
        // The longest mark that starts it, then the offset.
        for m in marks.keys.sorted(by: { $0.count > $1.count }) where s.hasPrefix(m) { if let d = Double(s.dropFirst(m.count)) { return marks[m]! + d } }
        fail("\(name) has no moment called \(s). It has: \(marks.sorted { $0.value < $1.value }.map { "\($0.key) \(String(format: "%.2f", $0.value))" }.joined(separator: ", "))")
    }
}
nonisolated(unsafe) var opened: [String: Clip] = [:]
func clip(_ n: String) -> Clip { if let c = opened[n] { return c }; let c = Clip(n); opened[n] = c; return c }

/// Hands out a clip's frames in order, each held until the next one is due.
final class Player {
    let shot: Timeline.Shot, clip: Clip, from: Double, speed: Double
    private var reader: AVAssetReader?, out: AVAssetReaderTrackOutput?
    private var now: (t: Double, image: CGImage)?, next: (t: Double, image: CGImage)?

    init(_ s: Timeline.Shot) {
        let c = film_clip(s.clip), start = c.time(s.from)
        shot = s; clip = c; from = start
        speed = s.to.map { (c.time($0) - start) / s.len } ?? s.speed ?? 1
        if speed <= 0 { fail("\(s.clip) from \(s.from) runs backwards") }
    }
    func time(_ t: Double) -> Double { from + t * speed }

    private func read() -> (t: Double, image: CGImage)? {
        while let b = out?.copyNextSampleBuffer() {
            guard let p = CMSampleBufferGetImageBuffer(b) else { continue }
            return (b.presentationTimeStamp.seconds, picture(p))
        }
        return nil
    }
    func frame(_ t: Double) -> CGImage {
        let t = time(t)
        if reader == nil {
            let r = try! AVAssetReader(asset: clip.asset)
            let o = AVAssetReaderTrackOutput(track: clip.track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            o.alwaysCopiesSampleData = false
            // A simulator only films what changes, so the frame on screen may be from well before.
            r.timeRange = CMTimeRange(start: CMTime(seconds: max(0, from - 4), preferredTimescale: 600), end: CMTime(seconds: from + shot.len * speed + 0.5, preferredTimescale: 600))
            r.add(o); r.startReading(); reader = r; out = o
            now = read(); next = read()
        }
        while let n = next, n.t <= t + 0.004 { now = n; next = read() }
        guard let now else { fail("\(shot.clip) has no picture at \(t)") }
        return now.image
    }
    func close() { reader?.cancelReading(); reader = nil; out = nil; now = nil; next = nil }
}
func film_clip(_ n: String) -> Clip { clip(n) }

/// The numbers as they are, with no colour matching: what the simulator drew is what goes in.
func picture(_ p: CVPixelBuffer) -> CGImage {
    CVPixelBufferLockBaseAddress(p, .readOnly); defer { CVPixelBufferUnlockBaseAddress(p, .readOnly) }
    let w = CVPixelBufferGetWidth(p), h = CVPixelBufferGetHeight(p), row = CVPixelBufferGetBytesPerRow(p)
    let data = Data(bytes: CVPixelBufferGetBaseAddress(p)!, count: row * h)
    return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: sRGB, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                   provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
}

// MARK: - Cloth

func paint(_ h: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: sRGB, components: [CGFloat(h >> 16 & 255) / 255, CGFloat(h >> 8 & 255) / 255, CGFloat(h & 255) / 255, a])! }
let inky = Hue.ink.light, page = Hue.canvas.light
extension Cloth {
    var words: UInt32 { isDeep ? 0xFFFFFF : inky }
    var thread: CGColor { isDeep ? paint(0xFFFFFF, 0.42) : paint(inky, 0.38) }
}

let landing = Spring(duration: 0.18, bounce: 0.3)
/// The app's own sewing motion, `t` seconds after the piece is let go: how far it's still lifted, and how much of its stitches are in.
func sewing(_ t: Double) -> (lift: Double, thread: Double) {
    (t >= 1 ? 0 : 1 - landing.value(target: 1.0, time: max(0, t)), UnitCurve.easeInOut.value(at: clamp((t - 0.18) / 0.45)))
}

/// Draws something the way a piece of cloth lands: from 14 pt up, turned 2 degrees, 1.06 times as big, about its top edge.
func landed(_ g: CGContext, _ box: CGRect, lift: Double, k: CGFloat, turn: Double = 2, _ draw: () -> Void) {
    g.saveGState(); defer { g.restoreGState() }
    g.translateBy(x: box.midX, y: box.minY - 14 * k * lift)
    g.rotate(by: -turn * lift * .pi / 180); g.scaleBy(x: 1 + 0.06 * lift, y: 1 + 0.06 * lift)
    g.translateBy(x: -box.midX, y: -box.minY)
    draw()
}

/// One piece. `k` is how many pixels a point of the app is here, so prints and stitches keep their proportions.
func piece(_ g: CGContext, _ outline: PieceOutline, _ cloth: Cloth, k: CGFloat, t: Double, plain: Bool = false, seam: CGFloat = 3, stitched: Bool = true) {
    guard t >= 0 else { return }
    let (lift, thread) = sewing(t), box = outline.bounds
    landed(g, box, lift: lift, k: k) {
        let o = PieceOutline(points: outline.points.map { CGPoint(x: $0.x / k, y: $0.y / k) }).inset(seam / 2), b = o.bounds
        g.saveGState(); defer { g.restoreGState() }
        g.scaleBy(x: k, y: k)
        g.saveGState()
        g.addPath(o.path.cgPath); g.clip()
        g.setFillColor(plain ? paint(Hue.plainCloth.light) : paint(cloth.hue.light)); g.fill(b.insetBy(dx: -1, dy: -1))
        if !plain, !cloth.isDeep {
            g.setFillColor(CGColor(colorSpace: sRGB, components: [1, 1, 1, Print.strength(cloth)])!)
            g.addPath(Print(cloth: cloth).path(in: b).cgPath); g.fillPath()
            if cloth == .lilac { g.addPath(Print(cloth: cloth, second: true).path(in: b).cgPath); g.fillPath() }
        }
        g.restoreGState()
        if stitched, thread > 0 {
            let side = min(b.width, b.height), line = o.inset(min(7.5, side * 0.2)).path.trimmedPath(from: 0, to: thread)
            stroke(g, line, plain ? paint(inky) : cloth.thread, plain ? Stroke.miss() : Stroke.stitch())
        }
    }
}
func stroke(_ g: CGContext, _ p: Path, _ c: CGColor, _ s: StrokeStyle) {
    g.setStrokeColor(c); g.setLineWidth(s.lineWidth); g.setLineCap(s.lineCap); g.setLineJoin(.round); g.setLineDash(phase: 0, lengths: s.dash)
    g.addPath(p.cgPath); g.strokePath(); g.setLineDash(phase: 0, lengths: [])
}

func box(_ r: CGRect) -> PieceOutline { PieceOutline(points: [r.origin, CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]) }

/// The app icon's log cabin, a piece at a time.
func cabin(_ g: CGContext, _ r: CGRect, t: Double, every: Double) {
    let k = r.width / 170
    for (i, p) in CoachMark.cabin().pieces.enumerated() {
        let f = CGRect(x: r.minX + p.frame.minX * r.width, y: r.minY + p.frame.minY * r.height, width: p.frame.width * r.width, height: p.frame.height * r.height)
        piece(g, box(f), p.patch.cloth, k: k, t: t - Double(i) * every, seam: 2.4)
    }
}

// MARK: - Words

func font(_ size: CGFloat, _ weight: CGFloat = 800) -> CTFont {
    CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: "Gabarito-Regular", kCTFontVariationAttribute: [0x77676874: weight]] as CFDictionary), size, nil)
}
/// Lines of text, left aligned. `y` is the top of the first line.
func words(_ g: CGContext, _ s: String, x: CGFloat, y: CGFloat, size: CGFloat, color: CGColor, weight: CGFloat = 800, leading: CGFloat = 1.03) {
    let f = font(size, weight)
    for (i, l) in s.split(separator: "\n").enumerated() {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(l), attributes: [.init(kCTFontAttributeName as String): f, .init(kCTForegroundColorAttributeName as String): color, .init(kCTKernAttributeName as String): -0.02 * size]))
        g.saveGState()
        g.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        g.textPosition = CGPoint(x: x, y: y + CTFontGetAscent(f) + CGFloat(i) * size * leading)
        CTLineDraw(line, g)
        g.restoreGState()
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        if x + width > W - 60 { FileHandle.standardError.write(Data("Too wide: \(l) (\(Int(width)) px)\n".utf8)) }
    }
}

/// Captions come in on the beat in 0.2 s, from 14 px below.
func caption(_ g: CGContext, _ s: String, _ color: UInt32, t: Double) {
    let p = easeOut(t / 0.2); guard p > 0 else { return }
    g.saveGState(); g.setAlpha(p)
    words(g, s, x: 80, y: 226 + 14 * (1 - p), size: 88, color: paint(color))
    g.restoreGState()
}

// MARK: - The quilt it opens with

/// Rectangles whose shared corners are a little off true, the way the app cuts a day.
let opening: [(outline: PieceOutline, cloth: Cloth)] = {
    let r: [(CGRect, Cloth)] = [
        (.init(x: 0, y: 1240, width: 640, height: 330), .crimson),
        (.init(x: 0, y: 0, width: 420, height: 310), .mustard), (.init(x: 640, y: 1240, width: 440, height: 330), .sky),
        (.init(x: 420, y: 0, width: 660, height: 310), .navy), (.init(x: 0, y: 1570, width: 370, height: 350), .pink),
        (.init(x: 0, y: 310, width: 690, height: 270), .teal), (.init(x: 370, y: 1570, width: 350, height: 350), .plum),
        (.init(x: 690, y: 310, width: 390, height: 270), .lilac), (.init(x: 720, y: 1570, width: 360, height: 350), .mustard),
    ]
    let corners = Array(Set(r.flatMap { box($0.0).points.map { [$0.x, $0.y] } })).sorted { ($0[1], $0[0]) < ($1[1], $1[0]) }
    var random = SeededRandom("nines")
    // The seams that touch the words and the rim stay straight.
    let moved = Dictionary(uniqueKeysWithValues: corners.map { c in
        let dx = random.jitter(16), dy = random.jitter(12)
        return (c, CGPoint(x: c[0] + (c[0] == 0 || c[0] == W ? 0 : dx), y: c[1] + ([0, 580, 1240, H].contains(c[1]) ? 0 : dy)))
    })
    return r.map { f, cloth in
        func on(_ a: CGPoint, _ b: CGPoint) -> [CGPoint] {
            corners.map { CGPoint(x: $0[0], y: $0[1]) }.filter { p in
                a.y == b.y ? p.y == a.y && p.x >= min(a.x, b.x) && p.x < max(a.x, b.x) || p == a && p != b : p.x == a.x && p.y >= min(a.y, b.y) && p.y < max(a.y, b.y) || p == a && p != b
            }.filter { $0 != b }.sorted { hypot($0.x - a.x, $0.y - a.y) < hypot($1.x - a.x, $1.y - a.y) }
        }
        let c = box(f).points
        return (PieceOutline(points: c.indices.flatMap { on(c[$0], c[($0 + 1) % 4]) }.map { moved[[$0.x, $0.y]]! }), cloth)
    }
}()

func quilt(_ g: CGContext, _ t: Double) {
    for (i, p) in opening.enumerated() { piece(g, p.outline, p.cloth, k: 3, t: i == 0 ? t - 1.25 + lead : t - 2.5 - Double(i - 1) * 0.3125 + lead) }
}
/// A piece is let go this long before the beat it lands on.
let lead = 0.09

func lockup(_ g: CGContext, _ t: Double, top: CGFloat, every: Double, tagline: String?) {
    cabin(g, CGRect(x: 80, y: top, width: 400, height: 400), t: t, every: every)
    let p = easeOut((t - (tagline == nil ? 0.625 : 0.3)) / 0.2)
    if p > 0 { g.saveGState(); g.setAlpha(p); words(g, "Nines", x: 530, y: top + 82, size: 196, color: paint(inky)); g.restoreGState() }
    if let tagline {
        let p = easeOut((t - 0.625) / 0.2)
        if p > 0 { g.saveGState(); g.setAlpha(p); words(g, tagline, x: 80, y: top + 470 + 14 * (1 - p), size: 92, color: paint(inky)); g.restoreGState() }
    }
}

// MARK: - The phone

let phoneWidth: CGFloat = 760, points: CGFloat = 402, pk = phoneWidth / points, phoneTop: CGFloat = 464, bezel: CGFloat = 13, band: CGFloat = 451

final class Reel {
    let scene: Timeline.Scene, end: Double, players: [(start: Double, player: Player)]
    init(_ s: Timeline.Scene, end: Double) {
        scene = s; self.end = end
        var at = 0.0
        players = (s.shots ?? []).map { defer { at += $0.len }; return (at, Player($0)) }
        if !players.isEmpty, abs(at - (end - s.at)) > 0.02 { fail("The shots at \(s.at) s last \(at) s, not \(end - s.at)") }
    }
    func picked(_ t: Double) -> Int { max(0, players.lastIndex { $0.start <= t + 1e-6 } ?? 0) }

    struct Look { var image: CGImage, under: (CGImage, Double)?, zoom: Double, x: CGFloat, y: CGFloat, top: Double?, held: Double, dot: (x: Double, y: Double, alpha: Double, size: Double)? }

    /// Called in order, on one thread.
    func look(_ t: Double) -> Look? {
        guard !players.isEmpty else { return nil }
        let i = picked(t), (start, p) = players[i], image = p.frame(t - start)
        if i > 1 { players[i - 2].player.close() }
        var under: (CGImage, Double)?
        if i > 0, let f = p.shot.fade, t - start < f { let q = players[i - 1]; under = (q.player.frame(q.player.shot.len - 0.001), (t - start) / f) }
        // Eased between the pushes, one after the other.
        var zoom = 1.0, x: CGFloat = points / 2, y: CGFloat = 0, top: Double?, held = 0.0
        for q in scene.push ?? [] {
            let over = q.over ?? 0.6, inn = ease((t - q.at) / over), out = q.until.map { ease((t - $0) / (q.out ?? over)) } ?? 0, e = inn * (1 - out)
            zoom = zoom + (q.zoom - zoom) * e
            if t >= q.at {
                x = q.x; y = q.y
                if let a = q.top { top = top.map { $0 + (a - $0) * inn } ?? a; held = (held + (1 - held) * inn) * (1 - out) } else { top = nil; held = 0 }
            }
        }
        var dot: (x: Double, y: Double, alpha: Double, size: Double)?
        if scene.dots != false {
            let c = p.time(t - start)
            for f in p.clip.touches {
                let down = f[0].t, up = max(f.last!.t, down + 0.12), s = p.speed
                let near = clamp(1 + (c - down) / (0.16 * s)) * clamp(1 - (c - up) / (0.15 * s))
                guard near > 0, near > dot?.alpha ?? 0 else { continue }
                var at = (f[0].x, f[0].y)
                if let j = f.lastIndex(where: { $0.t <= c }) {
                    at = (f[j].x, f[j].y)
                    if j + 1 < f.count { let a = f[j], b = f[j + 1], m = clamp((c - a.t) / max(b.t - a.t, 0.001)); at = (a.x + (b.x - a.x) * m, a.y + (b.y - a.y) * m) }
                }
                dot = (at.0, at.1, near, c < down ? 1.35 - 0.35 * clamp(1 + (c - down) / (0.16 * s)) : c > up ? 1 + 0.3 * clamp((c - up) / (0.15 * s)) : 1)
            }
        }
        return Look(image: image, under: under, zoom: zoom, x: x, y: y, top: top, held: held, dot: dot)
    }
    func close() { players.forEach { $0.player.close() } }
}

func phone(_ g: CGContext, _ l: Reel.Look) {
    let h = phoneWidth * CGFloat(l.image.height) / CGFloat(l.image.width), left = (W - phoneWidth) / 2, z = CGFloat(l.zoom)
    // What's pushed in on moves towards the middle of the room under the caption.
    let fx = left + l.x * pk, fy = phoneTop + l.y * pk
    g.saveGState(); defer { g.restoreGState() }
    if z > 1.0001 {
        let e = min(1, (Double(z) - 1) / 0.25), ty = l.top.map { lerp(fy, band + (l.y - CGFloat($0)) * pk * z, l.held) } ?? lerp(fy, min(fy, 1160), e)
        var tx = fx + (W / 2 - fx) * min(1, (z - 1) * 2.2)
        // No further than the phone's own edge.
        let l0 = tx - (fx - left) * z, r0 = l0 + phoneWidth * z
        if phoneWidth * z > W - 60 { if l0 > 30 { tx -= l0 - 30 }; if r0 < W - 30 { tx += W - 30 - r0 } } else { tx += (W - phoneWidth * z) / 2 - l0 }
        g.translateBy(x: tx, y: ty); g.scaleBy(x: z, y: z); g.translateBy(x: -fx, y: -fy)
    }
    let screen = CGRect(x: left, y: phoneTop, width: phoneWidth, height: h), r = 55 * pk
    g.setFillColor(paint(0x0E090C))
    g.addPath(RoundedRectangle(cornerRadius: r + bezel, style: .continuous).path(in: screen.insetBy(dx: -bezel, dy: -bezel)).cgPath); g.fillPath()
    g.addPath(RoundedRectangle(cornerRadius: r, style: .continuous).path(in: screen).cgPath); g.clip()
    func put(_ i: CGImage) { g.saveGState(); g.translateBy(x: screen.minX, y: screen.maxY); g.scaleBy(x: 1, y: -1); g.draw(i, in: CGRect(origin: .zero, size: screen.size)); g.restoreGState() }
    g.interpolationQuality = .high
    if let u = l.under { put(u.0); g.setAlpha(u.1); put(l.image); g.setAlpha(1) } else { put(l.image) }
    if let d = l.dot {
        let x = left + d.x * pk, y = phoneTop + d.y * pk, s = 17 * pk * d.size, c = CGRect(x: x - s, y: y - s, width: s * 2, height: s * 2)
        g.setFillColor(paint(inky, 0.34 * d.alpha)); g.fillEllipse(in: c)
        g.setStrokeColor(paint(0xFFFFFF, 0.9 * d.alpha)); g.setLineWidth(3.5); g.setLineCap(.round); g.setLineDash(phase: 0, lengths: [9, 9.4]); g.strokeEllipse(in: c.insetBy(dx: 7, dy: 7)); g.setLineDash(phase: 0, lengths: [])
    }
}

// MARK: - A frame

let reels: [Reel] = timeline.scenes.enumerated().map { i, s in Reel(s, end: i + 1 < timeline.scenes.count ? timeline.scenes[i + 1].at : timeline.length) }

struct Frame { var t: Double, scene: Int, look: Reel.Look?, last: (scene: Int, look: Reel.Look?)? }

/// How long the last scene stays under the cloth that covers it.
let covered = lead + 0.35
nonisolated(unsafe) var kept: [Int: Reel.Look] = [:]
func plan(_ t: Double) -> Frame {
    // A scene's cloth is let go just before its beat.
    let i = timeline.scenes.lastIndex { $0.at - ($0.cloth != nil || $0.kind == "end" ? lead : 0) <= t + 1e-6 } ?? 0, s = timeline.scenes[i], local = max(0, t - s.at)
    let look = reels[i].look(min(local, reels[i].end - s.at - 0.001))
    var last: (Int, Reel.Look?)?
    if i > 0, t - s.at + lead < covered { last = (i - 1, kept[i - 1] ?? reels[i - 1].look(reels[i - 1].end - timeline.scenes[i - 1].at - 0.001)) }
    if let look { kept[i] = look }
    if i > 1 { reels[i - 2].close(); kept[i - 2] = nil }
    return Frame(t: t, scene: i, look: look, last: last)
}

func scene(_ g: CGContext, _ i: Int, _ look: Reel.Look?, _ t: Double) {
    let s = timeline.scenes[i], local = t - s.at, full = CGRect(x: 0, y: 0, width: W, height: H)
    switch s.kind {
    case "opening":   // the first three scenes are one
        g.setFillColor(paint(page)); g.fill(full)
        quilt(g, t)
        if t < 2.5 { let p = easeOut(t / 0.2); g.saveGState(); g.setAlpha(p); words(g, "You don’t\nneed a\nperfect plan.", x: 76, y: 622, size: 166, color: paint(inky)); g.restoreGState() }
        else if t < 5 { let p = easeOut((t - 2.5) / 0.2); g.saveGState(); g.setAlpha(p); words(g, "You need\none you’ll\nkeep.", x: 76, y: 622, size: 166, color: paint(inky)); g.restoreGState() }
        else { lockup(g, t - 5 + lead, top: 710, every: 0.078, tagline: nil) }
    case "end":
        let (lift, _) = sewing(local + lead)
        landed(g, full, lift: lift, k: 3) { g.setFillColor(paint(page)); g.fill(full.insetBy(dx: 0, dy: 0)) }
        // Once the words are in, the quilt comes back round them, a piece every half beat. It's all sewn by 78.5 s.
        for (i, n) in [1, 4, 3, 6, 5, 8, 7].enumerated() { piece(g, opening[n].outline, opening[n].cloth, k: 3, t: local - 0.9375 - Double(i) * 0.3125 + lead) }
        lockup(g, local, top: 745, every: 0.078, tagline: "The coach that\ncounts showing up.")
    default:
        let cloth = s.cloth ?? .teal
        piece(g, box(full), cloth, k: 3, t: local + lead, seam: 0)
        if let look {
            let (lift, _) = sewing(local + 0.02)
            if local + 0.02 >= 0 { landed(g, CGRect(x: (W - phoneWidth) / 2, y: phoneTop, width: phoneWidth, height: H - phoneTop), lift: lift, k: 3) { phone(g, look) } }
            // Pushed in, the phone goes under the cloth the words are on.
            if look.zoom > 1.0001 {
                g.saveGState(); g.clip(to: CGRect(x: 0, y: 0, width: W, height: band)); piece(g, box(full), cloth, k: 3, t: 9, seam: 0); g.restoreGState()
                let a = clamp((look.zoom - 1) / 0.08)
                g.saveGState(); g.setAlpha(a); g.scaleBy(x: 3, y: 3)
                stroke(g, Path { $0.move(to: CGPoint(x: 7.5, y: band / 3 - 7.5)); $0.addLine(to: CGPoint(x: W / 3 - 7.5, y: band / 3 - 7.5)) }, cloth.thread, Stroke.stitch())
                g.restoreGState()
            }
        }
        if let c = s.caption { caption(g, c, cloth.words, t: local) }
    }
}

func draw(_ f: Frame, _ g: CGContext) {
    g.saveGState(); defer { g.restoreGState() }
    g.translateBy(x: 0, y: H); g.scaleBy(x: 1, y: -1)
    if let l = f.last { scene(g, l.scene, l.look, min(f.t, timeline.scenes[f.scene].at - 0.001)) }
    // Letting go early: the first moments of a scene are before its own start.
    scene(g, f.scene, f.look, f.t)
}

func context(_ data: UnsafeMutableRawPointer? = nil, row: Int = 0) -> CGContext {
    CGContext(data: data, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: row, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
}
func save(_ i: CGImage, _ url: URL) {
    let jpg = url.pathExtension == "jpg", d = CGImageDestinationCreateWithURL(url as CFURL, (jpg ? UTType.jpeg : .png).identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, i, [kCGImageDestinationLossyCompressionQuality: 0.86] as CFDictionary)
    if !CGImageDestinationFinalize(d) { fail("Couldn't write \(url.path)") }
}

/// Pictures in rows, each with a line under it.
func sheet(_ all: [(CGImage, String)], columns: Int, width: CGFloat, to url: URL) {
    let gap: CGFloat = 16, label: CGFloat = 40, h = width * CGFloat(all[0].0.height) / CGFloat(all[0].0.width), rows = (all.count + columns - 1) / columns
    let size = CGSize(width: CGFloat(columns) * (width + gap) + gap, height: CGFloat(rows) * (h + label + gap) + gap)
    let g = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    g.setFillColor(paint(0xFFFFFF)); g.fill(CGRect(origin: .zero, size: size)); g.interpolationQuality = .high
    for (n, x) in all.enumerated() {
        let left = gap + CGFloat(n % columns) * (width + gap), top = gap + CGFloat(n / columns) * (h + label + gap)
        g.draw(x.0, in: CGRect(x: left, y: size.height - top - h, width: width, height: h))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: x.1, attributes: [.init(kCTFontAttributeName as String): font(24, 700), .init(kCTForegroundColorAttributeName as String): paint(inky)]))
        g.textPosition = CGPoint(x: left + 2, y: size.height - top - h - 28); CTLineDraw(line, g)
    }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    save(g.makeImage()!, url)
}

/// Frames at any moments, drawn for looking at.
func stills(_ times: [Double]) -> [(Double, CGImage)] {
    var out: [(Double, CGImage)] = []
    for t in times.sorted() { let g = context(); draw(plan((t * fps).rounded() / fps), g); out.append((t, g.makeImage()!)) }
    return out
}

// MARK: - Writing the film

func render(from: Double, to: Double, _ url: URL) {
    try? FileManager.default.removeItem(at: url)
    let w = try! AVAssetWriter(outputURL: url, fileType: .mp4)
    w.shouldOptimizeForNetworkUse = true
    let colour: [String: Any] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(W), AVVideoHeightKey: Int(H), AVVideoColorPropertiesKey: colour,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 5_300_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel, AVVideoExpectedSourceFrameRateKey: 60, AVVideoMaxKeyFrameIntervalKey: 120, AVVideoH264EntropyModeKey: AVVideoH264EntropyModeCABAC],
    ])
    let feed = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: Int(W), kCVPixelBufferHeightKey as String: Int(H), kCVPixelBufferIOSurfacePropertiesKey as String: [:]])
    let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000])
    video.expectsMediaDataInRealTime = false; sound.expectsMediaDataInRealTime = false
    w.add(video); w.add(sound); w.startWriting(); w.startSession(atSourceTime: .zero)

    // Any sound file can be swapped in here.
    let music = AVURLAsset(url: root.appending(path: "film/music.m4a")), ready = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var track: AVAssetTrack?
    Task.detached { track = try? await music.loadTracks(withMediaType: .audio).first; ready.signal() }; ready.wait()
    let reader = try! AVAssetReader(asset: music), pcm = AVAssetReaderTrackOutput(track: track!, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
    reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48000), duration: CMTime(seconds: to - from, preferredTimescale: 48000))
    reader.add(pcm); reader.startReading()
    let heard = DispatchSemaphore(value: 0), shift = CMTime(seconds: from, preferredTimescale: 48000)
    sound.requestMediaDataWhenReady(on: DispatchQueue(label: "sound")) {
        while sound.isReadyForMoreMediaData {
            guard let b = pcm.copyNextSampleBuffer() else { sound.markAsFinished(); heard.signal(); return }
            CMSampleBufferSetOutputPresentationTimeStamp(b, newValue: b.presentationTimeStamp - shift); sound.append(b)
        }
    }

    let count = Int(((to - from) * fps).rounded()), batch = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 3)), began = Date.now
    var n = 0
    while n < count {
        autoreleasepool {
            let group = (n..<min(count, n + batch)).map { plan(from + Double($0) / fps) }
            nonisolated(unsafe) var buffers = [CVPixelBuffer?](repeating: nil, count: group.count)
            for i in group.indices { CVPixelBufferPoolCreatePixelBuffer(nil, feed.pixelBufferPool!, &buffers[i]) }
            let ready = buffers.map { $0! }
            DispatchQueue.concurrentPerform(iterations: group.count) { i in
                autoreleasepool {
                    let b = ready[i]
                    CVPixelBufferLockBaseAddress(b, [])
                    draw(group[i], context(CVPixelBufferGetBaseAddress(b), row: CVPixelBufferGetBytesPerRow(b)))
                    CVPixelBufferUnlockBaseAddress(b, [])
                    for (k, v) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2), (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2), (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)] { CVBufferSetAttachment(b, k, v, .shouldPropagate) }
                }
            }
            for (i, b) in ready.enumerated() {
                while !video.isReadyForMoreMediaData { usleep(2000) }
                if !feed.append(b, withPresentationTime: CMTime(value: CMTimeValue(n + i), timescale: 60)) { fail("Writing stopped: \(String(describing: w.error))") }
            }
        }
        n += batch
    }
    video.markAsFinished(); heard.wait()
    w.endSession(atSourceTime: CMTime(value: CMTimeValue(count), timescale: 60))
    let done = DispatchSemaphore(value: 0); w.finishWriting { done.signal() }; done.wait()
    guard w.status == .completed else { fail("Couldn't finish: \(String(describing: w.error))") }
    print(String(format: "%@: %d frames in %.0f s", url.lastPathComponent, count, Date.now.timeIntervalSince(began)))
}

/// A film's own frames, for checking what was really written.
func frames(_ url: URL, _ times: [Double], width: CGFloat? = nil) -> [CGImage] {
    let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; g.appliesPreferredTrackTransform = true
    if let width { g.maximumSize = CGSize(width: width, height: 9999) }
    return times.compactMap { t in try? g.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) }
}

switch args.dropFirst().first {
case "render":
    let from = Double(args.count > 3 ? args[3] : "") ?? 0, to = Double(args.count > 4 ? args[4] : "") ?? timeline.length
    render(from: from, to: to, URL(fileURLWithPath: args[2]))
case "still":   // still folder t t t: full size
    for (t, i) in stills(args.dropFirst(3).compactMap(Double.init)) { save(i, URL(fileURLWithPath: args[2]).appending(path: String(format: "%05.2f.png", t))) }
case "look":    // look out.jpg columns width t t t: a sheet of frames as they'd be drawn
    sheet(stills(args.dropFirst(5).compactMap(Double.init)).map { ($0.1, String(format: "%.2f s", $0.0)) }, columns: Int(args[3])!, width: Double(args[4])!, to: URL(fileURLWithPath: args[2]))
case "sheets":  // sheets film.mp4 folder: a frame every 1.25 s
    let times = Array(stride(from: 0.0, to: timeline.length, by: 1.25)).map { $0 + 0.6 }, all = zip(frames(URL(fileURLWithPath: args[2]), times, width: 720), times).map { ($0, String(format: "%.2f s", $1)) }
    for (n, s) in stride(from: 0, to: all.count, by: 16).enumerated() { sheet(Array(all[s..<min(all.count, s + 16)]), columns: 4, width: 400, to: URL(fileURLWithPath: args[3]).appending(path: "sheet-\(n + 1).jpg")) }
case "clips":   // clips out.jpg columns width clip@moment clip@moment ...
    let all = args.dropFirst(5).map { a -> (CGImage, String) in let p = a.split(separator: "@", maxSplits: 1).map(String.init), c = clip(p[0]), t = min(c.time(p[1]), c.length - 0.1); return (frames(clips.appending(path: "\(p[0]).mov"), [max(0, t)], width: 804)[0], a) }
    sheet(all, columns: Int(args[3])!, width: Double(args[4])!, to: URL(fileURLWithPath: args[2]))
case "marks":
    for n in args.dropFirst(2) { let c = clip(n); print("\(n) \(String(format: "%.1f", c.length)) s, \(c.touches.count) touches"); for m in c.marks.sorted(by: { $0.value < $1.value }) { print(String(format: "  %7.2f  %@", m.value, m.key)) } }
default: fail("render out.mp4 [from to] | still folder t... | look out.jpg columns width t... | sheets film.mp4 folder | clips out.jpg columns width clip@moment... | marks clip...")
}
