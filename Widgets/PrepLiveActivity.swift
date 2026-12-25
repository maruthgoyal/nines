import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct PrepLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PrepActivityAttributes.self) { c in
            Card(state: c.state.after(c.isStale)).padding(Space.l)
                .activityBackgroundTint(.live).activitySystemActionForegroundColor(.white).environment(\.colorScheme, .dark)
        } dynamicIsland: { c in
            let s = c.state.after(c.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { SmallCabin(cabin: s.cabin).frame(width: 38, height: 38).padding(.leading, Space.s) }
                DynamicIslandExpandedRegion(.trailing) { if s.ringing == nil, let t = s.timers.first {
                    // The words below are the step they're on. This says what the time is for.
                    VStack(alignment: .trailing, spacing: 0) { Countdown(t: t, size: 26, edge: .trailing); Text(t.name).font(.ui(.caption)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.8) }.padding(.trailing, Space.s)
                } }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: Space.s) {
                        HStack(alignment: .firstTextBaseline) { Text(s.ringing?.name ?? s.title).display(18, .bold).layoutPriority(1); Spacer(minLength: 0); Text(s.ringing.map { $0.check ?? "Time's up" } ?? s.position).font(.ui(.subheadline)).foregroundStyle(.white.opacity(0.7)) }.lineLimit(1).minimumScaleFactor(0.7)
                        if let r = s.ringing { Ringing(t: r, height: 38) } else if let id = s.stepID { Done(id: id, cloth: s.cloth, height: 38) }
                    }
                    .padding(.horizontal, Space.s).padding(.bottom, Space.xs)
                }
            } compactLeading: { SmallCabin(cabin: s.cabin, seam: 1).frame(width: 22, height: 22) }
            compactTrailing: { if s.ringing != nil { Image(systemName: "bell.fill") } else if let t = s.timers.first { Countdown(t: t, size: 14, edge: .trailing).frame(maxWidth: 48, alignment: .trailing) } }
            minimal: { SmallCabin(cabin: s.cabin, seam: 1).frame(width: 22, height: 22) }
        }
    }

    private struct Card: View {
        let state: PrepActivityAttributes.ContentState
        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    SmallCabin(cabin: state.cabin).frame(width: 54, height: 54)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(state.ringing?.name ?? state.title).display(20, .bold).lineLimit(2)
                        Text(state.ringing.map { $0.check ?? "Time's up" } ?? state.position).font(.ui(.subheadline)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                    .minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    if state.ringing == nil, let id = state.stepID { Done(id: id, cloth: state.cloth, height: 48).frame(width: 88) }
                }
                if let r = state.ringing { Ringing(t: r, height: 44) }
                else if !state.timers.isEmpty {
                    // The name above its time where they don't fit on one line.
                    ViewThatFits(in: .horizontal) {
                        timers(AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.s)))
                        timers(AnyLayout(VStackLayout(alignment: .leading, spacing: 0)))
                    }
                }
            }
            .foregroundStyle(.white)
        }
        private func timers(_ layout: AnyLayout) -> some View {
            HStack(spacing: Space.l) {
                ForEach(state.timers, id: \.id) { t in layout { Text(t.name).font(.ui(.subheadline)).lineLimit(1); HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                        Countdown(t: t, size: 24, tight: true)
                        // iOS can take a minute or two to turn the card over once a timer is up. Until then it stands at 0:00, and this says when that was.
                        Text("ends \(Text(t.end, style: .time))").font(.ui(.footnote)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.7)
                    } } }
                Spacer(minLength: 0)
            }
        }
    }

    private struct Countdown: View {
        let t: PrepActivityAttributes.ContentState.Timer, size: CGFloat
        var edge = Alignment.leading
        /// Words stand right after it.
        var tight = false
        var body: some View {
            Text(timerInterval: min(t.start, t.end)...t.end, countsDown: true).display(size, .black).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                // A running time fills whatever it's given, and its digits need telling where to stand in there.
                .multilineTextAlignment(edge == .trailing ? .trailing : .leading).frame(maxWidth: size * (t.end.timeIntervalSince(t.start) >= 3600 ? 3.6 : tight ? 2.4 : 2.7), alignment: edge)
        }
    }
    private struct Done: View {
        let id: String, cloth: Cloth, height: CGFloat
        var body: some View {
            Button(intent: PrepDoneIntent(stepID: id)) { Text("Done").display(17, .bold).foregroundStyle(cloth.ink).frame(maxWidth: .infinity, minHeight: height).background(cloth.color, in: .corner(.button)) }.buttonStyle(.plain)
        }
    }
    private struct Ringing: View {
        let t: PrepActivityAttributes.ContentState.Timer, height: CGFloat
        var body: some View {
            HStack(spacing: Space.s) {
                Button(intent: PrepMoreIntent(timerID: t.id)) { label("5 more min").background(.white.opacity(0.12), in: .corner(.button)) }.buttonStyle(.plain)
                Button(intent: PrepSeenIntent(timerID: t.id)) { label("It's ready").background(Cloth.teal.color, in: .corner(.button)) }.buttonStyle(.plain)
            }
        }
        private func label(_ s: String) -> some View { Text(s).display(17, .bold).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: height) }
    }
}
