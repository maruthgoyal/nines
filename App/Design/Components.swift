import SwiftUI

extension View {
    func card(_ padding: CGFloat = Space.l) -> some View {
        self.padding(padding).frame(maxWidth: .infinity, alignment: .leading).background(Color.surface, in: .corner(.card))
    }
    /// Controls that float over content.
    func floating(_ shape: some Shape) -> some View { background(Color.surface, in: shape) }
}

/// A solid action. It wears the cloth of the thing it acts on, or ink when there is none.
struct SolidButton: ButtonStyle {
    var cloth: Cloth?
    var height: CGFloat = 60
    /// The largest its words get. With a limit they stay on one line.
    var most: CGFloat = .infinity
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.display(19, .bold, most: most).foregroundStyle(enabled ? cloth?.ink ?? .canvas : .inkSoft).multilineTextAlignment(.center).lineLimit(most.isFinite ? 1 : 2).minimumScaleFactor(0.5)
            .padding(.horizontal, Space.m).frame(maxWidth: .infinity, minHeight: height)
            .background(enabled ? cloth?.color ?? .ink : .raised, in: .corner(.button)).pressed(configuration)
    }
}

struct QuietButton: ButtonStyle {
    var height: CGFloat = 60
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.display(18, .bold).foregroundStyle(.ink).lineLimit(1).minimumScaleFactor(0.35)
            .padding(.horizontal, Space.m).frame(maxWidth: .infinity, minHeight: height)
            .background(Color.raised, in: .corner(.button)).pressed(configuration)
    }
}

/// For owning up: a dashed outline, never filled.
struct AdmitButton: ButtonStyle {
    var height: CGFloat = 52
    var ink = Color.ink
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.display(18, .bold).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.35)
            .padding(.horizontal, Space.s).frame(maxWidth: .infinity, minHeight: height)
            .overlay { RoundedRectangle(cornerRadius: Corner.button.rawValue).inset(by: 1).stroke(ink.opacity(0.75), style: Stroke.admit) }
            .contentShape(.rect).pressed(configuration)
    }
}

/// Pause and play, on a cloth. Dashes mean a miss or giving something up, so its edge is solid.
struct EdgeButton: ButtonStyle {
    let ink: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.display(18, .bold).foregroundStyle(ink).frame(maxWidth: .infinity, minHeight: 60)
            .overlay { RoundedRectangle(cornerRadius: Corner.button.rawValue).inset(by: 1).stroke(ink, lineWidth: Stroke.line) }
            .contentShape(.rect).pressed(configuration)
    }
}

extension View {
    /// Behind the buttons that stay at the bottom of a page. What scrolls there needs `fades()`.
    func pinned() -> some View { background { Color.canvas.ignoresSafeArea(edges: .bottom).allowsHitTesting(false) } }
    /// On the scroll view above pinned buttons, before its safe area inset. The last lines fade out while there's more below, so nothing is cut in half.
    func fades(_ on: Bool = true, height: CGFloat = 24) -> some View { modifier(FadesBelow(on: on, height: height)) }
    /// Every page: ink on canvas, so nothing falls back to pure black or white.
    func onCanvas() -> some View { foregroundStyle(Color.ink).background(Color.canvas.ignoresSafeArea()) }
}

extension EnvironmentValues {
    /// How much of the bottom of the screen the floating bar takes, home indicator included. Nothing while it's away.
    @Entry var barHeight: CGFloat = 0
}

extension View {
    /// Outermost on every scrolling page under the floating bar, so its end and its pinned buttons stand clear of it.
    /// Its content brings its own air at the end, `Space.xl` or more.
    /// The status bar is clear of it too.
    func underBar() -> some View { clearTop().modifier(UnderBar()) }
    /// On every page that scrolls up to the clock: solid behind the status bar, then a short fade, so nothing shows through it.
    /// VoiceOver passes over plain colours by itself. Hiding them with `accessibilityHidden` makes it stop there, at something without a name.
    func clearTop() -> some View { modifier(ClearTop()) }
}

private struct ClearTop: ViewModifier {
    @State private var scrolled = false
    func body(content: Content) -> some View {
        content
            .scrollEdgeEffectHidden(true, for: .top)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { scrolled = $1 }
            .overlay(alignment: .top) {
                VStack(spacing: 0) {
                    Color.canvas.frame(height: 1).background(Color.canvas, ignoresSafeAreaEdges: .top).padding(.top, -1)
                    LinearGradient(colors: [.canvas, .canvas.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 12)
                }
                .opacity(scrolled ? 1 : 0).allowsHitTesting(false)
            }
    }
}

/// A page in a navigation stack isn't told about the bar, and one outside a stack is. This adds only what's missing.
struct UnderBar: ViewModifier {
    @Environment(\.barHeight) private var bar
    @State private var given: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: max(0, bar - given)).allowsHitTesting(false) }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { given = $0 }
    }
}

struct FadesBelow: ViewModifier {
    let on: Bool, height: CGFloat
    @State private var more = false

    /// How far down the content is still to come, past a rounding error.
    static func isMore(content: CGFloat, offset: CGFloat, height: CGFloat, inset: CGFloat) -> Bool { content - (offset + height - inset) > 1 }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { Self.isMore(content: $0.contentSize.height, offset: $0.contentOffset.y, height: $0.containerSize.height, inset: $0.contentInsets.bottom) } action: { more = $1 }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.canvas.opacity(0), .canvas], startPoint: .top, endPoint: .bottom).frame(height: height)
                    .opacity(on && more ? 1 : 0).animation(.quick, value: more).allowsHitTesting(false)
            }
    }
}

private extension View {
    func pressed(_ c: ButtonStyleConfiguration) -> some View { scaleEffect(c.isPressed ? 0.97 : 1).animation(.quick, value: c.isPressed) }
}

extension ButtonStyle where Self == SolidButton {
    static var primary: SolidButton { .init() }
    static func cloth(_ c: Cloth, height: CGFloat = 60) -> SolidButton { .init(cloth: c, height: height) }
}
extension ButtonStyle where Self == QuietButton { static var quiet: QuietButton { .init() } }
extension ButtonStyle where Self == AdmitButton { static var admit: AdmitButton { .init() } }

struct SectionTitle: View {
    let title: String
    var detail: String?
    init(_ title: String, detail: String? = nil) { self.title = title; self.detail = detail }
    var body: some View {
        // Side by side while there's room, else one above the other.
        if type.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.hair) { name; more }.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .firstTextBaseline) { name; Spacer(); more }
        }
    }
    @Environment(\.dynamicTypeSize) private var type
    private var name: some View { Text(title).display(22).accessibilityAddTraits(.isHeader) }
    @ViewBuilder private var more: some View { if let detail { Text(detail.tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft) } }
}

/// A name on a cloth or in a row. A letter at its end stays with the word before it: "Full body A". VoiceOver and the tests get it as it was written.
struct Name: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Text(name.paired).accessibilityLabel(name) }
}

/// On and off, told apart by more than the side the knob is on: on is the color of the text, with a knob the color of the page.
struct InkSwitch: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        HStack(spacing: Space.m) {
            configuration.label.frame(maxWidth: .infinity, alignment: .leading)
            Capsule().fill(on ? Color.ink : .switchOff).frame(width: 52, height: 32)
                .overlay(alignment: on ? .trailing : .leading) { Circle().fill(on ? Color.canvas : .white).padding(3) }
        }
        .opacity(enabled ? 1 : 0.4).contentShape(.rect)
        .onTapGesture { if enabled { Haptics.tick(); withAnimation(.quick) { configuration.isOn.toggle() } } }
        // One switch, as big as its row. iOS reads "1" out as on.
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isToggle).accessibilityValue(on ? "1" : "0")
        .accessibilityAction { if enabled { configuration.isOn.toggle() } }
    }
}

/// A screen's name, big and to the left, with room for something on the right.
struct ScreenTitle<Trailing: View>: View {
    let title: String
    /// For a short name with only an icon on the right: they fit next to each other at any size.
    var beside = false
    @ViewBuilder var trailing: Trailing
    var body: some View {
        // Next to each other they'd leave no room for the name at the largest sizes.
        let stacked = type.isAccessibilitySize && !beside
        let layout = stacked && Trailing.self != EmptyView.self ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.m))
        layout {
            Text(title).display(36).lineLimit(1).minimumScaleFactor(0.45).accessibilityAddTraits(.isHeader)
            if !stacked { Spacer(minLength: 0) }
            trailing
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
    }
    @Environment(\.dynamicTypeSize) private var type
}
extension ScreenTitle where Trailing == EmptyView { init(_ title: String) { self.init(title: title) { EmptyView() } } }

/// What a row says and what goes with it: at either end, or one above the other once the words are too big to share a line.
struct Ends<First: View, Last: View>: View {
    @ViewBuilder var first: First
    @ViewBuilder var last: Last
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        if type.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.xs) { first; last }.padding(.vertical, Space.s).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack { first; Spacer(); last }
        }
    }
}

/// A patch of cloth beside the words it goes with, or above them once they're large enough to need the whole width.
/// `end` is a chevron or the like: last in the row, or level with the patch.
struct Patched<Patch: View, Words: View, End: View>: View {
    var spacing: CGFloat = Space.m
    @ViewBuilder var patch: Patch
    @ViewBuilder var words: Words
    @ViewBuilder var end: End
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        if type.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.m) { patch; Spacer(minLength: 0); end }
                words.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            HStack(spacing: spacing) { patch; words.multilineTextAlignment(.leading); Spacer(minLength: 0); end }
        }
    }
}
extension Patched where End == EmptyView {
    init(spacing: CGFloat = Space.m, @ViewBuilder patch: () -> Patch, @ViewBuilder words: () -> Words) { self.init(spacing: spacing, patch: patch, words: words) { EmptyView() } }
}

/// Two buttons next to each other, or one above the other once the words are too big for half a row.
struct Pair<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Space.s)) : AnyLayout(HStackLayout(spacing: Space.s))
        layout { content }
    }
}

/// The same plain controls at the top of every page: ink, no bubble, on the page's own margin.
struct PageButton: View {
    let name: String, icon: String
    var edge = Alignment.trailing
    let run: () -> Void
    init(_ name: String, _ icon: String, edge: Alignment = .trailing, run: @escaping () -> Void) { self.name = name; self.icon = icon; self.edge = edge; self.run = run }
    var body: some View {
        Button(action: run) { Image(systemName: icon).font(.icon(19, .bold)).frame(width: 44, height: 44, alignment: edge).contentShape(.rect) }
            .buttonStyle(.plain).foregroundStyle(.ink).accessibilityLabel(name)
    }
}

/// Top left of a page that was opened from another one.
struct BackButton: View {
    var run: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    var body: some View { PageButton("Back", "chevron.left", edge: .leading) { if let run { run() } else { dismiss() } }.background { SwipeBack().accessibilityHidden(true) } }
}

/// iOS drops the swipe back from the left edge on a page that hides its bar, as every page with its own chevron does. This keeps it.
private struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Finder { Finder() }
    func updateUIViewController(_ c: Finder, context: Context) {}

    final class Finder: UIViewController {
        private static let edge = Edge()
        override func viewDidLoad() { super.viewDidLoad(); view.isUserInteractionEnabled = false }
        override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); navigationController?.interactivePopGestureRecognizer?.delegate = Self.edge }
    }

    final class Edge: NSObject, UIGestureRecognizerDelegate {
        // On the first page there's nothing to go back to, and trying locks the stack up. The same goes for one that's still moving.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let nav = g.view?.next as? UINavigationController else { return false }
            return nav.viewControllers.count > 1 && nav.transitionCoordinator == nil
        }
        // A list or a button under the finger waits for it.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }
    }
}

/// Top right of anything that's laid over the app.
struct CloseButton: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { PageButton("Close", "xmark") { dismiss() } }
}

/// A reliability percentage with its leading nines cut from cloth.
struct NinesText: View {
    let rate: Double
    var size: CGFloat = 78

    private var digits: [Character] { Array(Fmt.precise(rate).dropLast()) }
    /// Only leading nines count: 94.9 has one, 99.4 has two. A perfect run is cloth all through.
    private var sewn: Int { rate >= 1 ? digits.count : digits.filter { $0 != "." }.prefix { $0 == "9" }.count }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            var n = -1
            let numbered = digits.map { c -> (Character, Int) in if c != "." { n += 1 }; return (c, n) }
            // A digit that changes is a new view. Reusing one that had been cloth sometimes left a gap: 88.3 read "8.3".
            ForEach(Array(numbered.enumerated()), id: \.offset) { i, d in
                Text(String(d.0)).display(size, .black).foregroundStyle(d.0 != "." && d.1 < sewn ? AnyShapeStyle(Self.bands(d.1)) : AnyShapeStyle(Color.ink))
                    .id("\(i)\(d.0)\(d.1 < sewn)")
            }
            Text("%").display(size * 0.5, .heavy).foregroundStyle(.ink)
        }
        .lineLimit(1).fixedSize()
        .accessibilityElement(children: .ignore).accessibilityLabel("\(String(digits)) percent")
    }

    /// Three hard-edged strips of cloth, at a slightly different slant each time.
    private static func bands(_ n: Int) -> LinearGradient {
        let c: [Cloth] = n % 2 == 0 ? [.teal, .crimson, .mustard] : [.navy, .sky, .pink]
        let a = (n % 2 == 0 ? 100.0 : 74.0) * .pi / 180, dx = sin(a) / 2, dy = -cos(a) / 2
        let cuts = [0.0, 0.36, 0.68, 1.0]
        return LinearGradient(stops: c.enumerated().flatMap { i, c in [Gradient.Stop(color: c.digit, location: cuts[i]), .init(color: c.digit, location: cuts[i + 1])] },
                              startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy), endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
    }
}

/// A small, slightly crooked swatch in whatever state the piece is in.
struct Swatch: View {
    let cloth: Cloth
    var sewn = Sewn.kept
    var size: CGFloat = 26

    var body: some View {
        Canvas { g, s in
            let corners = PieceOutline(points: [CGPoint(x: 0.02, y: 0), CGPoint(x: 1, y: 0.05), CGPoint(x: 0.96, y: 1), CGPoint(x: 0, y: 0.95)]).scaled(to: s)
            g.sew(corners, cloth, sewn, seam: 0)
            // On a plain page, silence and a miss need an edge to be seen at all.
            if sewn == .missed || sewn == .blank { g.stroke(corners.inset(0.75).path, with: .color(sewn == .missed ? .missStitch : .inkFaint), style: .init(lineWidth: 1.5, dash: sewn == .missed ? [4, 3] : [1, 3])) }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

extension Sewn {
    init(_ o: Occurrence.Outcome) {
        self = switch o {
        case .kept(let f): f >= 1 ? .kept : .partly
        case .honestMiss: .missed
        case .unlogged: .blank
        case .excused: .excused
        case .pending: .open
        }
    }
    init(_ s: WorkSet.Status) { self = switch s { case .done: .kept; case .missed: .missed; default: .blank } }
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
            .font(.ui(.footnote, .medium)).foregroundStyle(.inkSoft).dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}
