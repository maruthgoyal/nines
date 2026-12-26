import SwiftUI

/// The last row of a workout: the headphones and Coach, or the hands-free bar in their place.
struct VoiceRow<Before: View>: View {
    @Environment(AppModel.self) private var app
    @ViewBuilder var before: Before

    var body: some View {
        if app.handsFree.isOn { HandsFreeBar().transition(.opacity) }
        else {
            HStack(spacing: Space.s) {
                before
                Spacer(minLength: 0)
                HeadphonesButton()
                CoachChip { app.sheet = .sessionChat }
            }
            .frame(minHeight: 48)
        }
    }
}

struct HeadphonesButton: View {
    @Environment(AppModel.self) private var app
    /// Cooking, when it isn't a workout.
    var prep: String?
    var body: some View {
        if app.store.prefs.hasVoice {
            Button { Haptics.tap(); if let prep { app.handsFree.start(prep: prep) } else { app.handsFree.start() } } label: {
                Image(systemName: "headphones").font(.icon(19, .semibold)).foregroundStyle(.ink).frame(width: 46, height: 46).background(Color.surface, in: .circle).contentShape(.circle.inset(by: -2))
            }
            .buttonStyle(.plain).accessibilityLabel("Hands-free, off").accessibilityHint(prep == nil ? "Reads your sets aloud and listens for done or missed" : "Reads each step aloud and listens for done").accessibilityIdentifier("hands-free")
        }
    }
}

/// Solid ink means the microphone is on. Pale with an outline means it's off.
struct HandsFreeBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Opens the coach. Over a workout that's its own sheet.
    var chat: (() -> Void)?

    private var voice: HandsFree { app.handsFree }
    private var cooks: Bool { voice.prepID != nil }
    private var solid: Bool { voice.micOn }

    private var words: (title: String, detail: String) {
        if let s = voice.saying { return (s, solid ? "Speaking" : "Speaking, mic is off") }
        if let c = voice.choice { return ("Was that \(c.a) or \(c.b)?", solid ? "Say it or tap it" : "Tap it") }
        if let l = voice.logged { return (l, solid ? "Listening" : "Mic is off") }
        if !solid, let t = voice.trouble { return (t == .notOnThisPhone ? "Can't listen on this iPhone" : "Can't use the mic", cooks ? "Still reading steps aloud" : "Still reading sets aloud") }
        if solid, let id = voice.givenUpOn, id == app.store.activeSession?.current?.id { return ("Tap it instead", "Still listening for “done”") }
        if solid { return ("Listening", hint) }
        return (cooks ? "Reading steps aloud" : "Reading sets aloud", "Mic is off")
    }

    /// The first sentences of a long line, so what's there can be read. VoiceOver gets all of it.
    private func short(_ s: String) -> String {
        guard s.count > 30 else { return s }
        var out = ""
        for part in s.components(separatedBy: ". ") { if !out.isEmpty, out.count + part.count >= 28 { break }; out += out.isEmpty ? part : ". " + part }
        return out
    }

    private var hint: String {
        if let s = voice.prepID.flatMap(app.store.prep) { return s.ringing().isEmpty ? "Say “done” or “skip”" : "Say “it’s ready” or “more time”" }
        guard let s = app.store.activeSession, let step = s.current else { return "" }
        if let t = s.timer { return t.kind == .rest ? "Say “skip rest” or “more time”" : "Say “done” to stop here" }
        if step.set.isHold { return "Say “start” or “missed”" }
        guard step.set.reps != nil || step.set.isOpenEnded else { return "Say “done” or “missed”" }
        return "Say “done” or “\(max(1, (s.shown(step).actualReps ?? 8) - 2)) reps”"
    }

    var body: some View {
        let w = words, ink = solid ? Color.canvas : Color.ink
        HStack(spacing: Space.m) {
            mark
            Button { if let chat { chat() } else { app.sheet = .sessionChat } } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(short(w.title)).display(17, .bold).lineLimit(1).minimumScaleFactor(0.7)
                    Text(w.detail).font(.ui(.footnote)).foregroundStyle(ink.opacity(solid ? 0.8 : 0.75)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel("\(w.title). \(w.detail)").accessibilityHint("Opens your coach").accessibilityAddTraits(.isButton).accessibilityIdentifier("hands-free-bar")
            if voice.logged != nil, voice.saying == nil { side("Undo") { voice.undo(); Haptics.soft() } }
            if !solid, voice.trouble == .refused, voice.saying == nil { side("Fix") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) } }
            side("Stop") { voice.stop(); Haptics.soft() }.accessibilityLabel("Stop hands-free").accessibilityIdentifier("hands-free-stop")
        }
        .foregroundStyle(ink)
        .padding(.leading, 7).padding(.trailing, Space.s)
        .frame(minHeight: 56)
        .background {
            if solid { Capsule().fill(Color.ink).overlay { Seam(moves: voice.hearsVoice && !reduceMotion) } }
            else { Capsule().fill(Color.surface).overlay { Capsule().strokeBorder(Color.inkSoft, lineWidth: 2) } }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .animation(.quick, value: solid)
    }

    private var mark: some View {
        Image(systemName: solid ? "mic" : voice.trouble != nil && voice.saying == nil ? "mic.slash" : "speaker.wave.2").font(.icon(18, .semibold))
            .foregroundStyle(.ink).frame(width: 42, height: 42).background(solid ? Color.canvas : .clear, in: .circle).accessibilityHidden(true)
    }

    private func side(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(title).display(17, .bold).lineLimit(1).fixedSize().padding(.horizontal, Space.s).frame(minWidth: 44, minHeight: 48).contentShape(.rect) }.buttonStyle(.plain)
    }

    /// Stitches that travel round the bar while someone is talking.
    private struct Seam: View {
        let moves: Bool
        var body: some View {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moves)) { t in
                Capsule().inset(by: 4.5).stroke(Color.canvas.opacity(0.62), style: .init(lineWidth: 1.6, lineCap: .round, dash: [6, 5], dashPhase: moves ? -(t.date.timeIntervalSinceReferenceDate * 11).truncatingRemainder(dividingBy: 11) : 0))
            }
            .accessibilityHidden(true)
        }
    }
}

struct HandsFreeSettings: View {
    @Environment(AppModel.self) private var app
    private let canListen = PhoneEars.canListenHere

    private func pref(_ path: WritableKeyPath<Prefs, Bool?>, _ usual: Bool) -> Binding<Bool> {
        Binding(get: { app.store.prefs[keyPath: path] ?? usual }, set: { v in app.store.updatePrefs { $0[keyPath: path] = v }; app.handsFree.settingsChanged() })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Hands-free")
            Rows {
                row("Voice in workouts and cooking", "Reads out sets, rest, plates and steps", pref(\.voice, true))
                if app.store.prefs.hasVoice {
                    row("Listen to me", "Off means it talks and never listens", pref(\.listen, true)).disabled(!canListen && !Sound.isQuiet)
                    Toggle("Start with every workout", isOn: pref(\.voiceAlways, false))
                }
            }
            Text(canListen || Sound.isQuiet ? "The mic is only on while the bar at the bottom of the screen is solid. What you say stays on this iPhone and is never saved."
                 : "This iPhone can't understand speech by itself, and the app won't send your voice anywhere, so it only talks.")
                .font(.ui(.footnote)).foregroundStyle(.inkSoft)
            Text("ElevenLabs makes the coach's voice. It gets each line to say, never who you are. Without a signal, your iPhone's own voice steps in.")
                .font(.ui(.footnote)).foregroundStyle(.inkSoft)
        }
    }
    private func row(_ title: String, _ detail: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { VStack(alignment: .leading, spacing: Space.hair) { Text(title); Text(detail).font(.ui(.footnote)).foregroundStyle(.inkSoft) } }
    }
}
