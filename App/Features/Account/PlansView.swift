import StoreKit
import SwiftUI

/// The plans. While they're signing up it's also where the free trial is one of the choices, and picking it is always possible.
struct PlansView: View {
    /// Takes someone who's signing up on to their coach. nil when it opened over the app.
    var start: (() async throws -> Void)?

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var choice: String?
    @State private var busy = false
    @State private var problem: String?
    @State private var redeeming = false
    @State private var asked = false
    @State private var closing = false

    init(start: (() async throws -> Void)? = nil) { self.start = start }

    private static let free = "free"
    private var isOut: Bool { app.cloud.me?.isOut == true }
    private var picked: String { choice ?? (start != nil && !isOut ? Self.free : Shop.ids[1]) }
    private var plan: Product? { app.shop.plans.first { $0.id == picked } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if start == nil { reasons } else { welcome }
                VStack(spacing: Space.s) {
                    if start != nil, !isOut { option(Self.free, .teal, "Free trial", "No card, no end date", "Free") }
                    ForEach(app.shop.plans.reversed()) { option($0.id, isYearly($0) ? .navy : .sky, isYearly($0) ? "Yearly" : "Monthly", detail($0), $0.displayPrice) }
                }
                if app.shop.plans.isEmpty {
                    if asked, let p = app.shop.problem { VStack(alignment: .leading, spacing: Space.m) { Text(p); Button("Try again") { Task { await app.shop.load() } }.buttonStyle(QuietButton(height: 50)) }.card() } else { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
                }
                if let problem { Text(problem).font(.ui(.subheadline, .medium)) }
                Button { go() } label: { if busy { ProgressView().tint(.canvas) } else { Text(label) } }
                    .buttonStyle(.primary).disabled(busy || (plan == nil && !isFree))
                if start != nil, isOut { Button("Not now") { run { try await start?() } }.buttonStyle(.quiet).disabled(busy) }
                Button("Have a code?") { redeeming = true }.buttonStyle(.quiet).disabled(busy)
                Button("Restore purchases") { run { try await app.shop.restore() } }.buttonStyle(.quiet).disabled(busy)
                if app.shop.isTest { Text("This is a test version, so a plan here is free. Apple shows the price but doesn't charge you.").card() }
                if isFree {
                    Text("You won't be charged unless you pick a plan, now or any time in Settings. Everything you've sewn in stays yours either way.")
                        .font(.ui(.footnote)).foregroundStyle(.inkSoft)
                } else if let p = plan {
                    Text("\(p.displayPrice) every \(isYearly(p) ? "year" : "month"), charged to your Apple Account, until you cancel. Cancel at least a day before it renews, in Settings here or in the App Store. Each month comes with a set amount of coach time, and Settings shows how much you've used.")
                        .font(.ui(.footnote)).foregroundStyle(.inkSoft)
                }
                LegalLinks()
            }
            .padding(.horizontal, Space.page).padding(.vertical, Space.xl)
        }
        .onCanvas()
        .task {
            // They may have been given a plan since the app last asked. Then there's nothing to pick, and this closes.
            if start == nil {
                try? await app.cloud.refresh()
                if app.cloud.me?.plan.isPaid == true { return finish() }
            }
            await app.shop.load()
            asked = true
        }
        // Apple's own sheet, the only way an app may take codes. What it gives comes in like any purchase.
        .offerCodeRedemption(isPresented: $redeeming) { r in
            switch r {
            case .success: run { _ = await app.shop.collect() }
            case .failure(StoreKitError.userCancelled): break
            case .failure: problem = "That code didn't go through. Try it again in a minute."
            }
        }
        // Approved by a parent while this was open.
        .onChange(of: app.cloud.me?.plan.isPaid) { _, paid in
            guard paid == true else { return }
            if start == nil { finish() } else if !busy { run {} }
        }
    }

    @ViewBuilder private var reasons: some View {
        ScreenTitle(title: "Keep your coach") { CloseButton() }
        if let me = app.cloud.me { Text(me.isOut ? "That was your free trial. Everything you've sewn in stays yours." : "You've used \(Int(me.usage.used * 100))% of your free trial.").foregroundStyle(.inkSoft) }
        VStack(alignment: .leading, spacing: Space.l) {
            point(.mustard, "A plan that bends when life does")
            point(.teal, "Workouts, meals and form checks, whenever you ask")
            point(.crimson, "Backed up, so a new phone picks up your quilt")
        }
    }

    @ViewBuilder private var welcome: some View {
        Text(isOut ? "Pick a plan" : "Start free").display(34).accessibilityAddTraits(.isHeader)
        Text(isOut ? "This phone has already had its free trial, so your coach needs a plan to answer." : "The trial has everything in it, and a set amount of coach time. When that's used up, your coach needs a plan to keep going.").foregroundStyle(.inkSoft)
    }

    private func point(_ c: Cloth, _ text: String) -> some View {
        HStack(spacing: Space.m) { Swatch(cloth: c, size: 30); Text(text).font(.ui(.headline)).fixedSize(horizontal: false, vertical: true) }
    }

    private func isYearly(_ p: Product) -> Bool { p.id == Shop.ids[1] }

    /// What a year costs next to twelve months, when that's less.
    private func detail(_ p: Product) -> String {
        guard isYearly(p), let m = app.shop.plans.first(where: { !isYearly($0) }) else { return "Stop any time" }
        let saved = NSDecimalNumber(decimal: 1 - p.price / (m.price * 12)).doubleValue
        let each = (p.price / 12).formatted(p.priceFormatStyle)
        return saved > 0.01 ? "\(each) a month, \(Int((saved * 100).rounded(.down)))% less" : "\(each) a month"
    }

    private func option(_ id: String, _ cloth: Cloth, _ title: String, _ detail: String, _ price: String) -> some View {
        let on = id == picked
        return Button { choice = id; Haptics.tick() } label: {
            // Side by side, "Monthly" and its price would each be cut in two at the largest sizes.
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s)) : AnyLayout(HStackLayout(spacing: Space.m))
            layout {
                Swatch(cloth: cloth, sewn: on ? .kept : .blank, size: 34)
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(title).display(20)
                    Text(detail).font(.ui(.footnote)).foregroundStyle(.inkSoft)
                }
                if !type.isAccessibilitySize { Spacer(minLength: Space.s) }
                Text(price).display(20).monospacedDigit()
            }
            .padding(Space.l).frame(maxWidth: .infinity, minHeight: 76, alignment: .leading).background(Color.surface, in: .corner(.card))
            .overlay { if on { RoundedRectangle(cornerRadius: Corner.card.rawValue).inset(by: 1).stroke(Color.ink, lineWidth: 2) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Doing it

    /// Signing up on the free trial, or with a plan they turned out to have.
    private var isFree: Bool { start != nil && (picked == Self.free || app.cloud.me?.plan.isPaid == true) }
    private var label: String {
        if app.cloud.me?.plan.isPaid == true, start != nil { return "Continue" }
        if isFree { return "Start my free trial" }
        return plan.map { "Go \(isYearly($0) ? "yearly" : "monthly") for \($0.displayPrice)" } ?? "Pick a plan"
    }

    private func go() {
        if isFree { run { if app.cloud.me?.plan.isPaid != true { try await start?() } } } else if let plan { run { _ = try await app.shop.buy(plan) } }
    }

    /// Someone signing up who has a plan by the end of it goes straight on to their coach.
    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        problem = nil
        Task {
            do { try await work(); if app.cloud.me?.plan.isPaid == true { try await start?() } } catch { problem = error.spoken }
            busy = false
        }
    }

    private func finish() {
        guard !closing else { return }
        closing = true
        Haptics.success()
        dismiss()
        app.resumeCoach()
    }
}
