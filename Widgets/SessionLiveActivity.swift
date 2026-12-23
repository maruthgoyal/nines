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
            Card(state: c.state.after(c.isStale), isStale: c.isStale && !c.state.isTiming).padding(Space.l)
                .activityBackgroundTint(.live).activitySystemActionForegroundColor(.white).environment(\.colorScheme, .dark)
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { SmallCabin(cabin: c.state.cabin).frame(width: 46, height: 46).padding(.leading, Space.xs) }
                DynamicIslandExpandedRegion(.center) { Names(state: c.state.after(c.isStale), isStale: c.isStale && !c.state.isTiming).frame(maxWidth: .infinity, alignment: .leading) }
                DynamicIslandExpandedRegion(.trailing) { Clock(state: c.state.after(c.isStale), size: 28).padding(.trailing, Space.xs) }
                DynamicIslandExpandedRegion(.bottom) { Controls(state: c.state.after(c.isStale)).padding(.top, Space.xs) }
            } compactLeading: {
                SmallCabin(cabin: c.state.cabin, seam: 1).frame(width: 22, height: 22)
            } compactTrailing: {
                Clock(state: c.state.after(c.isStale), size: 14, counts: true).frame(maxWidth: 48)
            } minimal: {
                SmallCabin(cabin: c.state.cabin, seam: 1).frame(width: 22, height: 22)
            }
        }
    }
}

private struct Card: View {
    let state: SessionActivityAttributes.ContentState, isStale: Bool

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                SmallCabin(cabin: state.cabin).frame(width: 54, height: 54)
                Names(state: state, isStale: isStale)
                Spacer(minLength: 0)
                Clock(state: state, size: 36)
            }
            Controls(state: state)
        }
        .foregroundStyle(.white)
    }
}

private struct Names: View {
    let state: SessionActivityAttributes.ContentState, isStale: Bool

    private var detail: String {
        if isStale { return "Open the app to carry on" }
        return switch state.mode {
        case .rest: "Next: \(state.upNext)"
        case .hold: "\(state.position), hold"
        case .paused: "\(state.position), paused"
        case .set: "\(state.position), \(state.target)"
        case .finished: "Open the app to finish"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(state.mode == .rest ? "Rest" : state.exercise).display(20, .bold)
            Text(detail).font(.ui(.subheadline)).foregroundStyle(.white.opacity(0.7))
        }
        .lineLimit(1).minimumScaleFactor(0.75)
    }
}

/// A live countdown while one runs.
private struct Clock: View {
    let state: SessionActivityAttributes.ContentState, size: CGFloat
    /// Sets done when there's no timer to show.
    var counts = false

    private var color: Color { state.mode == .hold ? state.cloth.digit : .white }
    var body: some View {
        Group {
            if state.mode == .paused, let p = state.pausedText { Text(p).opacity(0.7) }
            else if state.isTiming, let a = state.timerStart, let b = state.timerEnd, b > a { Text(timerInterval: a...b, countsDown: true) }
            else if counts { Text("\(state.done)/\(state.total)") }
        }
        .display(size, .black).foregroundStyle(color).monospacedDigit().multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.6)
        .frame(maxWidth: size * 2.7, alignment: .trailing)
    }
}

private struct Controls: View {
    let state: SessionActivityAttributes.ContentState

    var body: some View {
        switch state.mode {
        case .set:
            HStack(spacing: Space.s) {
                missed
                if state.isTimed { solid("Start timer", "play.fill", StartHoldIntent(setID: state.setID)) }
                else { solid("Done", "checkmark", MarkSetIntent(setID: state.setID, done: true)) }
            }
        case .hold:
            VStack(spacing: Space.m) {
                if let a = state.timerStart, let b = state.timerEnd, b > a { Thread(from: a, to: b, color: state.cloth.digit) }
                HStack(spacing: Space.s) { missed; solid("Done", "checkmark", MarkSetIntent(setID: state.setID, done: true)) }
            }
        case .paused:
            HStack(spacing: Space.s) { missed; solid("Done", "checkmark", MarkSetIntent(setID: state.setID, done: true)) }
        case .rest:
            Button(intent: SkipRestIntent()) { label("Skip rest", "forward.fill").background(.white.opacity(0.12), in: .corner(.button)) }.buttonStyle(.plain)
        case .finished: EmptyView()
        }
    }

    private var missed: some View {
        Button(intent: MarkSetIntent(setID: state.setID, done: false)) {
            label("Missed", nil).overlay { RoundedRectangle(cornerRadius: Corner.button.rawValue).inset(by: 1).stroke(.white.opacity(0.8), style: Stroke.admit) }.contentShape(.rect)
        }
        .buttonStyle(.plain).frame(maxWidth: 112)
    }
    private func solid(_ title: String, _ symbol: String, _ intent: some LiveActivityIntent) -> some View {
        Button(intent: intent) { label(title, symbol).background(Cloth.teal.color, in: .corner(.button)) }.buttonStyle(.plain)
    }
    private func label(_ title: String, _ symbol: String?) -> some View {
        HStack(spacing: Space.xs) { if let symbol { Image(systemName: symbol).font(.ui(.subheadline, .bold)) }; Text(title).display(17, .bold) }
            .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 44)
    }
}

/// A row of stitches that comes undone as the hold runs down.
private struct Thread: View {
    let from: Date, to: Date, color: Color
    var body: some View {
        ProgressView(timerInterval: from...to, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
            .progressViewStyle(.linear).tint(color).scaleEffect(y: 3)
            .mask { Line().stroke(style: .init(lineWidth: 4, lineCap: .round, dash: [7, 7])).padding(.horizontal, 2) }
            .frame(height: 4).accessibilityHidden(true)
    }
    private struct Line: Shape { func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) } } }
}
