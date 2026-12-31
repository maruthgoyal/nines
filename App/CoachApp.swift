import Combine
import SwiftUI

@main
struct CoachApp: App {
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var delegate
    @State private var app: AppModel
    @Environment(\.scenePhase) private var phase

    init() {
        #if DEBUG
        DebugLaunch.prepare()
        #endif
        _app = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView().environment(app).font(.ui(.body)).tint(.ink)
                .task { CrashReports.shared.start(); app.shop.listen { app.resumeCoach() } }
                #if DEBUG
                .transaction { if DebugLaunch.motionless { $0.animation = nil; $0.disablesAnimations = true } }
                .task { await DebugLaunch.run(app); await DebugPort.run(app) }
                #endif
        }
        .onChange(of: phase) { _, p in
            app.awayChanged(p == .background)
            if p == .active { Pictures.setUpEarly(); Task { await app.wake() }; app.drills.resume(); app.handsFree.warmUp() }
            if p == .background { AppModel.scheduleBackgroundWake(); app.putAway() }
        }
        .backgroundTask(.appRefresh(AppModel.backgroundTask)) {
            await AppModel.scheduleBackgroundWake()
            await app.wake(background: true)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ZStack {
            if app.mode == nil { WelcomeView().transition(.opacity) }
            else if !app.store.profile.onboarded { InterviewView().transition(.opacity) }
            else if app.store.isRevealing { PlanReveal().transition(.opacity) }
            // In place of the app rather than over it: hiding the app from VoiceOver as both appeared crashed it.
            else if let day = app.tour { PracticeRun(day: day, pieces: app.store.pieces(on: day)).transition(.opacity) }
            else { MainView().transition(.opacity) }
        }
        // On every screen, setup too.
        .safeAreaInset(edge: .top, spacing: 0) {
            if let p = app.store.readProblem {
                HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                    Text(p).font(.ui(.footnote)).frame(maxWidth: .infinity, alignment: .leading)
                    Button("OK") { app.store.dismissReadProblem() }.buttonStyle(.plain).font(.ui(.footnote, .semibold)).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                }
                .padding(.horizontal, Space.page).padding(.top, Space.xs).padding(.bottom, Space.m).background(Color.raised).accessibilityIdentifier("read-problem")
            }
        }
        .movingIn()
        .animation(.reveal, value: app.mode)
        .animation(.reveal, value: app.store.profile.onboarded)
        .animation(.reveal, value: app.store.isRevealing)
        .alert("Storage problem", isPresented: .constant(app.storageProblem != nil && app.mode != nil)) { } message: { Text(app.storageProblem ?? "") }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var app
    @State private var typing = false
    @State private var visited: Set<Screen> = []
    @State private var bar: CGFloat = 0
    private var showsBar: Bool { !typing && !(app.onRecipe && app.tab == .plan) }
    private let clock = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        @Bindable var app = app
        // A plain stack instead of TabView: hiding the system bar still flashes it on the way in.
        // Places stay alive once visited, so they keep their scroll position.
        ZStack {
            ForEach([Screen.today, .progress, .plan, .coach], id: \.self) { t in
                if visited.contains(t) || app.tab == t {
                    place(t).opacity(app.tab == t ? 1 : 0).allowsHitTesting(app.tab == t).accessibilityHidden(app.tab != t)
                }
            }
        }
        .environment(\.barHeight, showsBar ? bar : 0)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showsBar {
                VStack(spacing: Space.s) {
                    SessionBar()
                    TabBar(tab: $app.tab)
                }
                .padding(.top, Space.xs)
                .onGeometryChange(for: CGFloat.self) { $0.size.height + $0.safeAreaInsets.bottom } action: { bar = $0 }
                // Content fades out under the bar instead of showing cut in half around it.
                // Not on Coach: the message box sits there, and brings its own.
                .background(alignment: .top) {
                    if app.tab != .coach {
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.canvas.opacity(0), .canvas], startPoint: .top, endPoint: .bottom).frame(height: 16)
                            Color.canvas
                        }
                        .padding(.top, Space.xs - 16).ignoresSafeArea(edges: .bottom).allowsHitTesting(false)
                    }
                }
            }
        }
        .onChange(of: app.tab, initial: true) { old, t in
            visited.insert(t)
            if old == .coach, t != .coach { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in withAnimation(.quick) { typing = true } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in withAnimation(.quick) { typing = false } }
        .fullScreenCover(isPresented: $app.showSession) { SessionScreen() }
        .sheet(item: Binding(get: { app.showSession ? nil : app.sheet }, set: { app.sheet = $0 })) { SheetContent(sheet: $0) }
        .background { Color.clear.fullScreenCover(item: $app.openPrep.identified) { PrepScreen(prepID: $0.id) } }
        .background { Color.clear.fullScreenCover(item: Binding(get: { app.showSession || app.sheet != nil || app.openPrep != nil ? nil : app.milestone }, set: { if $0 == nil, !app.showSession, app.sheet == nil, app.openPrep == nil { app.endMilestone() } })) { MilestoneScreen(milestone: $0) } }
        .onReceive(clock) { _ in app.tick() }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let e = app.store.saveError { Text(e).font(.ui(.footnote)).padding(Space.s).frame(maxWidth: .infinity).background(Color.raised) }
        }
    }
}

private extension MainView {
    @ViewBuilder func place(_ t: Screen) -> some View {
        switch t {
        case .progress: ProgressScreen()
        case .plan: PlanView()
        case .coach: CoachScreen()
        default: TodayView()
        }
    }
}

struct SheetContent: View {
    @Environment(AppModel.self) private var app
    let sheet: AppModel.Sheet
    var body: some View {
        switch sheet {
        case .settings: SettingsView()
        case .food: FoodSheet().onDisappear { app.replacing = nil }
        case .formCheck(let e): FormCheckView(exercise: e)
        case .movement(let k): ExerciseScreen(which: k)
        case .sessionChat: SessionChat()
        case .meals(let id): MealsSheet(id: id)
        case .plans: PlansView()
        case .signIn: SignInAgain()
        case .backupKey: BackupKey()
        }
    }
}

/// While a workout runs, a small bar above the tabs takes you back to it.
private struct SessionBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        // Side by side, large text would cut the name short.
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.hair)) : AnyLayout(HStackLayout(spacing: Space.m))
        if let s = app.store.activeSession {
            Button { app.showSession = true } label: {
                HStack(spacing: Space.m) {
                    SmallCabin(cabin: s.cabin).frame(width: 34, height: 34)
                    layout {
                      Text(s.current?.exercise.name ?? "All sets done").display(17, .bold).lineLimit(1).minimumScaleFactor(type.isAccessibilitySize ? 0.6 : 1).frame(maxWidth: .infinity, alignment: .leading)
                      if let t = s.timer, t.kind == .count {
                        Group { if let so = t.pausedElapsed { Text(Fmt.clock(Int(so))) } else { Text(timerInterval: t.startedAt...Date.distantFuture, countsDown: false) } }.multilineTextAlignment(type.isAccessibilitySize ? .leading : .trailing).frame(width: type.isAccessibilitySize ? nil : 72, alignment: .trailing)
                      } else if let t = s.timer, t.pausedRemaining == nil, t.endsAt > .now {
                        // It can run out between the check and here, and a range that ends before it starts is a crash.
                        Text(timerInterval: min(.now, t.endsAt)...t.endsAt, countsDown: true).multilineTextAlignment(type.isAccessibilitySize ? .leading : .trailing).frame(width: type.isAccessibilitySize ? nil : 64, alignment: .trailing)
                      } else {
                        Text("\(s.doneCount) of \(s.totalCount)").foregroundStyle(.inkSoft).lineLimit(1)
                      }
                    }
                }
                .font(.ui(.subheadline, .semibold)).monospacedDigit().foregroundStyle(.ink)
                .padding(.leading, Space.s).padding(.trailing, Space.l).frame(minHeight: 50).background(Color.surface, in: .corner(.card)).shadow(color: .black.opacity(0.1), radius: 8, y: 3)
                .contentShape(.rect)
            }
            .buttonStyle(.plain).padding(.horizontal, Space.page).accessibilityLabel("Back to workout")
        }
    }
}
