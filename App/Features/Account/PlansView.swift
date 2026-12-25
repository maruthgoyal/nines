import StoreKit
import SwiftUI

struct PlansView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var picked = Shop.ids[1]
    @State private var busy = false
    @State private var problem: String?

    private var plan: Product? { app.shop.plans.first { $0.id == picked } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                ScreenTitle(title: "Keep your coach") { CloseButton() }
                if let me = app.cloud.me { Text(me.isOut ? "That was your free trial. Everything you've sewn in stays yours." : "You've used \(Int(me.usage.used * 100))% of your free trial.").foregroundStyle(.inkSoft) }
                VStack(alignment: .leading, spacing: Space.l) {
                    point(.mustard, "A plan that bends when life does")
                    point(.teal, "Workouts, meals and form checks, whenever you ask")
                    point(.crimson, "Backed up, so a new phone picks up your quilt")
                }
                if app.shop.plans.isEmpty {
                    if let p = app.shop.problem { VStack(alignment: .leading, spacing: Space.m) { Text(p); Button("Try again") { Task { await app.shop.load() } }.buttonStyle(QuietButton(height: 50)) }.card() } else { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
                } else {
                    VStack(spacing: Space.s) { ForEach(app.shop.plans.reversed()) { option($0) } }
                }
                if let problem { Text(problem).font(.ui(.subheadline, .medium)) }
                Button { buy() } label: { if busy { ProgressView().tint(.canvas) } else { Text(plan.map { "Go \(isYearly($0) ? "yearly" : "monthly") for \($0.displayPrice)" } ?? "Pick a plan") } }
                    .buttonStyle(.primary).disabled(busy || plan == nil)
                if onTheWeb { web }
                Button("Restore purchases") { run { try await app.shop.restore() } }.buttonStyle(.quiet).disabled(busy)
                if let p = plan {
                    Text("\(p.displayPrice) every \(isYearly(p) ? "year" : "month"), charged to your Apple Account, until you cancel. Cancel at least a day before it renews, in Settings here or in the App Store. Each month comes with a set amount of coach time, and Settings shows how much you've used.")
                        .font(.ui(.footnote)).foregroundStyle(.inkSoft)
                }
                LegalLinks()
            }
            .padding(.horizontal, Space.page).padding(.vertical, Space.xl)
        }
        .onCanvas()
        .task { await app.shop.load() }
        // Paid for on the web, or approved by a parent, while this was open.
        .onChange(of: app.cloud.me?.plan.isPaid) { _, paid in if paid == true { finish() } }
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

    private func option(_ p: Product) -> some View {
        let on = p.id == picked
        return Button { picked = p.id; Haptics.tick() } label: {
            HStack(spacing: Space.m) {
                Swatch(cloth: isYearly(p) ? .navy : .sky, sewn: on ? .kept : .blank, size: 34)
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(isYearly(p) ? "Yearly" : "Monthly").display(20)
                    Text(detail(p)).font(.ui(.footnote)).foregroundStyle(.inkSoft)
                }
                Spacer(minLength: Space.s)
                Text(p.displayPrice).display(20).monospacedDigit()
            }
            .padding(Space.l).frame(maxWidth: .infinity, minHeight: 76).background(Color.surface, in: .corner(.card))
            .overlay { if on { RoundedRectangle(cornerRadius: Corner.card.rawValue).inset(by: 1).stroke(Color.ink, lineWidth: 2) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: The web

    /// Apple allows this link on the US App Store only. The server can take it away without an app update.
    private var onTheWeb: Bool { app.cloud.me?.web_checkout == true && app.shop.storefront == "USA" }

    private var web: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Button("Pay on the web instead") {
                run { openURL(try await app.cloud.webCheckout(yearly: picked == Shop.ids[1], storefront: app.shop.storefront ?? "")) }
            }
            .buttonStyle(.quiet).disabled(busy)
            Text("Opens Safari. You pay Nines through Stripe, not the App Store.").font(.ui(.footnote)).foregroundStyle(.inkSoft)
        }
    }

    // MARK: Doing it

    private func buy() {
        guard let plan else { return }
        run { _ = try await app.shop.buy(plan) }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        busy = true
        problem = nil
        Task {
            do { try await work() } catch { problem = error.spoken }
            busy = false
        }
    }

    private func finish() {
        Haptics.success()
        dismiss()
        app.resumeCoach()
    }
}
