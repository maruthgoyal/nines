import StoreKit
import SwiftUI
import UniformTypeIdentifiers

/// The account part of Settings: the plan, how much of it is used, the backup, and the ways out.
struct AccountSettings: View {
    @Environment(AppModel.self) private var app
    @State private var managing = false
    @State private var leaving = false
    @State private var deleting = false
    @State private var busy = false
    @State private var problem: String?
    @State private var export: URL?
    @State private var picking = false

    var body: some View {
        if let me = app.cloud.me {
            VStack(alignment: .leading, spacing: Space.m) {
                SectionTitle("Account")
                Rows {
                    if app.cloud.isExpired {
                        Ends { Text("You've been signed out") } last: { small("Sign in") { app.sheet = .signIn } }
                    }
                    plan(me)
                    used(me)
                    if app.backup?.needsKey == true {
                        Ends { Text("Your backup is locked") } last: { small("Unlock") { app.sheet = .backupKey } }
                    } else {
                        Ends { Text("Backup") } last: { Text(backup).foregroundStyle(.inkSoft) }.accessibilityElement(children: .combine)
                        if app.backup?.lock != nil { Button { app.sheet = .backupKey } label: { row("Recovery code", "key") }.buttonStyle(.plain).disabled(busy) }
                    }
                    if let export {
                        ShareLink(item: export) { row("Save or share your data", "square.and.arrow.up") }.buttonStyle(.plain)
                    } else {
                        Button { run { export = try await app.cloud.export(app.store.records.everything()) } } label: { row("Get a copy of your data", "arrow.down.doc") }.buttonStyle(.plain).disabled(busy)
                    }
                    Button { picking = true } label: { row("Bring in your other Nines", "square.and.arrow.down") }.buttonStyle(.plain).disabled(busy)
                        .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(exportedAs: "com.maruthgoyal.nines.move")]) { r in
                            run { app.incoming = try await Self.copy(try r.get()) }
                        }
                    Button { run { await app.backup?.send(); leaving = true } } label: { row("Sign out", me.email) }.buttonStyle(.plain).disabled(busy)
                        .confirmationDialog("Sign out?", isPresented: $leaving, titleVisibility: .visible) {
                            Button("Sign out") { app.signOut() }
                        } message: { Text(signOutNote) }
                }
                if let problem { Text(problem).font(.ui(.subheadline, .medium)) }
                Text("Your coach is Claude, made by Anthropic. It's sent what you share here so it can answer. It isn't a doctor and can be wrong, so check with one about anything medical.").font(.ui(.footnote)).foregroundStyle(.inkSoft)
                LegalLinks()
                Button("Delete account") { deleting = true }.buttonStyle(.admit).disabled(busy)
                    .confirmationDialog("Delete your account?", isPresented: $deleting, titleVisibility: .visible) {
                        if me.plan.isPaid, me.plan.renews { Button("Cancel my subscription first") { managing = true } }
                        Button("Delete everything", role: .destructive) { run { try await app.deleteAccount() } }
                    } message: { Text(deleteNote(me)) }
            }
            .task { if !app.cloud.isExpired { try? await app.cloud.refresh() } }
            .manageSubscriptionsSheet(isPresented: $managing)
            .onChange(of: managing) { _, open in if !open { Task { try? await app.cloud.refresh() } } }
        }
    }

    // MARK: Rows

    private func plan(_ me: Me) -> some View {
        Ends {
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(me.plan.isFree ? "Free plan" : me.plan.isPaid ? "Monthly plan" : "Free trial")
                if let d = me.plan.valid_until { Text("\(me.plan.renews ? "Renews" : "Ends") \(day(d))").font(.ui(.footnote)).foregroundStyle(.inkSoft) }
            }
        } last: {
            if me.plan.isFree { EmptyView() } else if me.plan.isPaid { small("Manage") { managing = true } } else { small("See plans") { app.sheet = .plans } }
        }
    }

    private func used(_ me: Me) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack { Text("Coach time used"); Spacer(); Text("\(Int(me.usage.used * 100))%").monospacedDigit().foregroundStyle(.inkSoft) }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.raised)
                    RoundedRectangle(cornerRadius: 3).fill(Cloth.teal.color).frame(width: g.size.width * me.usage.used)
                }
            }
            .frame(height: 10).accessibilityHidden(true)
            if let d = me.usage.resets_at { Text("Starts over \(d.formatted(.dateTime.month(.wide).day()))").font(.ui(.footnote)).foregroundStyle(.inkSoft) }
        }
        .padding(.vertical, Space.s).accessibilityElement(children: .combine)
    }

    private var backup: String {
        if app.cloud.isExpired { return "Paused until you sign in" }
        if app.backup?.problem != nil { return "Waiting to reach Nines" }
        // What's waiting is counted in the database, so this looks again whenever a run ends.
        _ = app.backup?.lastDone
        return app.store.records.waiting > 0 ? "Saving" : "Up to date"
    }

    private func row(_ title: String, _ symbol: String) -> some View {
        HStack { Text(title); Spacer(); if busy { ProgressView() } else { Image(systemName: symbol).foregroundStyle(.inkSoft) } }.frame(minHeight: 44).contentShape(.rect)
    }
    private func row(_ title: String, _ detail: String?) -> some View {
        Ends { Text(title) } last: { if let detail { Text(detail).font(.ui(.footnote)).foregroundStyle(.inkSoft).lineLimit(1).truncationMode(.middle) } }.frame(minHeight: 44).contentShape(.rect)
    }
    private func small(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(title).font(.ui(.subheadline, .semibold)).foregroundStyle(.ink).padding(.horizontal, Space.m).frame(minHeight: 40).background(Color.raised, in: .corner(.button)).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain).disabled(busy)
    }

    /// Their file stays where it is. Whatever comes in is deleted once it's read.
    nonisolated private static func copy(_ file: URL) async throws -> URL {
        let mine = file.startAccessingSecurityScopedResource()
        defer { if mine { file.stopAccessingSecurityScopedResource() } }
        let copy = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).ninesmove")
        try FileManager.default.copyItem(at: file, to: copy)
        return copy
    }

    // MARK: Words

    /// With the year once it isn't this one: a year from today would read as today.
    private func day(_ d: Date) -> String {
        let style = Date.FormatStyle.dateTime.month(.wide).day()
        return d.formatted(Calendar.current.isDate(d, equalTo: .now, toGranularity: .year) ? style : style.year())
    }

    private var signOutNote: String {
        let n = app.store.records.waiting
        return n > 0 ? "\(n) change\(n == 1 ? " hasn't" : "s haven't") been backed up yet. They stay on this phone and are saved when you sign in here again." : "Everything's backed up. What's on this phone stays here for when you sign in again."
    }
    private func deleteNote(_ me: Me) -> String {
        let what = "Your plan, logs, workouts, photos and chat are deleted from this phone and from Nines. This can't be undone. Workouts and food saved to Apple Health stay there."
        return me.plan.isPaid && me.plan.renews ? what + " Your App Store subscription keeps charging until you cancel it." : what
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        problem = nil
        Task {
            do { try await work() } catch { problem = error.spoken }
            busy = false
        }
    }
}
