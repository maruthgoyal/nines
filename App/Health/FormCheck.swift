import AVFoundation
import UIKit
import Vision

/// Pulls stills from a set, finds the body in each on the phone, and measures the
/// angles that matter. The coach gets both; the angles alone work without a network.
struct FormCheck: Sendable {
    struct Still: Identifiable, Sendable {
        var id: Double { time }
        let time: Double
        let image: UIImage
        /// Normalised, origin bottom left.
        let joints: [String: CGPoint]
        let angles: [String: Double]
    }

    static func analyze(_ url: URL, count: Int = 12) async throws -> [Still] {
        let asset = AVURLAsset(url: url)
        let length = try await asset.load(.duration).seconds
        guard length > 0.3 else { throw StoreError("That clip is too short to judge.") }
        guard length <= 90 else { throw StoreError("Keep it under 90 seconds. One set is plenty.") }
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 900, height: 900)
        g.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        g.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
        // Look at more moments than we send, then keep the ones that show the movement's extremes.
        let looks = min(48, max(count, Int(length * 6)))
        let times = (0..<looks).map { CMTime(seconds: length * (Double($0) + 0.5) / Double(looks), preferredTimescale: 600) }
        var stills: [Still] = []
        for await r in g.images(for: times) {
            guard case .success(_, let cg, let at) = r else { continue }
            let joints = (try? pose(cg)) ?? [:]
            stills.append(Still(time: at.seconds, image: UIImage(cgImage: cg), joints: joints, angles: angles(joints, size: CGSize(width: cg.width, height: cg.height))))
        }
        guard !stills.isEmpty else { throw StoreError("Couldn't read that video.") }
        return pick(stills, count)
    }

    private static func pose(_ image: CGImage) throws -> [String: CGPoint] {
        let request = VNDetectHumanBodyPoseRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        guard let body = request.results?.max(by: { $0.confidence < $1.confidence }) else { return [:] }
        let names: [(String, VNHumanBodyPoseObservation.JointName)] = [
            ("neck", .neck), ("leftShoulder", .leftShoulder), ("rightShoulder", .rightShoulder), ("leftElbow", .leftElbow), ("rightElbow", .rightElbow),
            ("leftWrist", .leftWrist), ("rightWrist", .rightWrist), ("leftHip", .leftHip), ("rightHip", .rightHip),
            ("leftKnee", .leftKnee), ("rightKnee", .rightKnee), ("leftAnkle", .leftAnkle), ("rightAnkle", .rightAnkle),
        ]
        return names.reduce(into: [:]) { out, n in
            if let p = try? body.recognizedPoint(n.1), p.confidence > 0.35 { out[n.0] = p.location }
        }
    }

    static let limbs = [("leftShoulder", "rightShoulder"), ("leftHip", "rightHip"), ("leftShoulder", "leftHip"), ("rightShoulder", "rightHip"),
                        ("leftShoulder", "leftElbow"), ("leftElbow", "leftWrist"), ("rightShoulder", "rightElbow"), ("rightElbow", "rightWrist"),
                        ("leftHip", "leftKnee"), ("leftKnee", "leftAnkle"), ("rightHip", "rightKnee"), ("rightKnee", "rightAnkle")]

    static func angles(_ j: [String: CGPoint], size: CGSize) -> [String: Double] {
        func p(_ n: String) -> CGPoint? { j[n].map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) } }
        func angle(_ a: String, _ b: String, _ c: String) -> Double? {
            guard let a = p(a), let b = p(b), let c = p(c) else { return nil }
            let u = (a.x - b.x, a.y - b.y), v = (c.x - b.x, c.y - b.y)
            let d = hypot(u.0, u.1) * hypot(v.0, v.1)
            guard d > 0 else { return nil }
            return Foundation.acos(max(-1, min(1, (u.0 * v.0 + u.1 * v.1) / d))) * 180 / .pi
        }
        var out: [String: Double] = [:]
        for s in ["left", "right"] {
            out["\(s) knee"] = angle("\(s)Hip", "\(s)Knee", "\(s)Ankle")
            out["\(s) hip"] = angle("\(s)Shoulder", "\(s)Hip", "\(s)Knee")
            out["\(s) elbow"] = angle("\(s)Shoulder", "\(s)Elbow", "\(s)Wrist")
            if let sh = p("\(s)Shoulder"), let h = p("\(s)Hip") { out["\(s) torso lean"] = abs(atan2(sh.x - h.x, sh.y - h.y)) * 180 / .pi }
        }
        return out
    }

    /// Evenly spaced stills, plus the deepest and tallest moments.
    static func pick(_ all: [Still], _ count: Int) -> [Still] {
        guard all.count > count else { return all }
        var keep = Set<Int>()
        func bend(_ s: Still) -> Double? {
            let v = ["left knee", "right knee", "left hip", "right hip", "left elbow", "right elbow"].compactMap { s.angles[$0] }
            return v.isEmpty ? nil : v.min()
        }
        let ranked = all.indices.filter { bend(all[$0]) != nil }.sorted { bend(all[$0])! < bend(all[$1])! }
        if let lo = ranked.first { keep.insert(lo) }
        if let hi = ranked.last { keep.insert(hi) }
        for i in 0..<count where keep.count < count { keep.insert(i * (all.count - 1) / (count - 1)) }
        return keep.sorted().map { all[$0] }
    }

    static func summary(_ stills: [Still], exercise: String) -> String {
        let lines = stills.enumerated().map { i, s in
            let a = s.angles.sorted { $0.key < $1.key }.map { "\($0.key) \(Int($0.value))°" }.joined(separator: ", ")
            return "Frame \(i + 1) at \(String(format: "%.1f", s.time))s: \(a.isEmpty ? "no body found" : a)"
        }
        return "<form_check exercise=\"\(exercise)\">\nStills in time order, with 2D joint angles measured on the phone from this camera angle (180° is straight). They can be wrong when a joint is hidden or the camera isn't square on.\n\(lines.joined(separator: "\n"))\n</form_check>"
    }

    /// Widest range seen for each joint, for the on-device summary.
    static func ranges(_ stills: [Still]) -> [(name: String, low: Double, high: Double)] {
        ["knee", "hip", "elbow", "torso lean"].compactMap { j in
            let v = stills.flatMap { s in ["left", "right"].compactMap { s.angles["\($0) \(j)"] } }
            guard let lo = v.min(), let hi = v.max(), v.count > 2 else { return nil }
            return (j.capitalized, lo, hi)
        }
    }
}
