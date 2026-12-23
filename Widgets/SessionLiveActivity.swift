import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct CoachWidgets: WidgetBundle {
    var body: some Widget { SessionLiveActivity() }
}

struct SessionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SessionActivityAttributes.self) { c in
            LockScreen(state: c.state, isStale: c.isStale).padding(16).activityBackgroundTint(Color.black.opacity(0.85)).activitySystemActionForegroundColor(.white).environment(\.colorScheme, .dark)
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.state.exercise).font(.headline).lineLimit(1)
                        Text(c.state.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) { Clock(state: c.state, size: 28).padding(.trailing, 4) }
                DynamicIslandExpandedRegion(.bottom) { Controls(state: c.state).padding(.top, 6) }
            } compactLeading: {
                Ring(state: c.state).frame(width: 20, height: 20)
            } compactTrailing: {
                Clock(state: c.state, size: 14).frame(maxWidth: 48)
            } minimal: {
                Ring(state: c.state).frame(width: 20, height: 20)
            }
            .keylineTint(.ember)
        }
    }
}

private extension SessionActivityAttributes.ContentState {
    var subtitle: String { mode == .finished ? position : mode == .rest ? "Up next: \(target)" : "\(position), \(target)" }
}

private struct LockScreen: View {
    let state: SessionActivityAttributes.ContentState, isStale: Bool

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.exercise).font(.title3.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(isStale ? "Open the app to carry on" : state.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 12)
                Clock(state: state, size: 32)
            }
            GeometryReader { g in
                Capsule().fill(.white.opacity(0.18))
                Capsule().fill(Color.ember).frame(width: max(5, g.size.width * CGFloat(state.done + state.missed) / CGFloat(max(state.total, 1))))
            }
            .frame(height: 4).accessibilityHidden(true)
            Controls(state: state)
        }
        .foregroundStyle(.white)
    }
}

/// A live timer while one runs, otherwise how far along you are.
private struct Clock: View {
    let state: SessionActivityAttributes.ContentState, size: CGFloat

    var body: some View {
        Group {
            if state.mode == .paused, let p = state.pausedText { Text(p).foregroundStyle(.secondary) }
            else if state.mode == .rest || state.mode == .hold, let a = state.timerStart, let b = state.timerEnd, b > a {
                Text(timerInterval: a...b, countsDown: true).foregroundStyle(state.mode == .hold ? Color.ember : .white)
            } else { Text("\(state.done)/\(state.total)") }
        }
        .font(.system(size: size, weight: .bold).width(.expanded)).monospacedDigit().multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.6)
        .frame(maxWidth: size * 3.6, alignment: .trailing)
    }
}

private struct Ring: View {
    let state: SessionActivityAttributes.ContentState
    var body: some View {
        if state.mode == .rest || state.mode == .hold, let a = state.timerStart, let b = state.timerEnd, b > a {
            ProgressView(timerInterval: a...b, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }.progressViewStyle(.circular).tint(.ember)
        } else {
            ZStack {
                Circle().stroke(.white.opacity(0.25), lineWidth: 3)
                Circle().trim(from: 0, to: CGFloat(state.done + state.missed) / CGFloat(max(state.total, 1))).stroke(Color.ember, style: .init(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            .padding(1.5)
        }
    }
}

private struct Controls: View {
    let state: SessionActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 10) {
            switch state.mode {
            case .set:
                button("Missed", nil, primary: false, MarkSetIntent(setID: state.setID, done: false))
                if state.isTimed { button("Start timer", "play.fill", primary: true, StartHoldIntent(setID: state.setID)) }
                else { button("Done", "checkmark", primary: true, MarkSetIntent(setID: state.setID, done: true)) }
            case .hold, .paused:
                button("Missed", nil, primary: false, MarkSetIntent(setID: state.setID, done: false))
                button("Done", "checkmark", primary: true, MarkSetIntent(setID: state.setID, done: true))
            case .rest:
                button("Skip rest", "forward.fill", primary: false, SkipRestIntent())
            case .finished: EmptyView()
            }
        }
    }

    private func button(_ title: String, _ symbol: String?, primary: Bool, _ intent: some LiveActivityIntent) -> some View {
        Button(intent: intent) {
            HStack(spacing: 6) { if let symbol { Image(systemName: symbol) }; Text(title) }.font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 44)
                .background(primary ? Color.ember : .white.opacity(0.16), in: .capsule)
        }
        .buttonStyle(.plain)
    }
}
