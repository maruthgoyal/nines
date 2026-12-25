import SwiftUI

extension View {
    /// Takes in the file that the personal app makes with everything in it.
    func movingIn() -> some View { modifier(MovingIn()) }
}

private struct MovingIn: ViewModifier {
    @Environment(AppModel.self) private var app
    /// Read and waiting for a yes. Someone who isn't signed in yet does that first.
    @State private var waiting: Move.Contents?
    @State private var isAsking = false
    @State private var note: String?
    /// Where the photos of the latest one are.
    @State private var opened: URL?

    func body(content: Content) -> some View {
        content
            .onOpenURL { app.incoming = $0 }
            .onChange(of: app.incoming, initial: true) { _, url in
                guard let url else { return }
                app.incoming = nil
                Task { await open(url) }
            }
            .onChange(of: app.mode) { _, m in if m == .live, waiting != nil { isAsking = true } }
            .alert("Bring in your other Nines?", isPresented: $isAsking, presenting: waiting) { c in
                Button("Replace what's here", role: .destructive) { bring() }
                Button("Not now", role: .cancel) { waiting = nil }
            } message: { c in
                Text("It has \(Self.list(c)). It takes the place of everything in this account, here and in your backup. Your other app keeps its own copy.")
            }
            .alert("Everything's here", isPresented: .init(get: { app.again != nil }, set: { if !$0 { app.again = nil } }), presenting: app.again) { a in
                if a.any {
                    Button("Connect again") { Task { await app.connect(a) } }
                    Button("Later", role: .cancel) {}
                } else { Button("OK") {} }
            } message: { a in
                Text(a.any ? "iPhone asks once more for what your coach could use, like \(a.health ? "Apple Health" : a.notifications ? "notifications" : "your calendar")." : "Pick up right where you left off.")
            }
            .alert(note ?? "", isPresented: .init(get: { note != nil }, set: { if !$0 { note = nil } })) {}
    }

    private func open(_ url: URL) async {
        guard url.isFileURL else { return }
        app.sheet = nil
        // A file opened earlier and not brought in yet makes room, also when this one turns out to be broken.
        waiting = nil
        let was = isAsking
        isAsking = false
        let all = URL.temporaryDirectory.appending(path: "moving-in"), folder = all.appending(path: UUID().uuidString)
        opened = folder
        let read = await Task.detached { () -> Result<Move.Contents, any Error> in
            try? FileManager.default.removeItem(at: all)
            defer { try? FileManager.default.removeItem(at: url) }
            return Result { try Move.read(url, into: folder) }
        }.value
        // The question about the earlier one has to be gone, or it would stay up and describe that one.
        if was { try? await Task.sleep(for: .seconds(0.7)) }
        // Another one was opened while this was being read.
        guard opened == folder else { return }
        switch read {
        case .success(let c) where c.count("profile") == 0: note = Move.Problem().errorDescription
        case .success(let c):
            waiting = c
            if app.mode == .live { isAsking = true } else { note = "Sign in, and your things come in right after." }
        case .failure(let e): note = e.spoken
        }
    }

    /// The one opened last, whichever the question on screen was first asked about.
    private func bring() {
        guard let c = waiting else { return }
        waiting = nil
        do { try app.moveIn(c) } catch { note = error.spoken }
    }

    /// "214 check-offs, 30 workouts and 12 photos and files"
    static func list(_ c: Move.Contents) -> String {
        let parts = [(c.count("entry"), "check-off", "check-offs"), (c.count("session"), "workout", "workouts"), (c.count("food"), "meal", "meals"),
                     (c.count("chat"), "message", "messages"), (c.files.count, "photo or file", "photos and files")]
        let said = parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }
        return said.isEmpty ? "your settings" : said.formatted(.list(type: .and))
    }
}
