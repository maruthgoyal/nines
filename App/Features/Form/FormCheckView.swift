import PhotosUI
import SwiftUI

struct FormCheckView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var exercise: String
    @State private var picked: PhotosPickerItem?
    @State private var camera = false
    @State private var working = false
    @State private var stills: [FormCheck.Still] = []
    @State private var index = 0
    @State private var problem: String?

    init(exercise: String?) { _exercise = State(initialValue: exercise ?? "") }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    ScreenTitle(title: "Form check", beside: true) { CloseButton() }
                    TextField(text: $exercise, prompt: Text("Which exercise?").foregroundStyle(.inkSoft)) { Text("Which exercise?") }.display(24).textInputAutocapitalization(.sentences).padding(.horizontal, Space.l).frame(minHeight: 60).background(Color.surface, in: .corner(.card))
                    if stills.isEmpty { start } else { result }
                    if let problem { Text(problem).foregroundStyle(.inkSoft) }
                }
                .padding(Space.page)
            }
            .scrollDismissesKeyboard(.interactively)
            .onCanvas()
            .toolbarVisibility(.hidden, for: .navigationBar)
            .fades(!stills.isEmpty).safeAreaInset(edge: .bottom, spacing: 0) {
                if !stills.isEmpty { Button("Ask my coach") { send() }.buttonStyle(.primary).padding(.horizontal, Space.page).padding(.vertical, Space.s).pinned().disabled(exercise.isEmpty || app.coach.isWorking) }
            }
            .onChange(of: picked) { _, p in
                guard let p else { return }
                working = true
                Task {
                    if let clip = try? await p.loadTransferable(type: Clip.self) { await analyze(clip.url) } else { problem = "That video wouldn't load."; working = false }
                    picked = nil
                }
            }
            #if DEBUG
            // `-clip name.mp4` stands in for picking a video; there's no way to script the system picker.
            .task {
                guard Sandbox.name != nil, let c = UserDefaults.standard.string(forKey: "clip") else { return }
                let to = FileManager.default.temporaryDirectory.appending(path: "\(newID()).mp4")
                try? FileManager.default.copyItem(at: DebugPort.folder.appending(path: c), to: to)
                exercise = "Goblet squat"
                await analyze(to)
                // The simulator can't find bodies, so the joints can come from the Mac: `name.json`.
                struct Seen: Decodable { var time: Double; var joints: [String: [CGFloat]] }
                guard let d = try? Data(contentsOf: DebugPort.folder.appending(path: c.replacingOccurrences(of: ".mp4", with: ".json"))), let seen = try? JSONDecoder().decode([Seen].self, from: d) else { return }
                stills = stills.map { s in
                    let j = seen.min { abs($0.time - s.time) < abs($1.time - s.time) }!.joints.mapValues { CGPoint(x: $0[0], y: $0[1]) }
                    return .init(time: s.time, image: s.image, joints: j, angles: FormCheck.angles(j, size: s.image.size))
                }
                index = stills.indices.min { (stills[$0].angles["left knee"] ?? 180) < (stills[$1].angles["left knee"] ?? 180) } ?? 0
            }
            #endif
            .fullScreenCover(isPresented: $camera) { CameraPicker(onVideo: { u in Task { await analyze(u) } }).ignoresSafeArea() }
        }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            if working {
                VStack(spacing: Space.m) { ProgressView(); Text("Finding your joints").foregroundStyle(.inkSoft) }.frame(maxWidth: .infinity, minHeight: 200)
            } else {
                VStack(alignment: .leading, spacing: Space.m) {
                    tip("figure.stand", "Whole body in frame, side on for most lifts")
                    tip("iphone", "Phone at hip height, propped up")
                    tip("timer", "One set, under 90 seconds")
                }
                .card()
                if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("Film a set") { camera = true }.buttonStyle(.primary) }
                PhotosPicker(selection: $picked, matching: .videos) { Text("Pick a video") }.buttonStyle(.quiet)
                Text("Joints are found on your phone. If you ask your coach, up to 12 still frames go to Anthropic through our server, which keeps none of them. The video stays here.").font(.ui(.footnote)).foregroundStyle(.inkSoft).padding(.horizontal, Space.xs)
            }
        }
    }
    @ScaledMetric private var iconWidth: CGFloat = 26
    private func tip(_ s: String, _ t: String) -> some View {
        HStack(spacing: Space.m) { Image(systemName: s).foregroundStyle(.inkSoft).frame(width: iconWidth); Text(t) }
    }

    private var result: some View {
        let s = stills[min(index, stills.count - 1)], ranges = FormCheck.ranges(stills)
        return VStack(alignment: .leading, spacing: Space.l) {
            Image(uiImage: s.image).resizable().scaledToFit().overlay { JointOverlay(joints: s.joints) }.clipShape(.corner(.card)).frame(maxWidth: .infinity).frame(maxHeight: 440)
            if stills.count > 1 {
                Scrubber(value: Double(index) / Double(stills.count - 1), color: .ink, label: "Position in your video") {
                    let i = Int(($0 * Double(stills.count - 1)).rounded())
                    if i != index { index = i; Haptics.tick() }
                }
            }
            if ranges.isEmpty { Text("Couldn't make out your joints in this one. More light or a clearer angle helps.").foregroundStyle(.inkSoft) }
            else {
                VStack(spacing: Space.m) {
                    ForEach(ranges, id: \.name) { r in
                        HStack { Text(r.name).foregroundStyle(.inkSoft); Spacer(); Text("\(Int(r.low))° to \(Int(r.high))°").font(.ui(.headline)).monospacedDigit() }
                    }
                }
                .card()
                Text("Measured from this camera angle. 180° is straight.").font(.ui(.footnote)).foregroundStyle(.inkSoft).padding(.horizontal, Space.xs)
            }
            Button("Use a different video") { stills = [] }.font(.ui(.subheadline, .semibold)).frame(minHeight: 44)
        }
    }

    private func analyze(_ url: URL) async {
        working = true
        problem = nil
        do { stills = try await FormCheck.analyze(url); index = 0 } catch { problem = error.localizedDescription }
        try? FileManager.default.removeItem(at: url)
        working = false
    }

    private func send() {
        let shots = stills.compactMap { s in (try? Media.photo(s.image, name: "Frame", maxSide: 900)).map { ($0, s.joints) } }
        app.coach.send("Can you check my \(exercise.lowercased()) form?", attachments: shots.map(\.0), hidden: FormCheck.summary(stills, exercise: exercise), joints: shots.map(\.1))
        if app.showSession { app.sheet = .sessionChat } else { dismiss(); app.tab = .coach }
    }
}

/// Our own temporary copy of a picked video. Deleted once it's been read.
private struct Clip: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { r in
            let to = FileManager.default.temporaryDirectory.appending(path: "\(newID()).\(r.file.pathExtension)")
            try FileManager.default.copyItem(at: r.file, to: to)
            return Clip(url: to)
        }
    }
}

struct JointOverlay: View {
    let joints: [String: CGPoint]
    /// The part that's off, in pink, and where it should be, dashed.
    var fix: ChatMessage.FormFix?

    var body: some View {
        Canvas { g, size in
            func p(_ n: String) -> CGPoint? { joints[n].map { CGPoint(x: $0.x * size.width, y: (1 - $0.y) * size.height) } }
            func line(_ a: CGPoint, _ b: CGPoint) -> Path { Path { $0.move(to: a); $0.addLine(to: b) } }
            // A dark edge keeps white lines readable on any video.
            for (color, extra) in [(Color.photoScrim, 2.5), (.white, 0.0)] {
                for (a, b) in FormCheck.limbs { if let a = p(a), let b = p(b) { g.stroke(line(a, b), with: .color(color), style: .init(lineWidth: 3 + extra, lineCap: .round)) } }
            }
            if let fix, let a = p(fix.pivot), let b = p(fix.end) {
                g.stroke(line(a, b), with: .color(Cloth.pink.color), style: .init(lineWidth: 7, lineCap: .round))
                let t = fix.turn * .pi / 180, d = CGPoint(x: b.x - a.x, y: b.y - a.y)
                let to = CGPoint(x: a.x + d.x * cos(t) - d.y * sin(t), y: a.y + d.x * sin(t) + d.y * cos(t))
                g.stroke(line(a, to), with: .color(Cloth.mustard.color), style: .init(lineWidth: 5, lineCap: .round, dash: [9, 9]))
            }
            for n in joints.keys where n != "neck" { if let c = p(n) { g.fill(Path(ellipseIn: CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9)), with: .color(.white)) } }
        }
        .accessibilityHidden(true)
    }
}
