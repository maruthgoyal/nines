import Combine
import SwiftUI

@main
struct CoachApp: App {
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
            RootView().environment(app).font(.ui(.body)).tint(.accent)
                #if DEBUG
                .task { await DebugLaunch.run(app); await DebugPort.run(app) }
                #endif
        }
        .onChange(of: phase) { _, p in
            if p == .active { Task { await app.wake() } }
            if p == .background { AppModel.scheduleBackgroundWake() }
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
            else { MainView().transition(.opacity) }
        }
        .animation(.reveal, value: app.mode)
        .animation(.reveal, value: app.store.profile.onboarded)
        .animation(.reveal, value: app.store.isRevealing)
        .alert("Storage problem", isPresented: .constant(app.storageProblem != nil && app.mode != nil)) { } message: { Text(app.storageProblem ?? "") }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var app
    private let clock = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.tab) {
            Tab("Today", systemImage: "checkmark.circle", value: Screen.today) { TodayView() }
            Tab("Plan", systemImage: "list.bullet.rectangle", value: Screen.plan) { PlanView() }
            Tab("Progress", systemImage: "chart.bar.xaxis", value: Screen.progress) { ProgressScreen() }
            Tab("Coach", systemImage: "bubble.left.fill", value: Screen.coach) { CoachScreen() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .modifier(SessionAccessory())
        .fullScreenCover(isPresented: $app.showSession) { SessionScreen() }
        .sheet(item: Binding(get: { app.showSession ? nil : app.sheet }, set: { app.sheet = $0 })) { SheetContent(sheet: $0) }
        .onReceive(clock) { _ in app.tick() }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let e = app.store.saveError { Text(e).font(.ui(.footnote)).padding(Space.s).frame(maxWidth: .infinity).background(Color.raised) }
        }
    }
}

struct SheetContent: View {
    let sheet: AppModel.Sheet
    var body: some View {
        switch sheet {
        case .settings: SettingsView()
        case .food: FoodSheet()
        case .formCheck(let e): FormCheckView(exercise: e)
        case .movement(let k): MovementView(movement: MovementLibrary.movement(k)!)
        case .sessionChat: SessionChat()
        }
    }
}

/// While a workout runs, a small bar above the tabs takes you back to it.
private struct SessionAccessory: ViewModifier {
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        if let s = app.store.activeSession {
            content.tabViewBottomAccessory {
                Button { app.showSession = true } label: {
                    HStack(spacing: Space.s) {
                        Image(systemName: "figure.strengthtraining.traditional").foregroundStyle(Color.accent)
                        Text(s.current?.exercise.name ?? "All sets done").fontWeight(.semibold).lineLimit(1)
                        Spacer()
                        if let t = s.timer, t.pausedRemaining == nil, t.endsAt > .now {
                            Text(timerInterval: Date.now...t.endsAt, countsDown: true).monospacedDigit().frame(width: 52, alignment: .trailing)
                        } else {
                            Text("\(s.doneCount)/\(s.totalCount)").monospacedDigit().foregroundStyle(.inkSoft)
                        }
                    }
                    .font(.ui(.subheadline)).padding(.horizontal, Space.l).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("Back to workout")
            }
        } else {
            content
        }
    }
}
