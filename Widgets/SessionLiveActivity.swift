import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct CoachWidgets: WidgetBundle {
    var body: some Widget { SessionLiveActivity(); PrepLiveActivity() }
}

struct SessionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SessionActivityAttributes.self) { c in
            Card(state: c.state.after(c.isStale), isStale: c.isStale && !c.state.isTiming).padding(Space.l)
                .activityBackgroundTint(.live).activitySystemActionForegroundColor(.white).environment(\.colorScheme, .dark)
        } dynamicIsland: { c in
            DynamicIsland {
                let state = c.state.after(c.isStale)
                DynamicIslandExpandedRegion(.leading) { Block(state: state, size: 38).padding(.leading, Space.s) }
                DynamicIslandExpandedRegion(.trailing) {
                    if state.showsAmount {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(state.target).display(28, .black)
                            Text(state.position).font(.ui(.subheadline)).foregroundStyle(.white.opacity(0.7))
                        }
                        .lineLimit(1).minimumScaleFactor(0.6).padding(.trailing, Space.s)
                    } else { Clock(state: state, size: 28).frame(height: 38).padding(.trailing, Space.s) }
                }
                // One line for the words: the island is never taller than 160 points, and cuts off what doesn't fit.
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: Space.s) {
                        Names(state: state, isStale: c.isStale && !c.state.isTiming, oneLine: true)
                        Controls(state: state, height: 38)
                    }
                    .padding(.horizontal, Space.s).padding(.bottom, Space.xs)
                }
            } compactLeading: {
                Block(state: c.state, size: 22)
            } compactTrailing: {
                Clock(state: c.state.after(c.isStale), size: 14, counts: true).frame(maxWidth: 48)
            } minimal: {
                Block(state: c.state, size: 22)
            }
        }
    }
}

private extension SessionActivityAttributes.ContentState {
    /// In the open island, a set's reps and weight stand where a timer would. Longer ones stay in the line below.
    var showsAmount: Bool { mode == .set && !target.isEmpty && target.count <= 14 }
}

/// The workout's block. One piece on its own says nothing, so whoever does the exercise stands on it.
private struct Block: View {
    let state: SessionActivityAttributes.ContentState, size: CGFloat
    var body: some View {
        SmallCabin(cabin: state.cabin, seam: size < 30 ? 1 : 1.4).frame(width: size, height: size).overlay {
            if let f = state.figure, let i = UIImage(named: "Figures/\(f)") {
                Image(uiImage: i).renderingMode(.template).resizable().scaledToFit().foregroundStyle(state.done > 0 ? state.cloth.ink.opacity(0.92) : .white.opacity(0.92)).frame(height: size * (size < 30 ? 0.7 : 0.55))
            }
        }
    }
}

private struct Card: View {
    let state: SessionActivityAttributes.ContentState, isStale: Bool

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                Block(state: state, size: 54)
                Names(state: state, isStale: isStale)
                Spacer(minLength: 0)
                Clock(state: state, size: 36)
                if state.micOn == true {
                    VStack(spacing: Space.xs) {
                        Image(systemName: "mic").font(.icon(17, .semibold)).foregroundStyle(Color.live).frame(width: 38, height: 38).background(.white, in: .circle)
                        Text("Mic on").font(.ui(.caption, .semibold)).lineLimit(1).fixedSize()
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel("Microphone on")
                }
            }
            Controls(state: state)
        }
        .foregroundStyle(.white)
    }
}

private struct Names: View {
    let state: SessionActivityAttributes.ContentState, isStale: Bool
    var oneLine = false

    private var detail: String {
        if isStale { return "Open the app to carry on" }
        return switch state.mode {
        case .rest: state.last.map { "Last one: \($0)" } ?? "Next: \(state.upNext)"
        case .hold: state.target.isEmpty ? state.position : [state.position, "hold"].filter { !$0.isEmpty }.joined(separator: ", ")
        case .paused: state.position.isEmpty ? "Paused" : "\(state.position), paused"
        case .set where oneLine && state.showsAmount: ""
        case .set, .count: [state.position, state.target].filter { !$0.isEmpty }.joined(separator: ", ")
        case .finished: "Open the app to finish"
        }
    }
    /// After a rest, a long name gives way and the load stays whole.
    @ViewBuilder private func next(_ lines: Int) -> some View {
        if !isStale, state.mode == .rest, state.last == nil, let n = state.nextParts {
            ViewThatFits(in: .horizontal) {
                Text("Next: \(n.name), \(n.amount)").lineLimit(1).fixedSize()
                if lines > 1 { VStack(alignment: .leading, spacing: 0) { Text("Next: \(n.name)").lineLimit(1).truncationMode(.tail).minimumScaleFactor(1); Text(n.amount).lineLimit(1).minimumScaleFactor(0.75) } }
                else { HStack(spacing: 0) { Text("Next: \(n.name)").lineLimit(1).truncationMode(.tail).minimumScaleFactor(1); Text(", \(n.amount)").lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1) } }
            }
            .accessibilityElement(children: .combine)
        } else { Text(detail) }
    }
    var body: some View {
        let lines = !oneLine && state.mode == .rest && state.plateChange == nil ? 2 : 1
        let name = Text(state.mode == .rest ? "Rest" : state.exercise), more = next(lines).font(.ui(.subheadline)).foregroundStyle(.white.opacity(0.7))
        if oneLine {
            // Every name is the same size, so the words beside a long one go under it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) { name.display(17, .bold).fixedSize(); Spacer(minLength: 0); more.fixedSize() }
                VStack(alignment: .leading, spacing: 0) { name.display(17, .bold); if !detail.isEmpty { more.minimumScaleFactor(0.75) } }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .lineLimit(1)
        } else { VStack(alignment: .leading, spacing: 3) {
            name.display(20, .bold)
            // Rest has room for a second line, and the weight comes last.
            if !detail.isEmpty { more.lineLimit(lines).fixedSize(horizontal: false, vertical: state.mode == .rest) }
            if !isStale, let plates = state.mode == .rest ? state.plateChange : state.mode == .set ? state.plates : nil { Text(plates).display(17, .bold) }
        }
        .lineLimit(1).minimumScaleFactor(0.75) }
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
            else if state.mode == .count, let a = state.timerStart { Text(timerInterval: a...a.addingTimeInterval(86_400), countsDown: false) }
            else if state.isTiming, let a = state.timerStart, let b = state.timerEnd, b > a { Text(timerInterval: a...b, countsDown: true) }
            else if counts { Text("\(state.done)/\(state.total)") }
        }
        .display(size, .black).foregroundStyle(color).monospacedDigit().multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.6)
        .frame(maxWidth: size * (state.countsUp == true ? 3.6 : 2.7), alignment: .trailing)
    }
}

private struct Controls: View {
    let state: SessionActivityAttributes.ContentState
    var height: CGFloat = 44

    var body: some View {
        switch state.mode {
        case .set:
            HStack(spacing: Space.s) {
                missed
                if state.isTimed { solid(state.countsUp == true ? "Start" : "Start timer", "play.fill", StartHoldIntent(setID: state.setID)) }
                else { solid("Done", "checkmark", MarkSetIntent(setID: state.setID, done: true)) }
            }
        case .hold:
            VStack(spacing: height < 44 ? Space.s : Space.m) {
                if let a = state.timerStart, let b = state.timerEnd, b > a { Thread(from: a, to: b, color: state.cloth.digit) }
                HStack(spacing: Space.s) { missed; solid("Done", "checkmark", MarkSetIntent(setID: state.setID, done: true)) }
            }
        case .count:
            HStack(spacing: Space.s) { pause("Pause"); solid("Done", "checkmark", MarkSetIntent(setID: state.setID, done: true)) }
        case .paused where state.countsUp == true:
            HStack(spacing: Space.s) { pause("Carry on"); solid("Done", "checkmark", MarkSetIntent(setID: state.setID, done: true)) }
        case .paused:
            HStack(spacing: Space.s) { missed; solid("Done", "checkmark", MarkSetIntent(setID: state.setID, done: true)) }
        case .rest:
            Button(intent: SkipRestIntent()) { label("Skip rest", "forward.fill").background(.white.opacity(0.12), in: .corner(.button)) }.buttonStyle(.plain)
        case .finished: EmptyView()
        }
    }

    private func pause(_ title: String) -> some View {
        Button(intent: PauseIntent()) {
            // Dashes are for a miss.
            label(title, nil).overlay { RoundedRectangle(cornerRadius: Corner.button.rawValue).inset(by: 1).stroke(.white, lineWidth: Stroke.line) }.contentShape(.rect)
        }
        .buttonStyle(.plain).frame(maxWidth: 112)
    }
    private var missed: some View {
        Button(intent: MarkSetIntent(setID: state.setID, done: false)) {
            label("Missed", nil).overlay { RoundedRectangle(cornerRadius: Corner.button.rawValue).inset(by: 1).stroke(.white.opacity(0.8), style: Stroke.admit) }.contentShape(.rect)
        }
        .buttonStyle(.plain).frame(maxWidth: 112)
    }
    private func solid(_ title: String, _ symbol: String, _ intent: some LiveActivityIntent) -> some View {
        Button(intent: intent) { label(title, symbol).background(state.countsUp == true && state.cloth.isDeep ? state.cloth.color : Cloth.teal.color, in: .corner(.button)) }.buttonStyle(.plain)
    }
    private func label(_ title: String, _ symbol: String?) -> some View {
        HStack(spacing: Space.xs) { if let symbol { Image(systemName: symbol) }; Text(title) }.display(17, .bold)
            .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: height)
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
