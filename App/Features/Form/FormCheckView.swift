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
                VStack(alignment: .leading, spacing: 24) {
                    TextField("Which exercise?", text: $exercise).font(.display(.title2)).textInputAutocapitalization(.sentences).padding(.horizontal, 4)
                    if stills.isEmpty { start } else { result }
                    if let problem { Text(problem).foregroundStyle(.secondary) }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.canvas.ignoresSafeArea())
            .navigationTitle("Form check").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                if !stills.isEmpty { Button("Ask my coach") { send() }.buttonStyle(.primary).padding(20).disabled(exercise.isEmpty || app.coach.isWorking) }
            }
            .onChange(of: picked) { _, p in
                guard let p else { return }
                working = true
                Task {
                    if let clip = try? await p.loadTransferable(type: Clip.self) { await analyze(clip.url) } else { problem = "That video wouldn't load."; working = false }
                    picked = nil
                }
            }
            .fullScreenCover(isPresented: $camera) { CameraPicker(onVideo: { u in Task { await analyze(u) } }).ignoresSafeArea() }
        }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 20) {
            if working {
                VStack(spacing: 14) { ProgressView(); Text("Finding your joints").foregroundStyle(.secondary) }.frame(maxWidth: .infinity, minHeight: 200)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    tip("figure.stand", "Whole body in frame, side on for most lifts")
                    tip("iphone", "Phone at hip height, propped up")
                    tip("timer", "One set, under 90 seconds")
                }
                .card()
                if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("Film a set") { camera = true }.buttonStyle(.primary) }
                PhotosPicker(selection: $picked, matching: .videos) { Text("Pick a video") }.buttonStyle(.quiet)
                Text("Joints are found on your phone. If you ask your coach, up to 12 still frames go to Anthropic, not the video.").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
        }
    }
    private func tip(_ s: String, _ t: String) -> some View {
        HStack(spacing: 14) { Image(systemName: s).foregroundStyle(.secondary).frame(width: 26); Text(t) }
    }

    private var result: some View {
        let s = stills[min(index, stills.count - 1)], ranges = FormCheck.ranges(stills)
        return VStack(alignment: .leading, spacing: 18) {
            Image(uiImage: s.image).resizable().scaledToFit().overlay { JointOverlay(joints: s.joints) }.clipShape(.rect(cornerRadius: 24, style: .continuous)).frame(maxWidth: .infinity).frame(maxHeight: 440)
            if stills.count > 1 {
                Slider(value: Binding(get: { Double(index) }, set: { index = Int($0.rounded()) }), in: 0...Double(stills.count - 1), step: 1).accessibilityLabel("Frame")
            }
            if ranges.isEmpty { Text("Couldn't make out your joints in this one. More light or a clearer angle helps.").foregroundStyle(.secondary) }
            else {
                VStack(spacing: 12) {
                    ForEach(ranges, id: \.name) { r in
                        HStack { Text(r.name).foregroundStyle(.secondary); Spacer(); Text("\(Int(r.low))° to \(Int(r.high))°").font(.headline).monospacedDigit() }
                    }
                }
                .card()
                Text("Measured from this camera angle. 180° is straight.").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
            Button("Use a different video") { stills = [] }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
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
        let shots = stills.compactMap { try? Media.photo($0.image, name: "Frame", maxSide: 900) }
        app.coach.send("Can you check my \(exercise.lowercased()) form?", attachments: shots, hidden: FormCheck.summary(stills, exercise: exercise))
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
    var body: some View {
        Canvas { g, size in
            func p(_ n: String) -> CGPoint? { joints[n].map { CGPoint(x: $0.x * size.width, y: (1 - $0.y) * size.height) } }
            for (a, b) in FormCheck.limbs {
                guard let a = p(a), let b = p(b) else { continue }
                var path = Path(); path.move(to: a); path.addLine(to: b)
                g.stroke(path, with: .color(.white.opacity(0.9)), style: .init(lineWidth: 4, lineCap: .round))
            }
            for n in joints.keys where n != "neck" { if let c = p(n) { g.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(.ember)) } }
        }
        .accessibilityHidden(true)
    }
}
