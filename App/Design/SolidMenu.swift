import SwiftUI

/// A small menu of our own. The system's is glass, and over cloth nobody can read it.
/// It opens beside what was touched, which stays where it is, and closes on a tap anywhere else.
struct SolidMenu<Rows: View, Face: View>: View {
    @ViewBuilder var rows: Rows
    @ViewBuilder var label: Face
    @Environment(AppModel.self) private var app
    @State private var spot = MenuSpot()

    var body: some View {
        Button { MenuWindow.open(at: spot.frame, app: app) { rows } } label: { label.contentShape(.rect) }
            .buttonStyle(.plain).background { MenuSpotView(spot: spot) }.accessibilityHint("Opens a menu")
    }
}

extension View {
    /// The same menu, for holding something down. With a shape, everything around it dims.
    func holdMenu<Rows: View>(_ shape: Path? = nil, when: Bool = true, @ViewBuilder rows: @escaping () -> Rows) -> some View { modifier(HoldMenu(shape: shape, on: when, rows: rows)) }
}

private struct HoldMenu<Rows: View>: ViewModifier {
    let shape: Path?, on: Bool
    @ViewBuilder let rows: () -> Rows
    @Environment(AppModel.self) private var app
    @State private var spot = MenuSpot()

    func body(content: Content) -> some View {
        content.background { MenuSpotView(spot: spot) }.gesture(Hold { guard on else { return }; Haptics.tap(); MenuWindow.open(at: spot.frame, around: shape, app: app, rows: rows) })
    }
}

private struct Hold: UIGestureRecognizerRepresentable {
    let action: () -> Void
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer { UILongPressGestureRecognizer() }
    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) { if recognizer.state == .began { action() } }
}

/// Where something is on the screen, asked for only when it's touched.
@MainActor private final class MenuSpot {
    weak var view: UIView?
    var frame: CGRect { view.map { $0.convert($0.bounds, to: nil) } ?? .zero }
}

private struct MenuSpotView: UIViewRepresentable {
    let spot: MenuSpot
    func makeUIView(context: Context) -> UIView { let v = UIView(); v.isUserInteractionEnabled = false; v.isAccessibilityElement = false; return v }
    func updateUIView(_ v: UIView, context: Context) { spot.view = v }
}

/// A window of its own, so an open menu never gets in the way of a sheet, and a screen that's drawn again leaves it be.
@MainActor enum MenuWindow {
    private static var window: UIWindow?
    static var isOpen: Bool { window != nil }

    static func open<Rows: View>(at anchor: CGRect, around shape: Path? = nil, app: AppModel, @ViewBuilder rows: () -> Rows) {
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let w = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: OpenMenu(anchor: anchor, shape: shape?.offsetBy(dx: anchor.minX, dy: anchor.minY), rows: rows(), close: close).environment(app).font(.ui(.body)).tint(.ink))
        host.view.backgroundColor = .clear
        host.view.accessibilityViewIsModal = true
        w.rootViewController = host
        w.windowLevel = .normal + 1
        w.backgroundColor = .clear
        w.isHidden = false
        window = w
        UIAccessibility.post(notification: .screenChanged, argument: host.view)
    }

    static func close() {
        guard let w = window else { return }
        window = nil
        w.isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.12) { w.alpha = 0 } completion: { _ in w.isHidden = true; w.rootViewController = nil }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }
}

private struct OpenMenu<Rows: View>: View {
    let anchor: CGRect, shape: Path?, rows: Rows, close: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var shown = false

    var body: some View {
        ZStack {
            GeometryReader { g in
                Path { p in p.addRect(CGRect(origin: .zero, size: g.size)); if let shape { p.addPath(shape) } }
                    .fill(shape == nil ? Color.black.opacity(0.001) : .canvas.opacity(0.62), style: FillStyle(eoFill: true))
            }
            .ignoresSafeArea().contentShape(.rect).onTapGesture(perform: close).simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in close() })
            .accessibilityElement().accessibilityLabel("Close the menu").accessibilityAddTraits(.isButton).accessibilitySortPriority(-1).accessibilityIdentifier("close-menu")
            GeometryReader { g in
                let safe = CGRect(origin: CGPoint(x: 0, y: g.safeAreaInsets.top), size: g.size)
                MenuPlace(anchor: anchor.offsetBy(dx: 0, dy: -safe.minY), beside: shape != nil, width: type.isAccessibilitySize ? .infinity : 272) {
                    ViewThatFits(in: .vertical) { list; ScrollView { list } }
                        .background(Color.surface, in: .rect(cornerRadius: 16, style: .continuous))
                        .clipShape(.rect(cornerRadius: 16, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.hairline, lineWidth: 1) }
                        .shadow(color: .black.opacity(0.18), radius: 12, y: 8)
                }
            }
        }
        .foregroundStyle(.ink).opacity(shown ? 1 : 0)
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) { shown = true } }
        .onChange(of: phase) { _, p in if p == .background { close() } }
        .accessibilityAction(.escape, close)
    }

    private var list: some View { VStack(alignment: .leading, spacing: 0) { rows }.buttonStyle(MenuRowStyle(close: close)).padding(.vertical, Space.xs) }
}

/// Closes the menu, then does what the row says.
private struct MenuRowStyle: PrimitiveButtonStyle {
    let close: () -> Void
    func makeBody(configuration: Configuration) -> some View {
        Button { close(); configuration.trigger() } label: { configuration.label }.buttonStyle(Look(erases: configuration.role == .destructive))
    }

    private struct Look: ButtonStyle {
        let erases: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.labelStyle(Words()).font(.ui(.body)).foregroundStyle(erases ? Cloth.crimson.digit : .ink).multilineTextAlignment(.leading)
                .padding(.horizontal, Space.l).padding(.vertical, Space.s).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .background(configuration.isPressed ? Color.raised : .clear).contentShape(.rect)
        }
    }
    private struct Words: LabelStyle {
        @ScaledMetric private var wide: CGFloat = 24
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: Space.m) { configuration.icon.frame(width: wide); configuration.title.fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// Next to what was touched, wholly on the screen.
struct MenuPlace: Layout {
    let anchor: CGRect
    /// For something that was held: above it or beside it, so it stays in sight.
    var beside = false
    var width: CGFloat
    static let gap: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let menu = subviews.first else { return }
        let most = ProposedViewSize(width: min(width, bounds.width - 2 * Space.page), height: bounds.height - 2 * Self.gap)
        let size = menu.sizeThatFits(most), room = CGRect(origin: .zero, size: bounds.size).insetBy(dx: Space.page, dy: Self.gap)
        let at = Self.place(size, by: anchor, in: room, beside: beside)
        menu.place(at: CGPoint(x: bounds.minX + at.x, y: bounds.minY + at.y), proposal: ProposedViewSize(size))
    }

    static func place(_ size: CGSize, by a: CGRect, in room: CGRect, beside: Bool) -> CGPoint {
        let x = min(max(a.midX > room.midX ? a.maxX - size.width : a.minX, room.minX), room.maxX - size.width)
        let above = CGPoint(x: x, y: a.minY - gap - size.height), below = CGPoint(x: x, y: a.maxY + gap)
        let level = min(max(a.midY - size.height / 2, room.minY), room.maxY - size.height)
        let right = CGPoint(x: a.maxX + gap, y: level), left = CGPoint(x: a.minX - gap - size.width, y: level)
        let all = beside ? [above, right, left, below] : [below, above]
        if let fits = all.first(where: { room.insetBy(dx: -0.5, dy: -0.5).contains(CGRect(origin: $0, size: size)) }) { return fits }
        // No side has room for all of it. It covers as little as it can.
        return CGPoint(x: x, y: a.minY - room.minY > room.maxY - a.maxY ? room.minY : max(room.minY, room.maxY - size.height))
    }
}
