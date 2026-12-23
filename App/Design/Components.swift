import SwiftUI

extension View {
    func card(_ padding: CGFloat = 18) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.surface, in: .rect(cornerRadius: 24, style: .continuous))
    }
}

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 54)
            .background(Color.ember.opacity(enabled ? 1 : 0.35), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(.primary).frame(maxWidth: .infinity, minHeight: 54)
            .background(Color.raised, in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PrimaryButton { static var primary: PrimaryButton { .init() } }
extension ButtonStyle where Self == QuietButton { static var quiet: QuietButton { .init() } }

struct SectionTitle: View {
    let title: String
    var detail: String?
    init(_ title: String, detail: String? = nil) { self.title = title; self.detail = detail }
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
        }
        .padding(.horizontal, 4)
    }
}

/// A reliability percentage with its nines lit up.
struct NinesText: View {
    let rate: Double
    var size: CGFloat = 64
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    private var digits: String { String(Fmt.percent(rate).dropLast()) }
    /// Only leading nines count: 94.9 has one, 99.4 has two.
    private var lit: Int { rate >= 1 ? 0 : digits.filter { $0 != "." }.prefix { $0 == "9" }.count }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(attributed).font(.system(size: size * min(scale, 1.4), weight: .bold).width(.expanded)).monospacedDigit().contentTransition(.numericText())
            Text("%").font(.system(size: size * 0.42 * min(scale, 1.4), weight: .semibold).width(.expanded)).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.5)
        .accessibilityElement().accessibilityLabel("\(digits) percent")
    }

    private var attributed: AttributedString {
        var out = AttributedString(), n = 0
        for c in digits {
            var a = AttributedString(String(c))
            if c != ".", n < lit || rate >= 1 { a.foregroundColor = .ember; n += 1 }
            out += a
        }
        return out
    }
}

/// Filled for kept, a ring for an honest miss, a speck for silence.
struct OutcomeMark: View {
    let outcome: Occurrence.Outcome?
    var size: CGFloat = 10

    var body: some View {
        ZStack {
            switch outcome {
            case .kept(let f) where f >= 1: Circle().fill(Color.ember)
            case .kept(let f):
                Circle().fill(Color.ember.opacity(0.22))
                Circle().trim(from: 0, to: f).stroke(Color.ember, lineWidth: size * 0.5).rotationEffect(.degrees(-90)).padding(size * 0.25)
            case .honestMiss: Circle().strokeBorder(Color.secondary, lineWidth: max(1.5, size * 0.16))
            case .unlogged: Circle().fill(Color.secondary.opacity(0.45)).frame(width: size * 0.36, height: size * 0.36)
            case .excused: Capsule().fill(Color.secondary.opacity(0.5)).frame(width: size * 0.7, height: max(1.5, size * 0.16))
            case .pending: Circle().strokeBorder(Color.hairline, lineWidth: max(1.5, size * 0.12))
            case nil: Color.clear
            }
        }
        .frame(width: size, height: size)
    }
}

extension Occurrence.Outcome {
    var spoken: String {
        switch self {
        case .kept(let f): f >= 1 ? "Kept" : "Partly kept"
        case .honestMiss: "Missed"
        case .unlogged: "Not logged"
        case .excused: "Doesn't count"
        case .pending: "Open"
        }
    }
}

/// Wraps chips onto as many lines as they need.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? 320, subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (s, r) in zip(subviews, arrange(bounds.width, subviews).frames) {
            s.place(at: CGPoint(x: bounds.minX + r.minX, y: bounds.minY + r.minY), proposal: ProposedViewSize(r.size))
        }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + z.width > width { x = 0; y += line + spacing; line = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: z))
            x += z.width + spacing
            line = max(line, z.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + line), frames)
    }
}

struct DemoTag: View {
    var body: some View {
        Label("Demo. Sample data and a scripted coach.", systemImage: "theatermasks")
            .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 7).background(Color.raised, in: .capsule)
    }
}

enum Haptics {
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func tap() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
}
