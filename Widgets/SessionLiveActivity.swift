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
            LockScreen(state: c.state, isStale: c.isStale).padding(Space.l).activityBackgroundTint(Color.live).activitySystemActionForegroundColor(.liveInk).environment(\.colorScheme, .dark)
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text(c.state.exercise).font(.ui(.headline)).lineLimit(1)
                        Text(c.state.subtitle).font(.ui(.subheadline)).foregroundStyle(.liveInkSoft).lineLimit(1)
                    }
                    .padding(.leading, Space.xs)
                }
                DynamicIslandExpandedRegion(.trailing) { Clock(state: c.state, size: 28).padding(.trailing, Space.xs) }
                DynamicIslandExpandedRegion(.bottom) { Controls(state: c.state).padding(.top, Space.xs) }
            } compactLeading: {
                Ring(state: c.state).frame(width: 20, height: 20)
            } compactTrailing: {
                Clock(state: c.state, size: 14).frame(maxWidth: 48)
            } minimal: {
                Ring(state: c.state).frame(width: 20, height: 20)
            }
            .keylineTint(.accent)
        }
    }
}

private extension SessionActivityAttributes.ContentState {
    var subtitle: String { mode == .finished ? position : mode == .rest ? "Up next: \(target)" : "\(position), \(target)" }
}

private struct LockScreen: View {
    let state: SessionActivityAttributes.ContentState, isStale: Bool

    var body: some View {
        VStack(spacing: Space.m) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(state.exercise).font(.ui(.title3, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(isStale ? "Open the app to carry on" : state.subtitle).font(.ui(.subheadline)).foregroundStyle(.liveInkSoft).lineLimit(1)
                }
                Spacer(minLength: 12)
                Clock(state: state, size: 32)
            }
            GeometryReader { g in
                Capsule().fill(Color.liveRaised)
                Capsule().fill(Color.accent).frame(width: max(5, g.size.width * CGFloat(state.done + state.missed) / CGFloat(max(state.total, 1))))
            }
            .frame(height: 4).accessibilityHidden(true)
            Controls(state: state)
        }
        .foregroundStyle(.liveInk)
    }
}

/// A live timer while one runs, otherwise how far along you are.
private struct Clock: View {
    let state: SessionActivityAttributes.ContentState, size: CGFloat

    var body: some View {
        Group {
            if state.mode == .paused, let p = state.pausedText { Text(p).foregroundStyle(.liveInkSoft) }
            else if state.mode == .rest || state.mode == .hold, let a = state.timerStart, let b = state.timerEnd, b > a {
                Text(timerInterval: a...b, countsDown: true).foregroundStyle(state.mode == .hold ? Color.accent : Color.liveInk)
            } else { Text("\(state.done)/\(state.total)") }
        }
        .font(.display(size: size, .bold)).monospacedDigit().multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.6)
        .frame(maxWidth: size * 3.6, alignment: .trailing)
    }
}

private struct Ring: View {
    let state: SessionActivityAttributes.ContentState
    var body: some View {
        if state.mode == .rest || state.mode == .hold, let a = state.timerStart, let b = state.timerEnd, b > a {
            ProgressView(timerInterval: a...b, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }.progressViewStyle(.circular).tint(.accent)
        } else {
            ZStack {
                Circle().stroke(Color.liveRaised, lineWidth: Stroke.line)
                Circle().trim(from: 0, to: CGFloat(state.done + state.missed) / CGFloat(max(state.total, 1))).stroke(Color.accent, style: .init(lineWidth: Stroke.line, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            .padding(Space.hair)
        }
    }
}

private struct Controls: View {
    let state: SessionActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: Space.s) {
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
            HStack(spacing: Space.xs) { if let symbol { Image(systemName: symbol) }; Text(title) }.font(.ui(.headline)).foregroundStyle(.liveInk).frame(maxWidth: .infinity, minHeight: 44)
                .background(primary ? Color.accent : Color.liveRaised, in: .capsule)
        }
        .buttonStyle(.plain)
    }
}
