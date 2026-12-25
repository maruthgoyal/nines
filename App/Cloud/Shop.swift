import Foundation
import Observation
import StoreKit

/// The App Store's side of the plans. The server checks every purchase itself, so nothing here unlocks anything.
@MainActor @Observable
final class Shop {
    static let ids = ["com.maruthgoyal.nines.monthly", "com.maruthgoyal.nines.yearly"]

    private(set) var plans: [Product] = []
    private(set) var problem: String?
    /// From TestFlight, where Apple charges nobody.
    private(set) var isTest = false

    @ObservationIgnored private let cloud: Cloud
    @ObservationIgnored private var listening: Task<Void, Never>?

    init(cloud: Cloud) { self.cloud = cloud }

    /// Renewals, approvals by a parent, and purchases that never reached the server turn up here.
    func listen(then changed: @escaping @MainActor () -> Void) {
        // Logic tests start their own App Store, which has to come before the first question to it.
        guard listening == nil, Sandbox.name != "unit" else { return }
        listening = Task { [weak self] in
            if await self?.collect() == true { changed() }
            for await t in Transaction.updates { if await self?.hand(over: t) == true { changed() } }
        }
    }

    /// Hands over whatever is still waiting, like a code redeemed before they had an account. True if there was any.
    @discardableResult
    func collect() async -> Bool {
        var any = false
        for await t in Transaction.unfinished where await hand(over: t) { any = true }
        return any
    }

    func load() async {
        problem = nil
        if case .verified(let a)? = try? await AppTransaction.shared { isTest = a.environment == .sandbox }
        do {
            plans = try await Product.products(for: Self.ids).sorted { $0.price < $1.price }
            if plans.isEmpty { problem = "The App Store has no plans to show right now. Try again in a bit." }
        } catch { problem = "Couldn't reach the App Store. Check your connection and try again." }
    }

    /// True once they have the plan. False when they changed their mind or someone still has to approve it.
    func buy(_ p: Product) async throws -> Bool {
        guard let me = cloud.me, let account = UUID(uuidString: me.id) else { throw StoreError("Sign in first.") }
        switch try await p.purchase(options: [.appAccountToken(account)]) {
        case .success(let t):
            try await cloud.bought(t.jwsRepresentation)
            await t.unsafePayloadValue.finish()
            return true
        case .pending: throw StoreError("Waiting for approval. Your plan starts as soon as it's approved.")
        case .userCancelled: return false
        @unknown default: return false
        }
    }

    /// For someone who already pays, on a new phone.
    func restore() async throws {
        try await AppStore.sync()
        var found = false
        for await t in Transaction.currentEntitlements where Self.ids.contains(t.unsafePayloadValue.productID) {
            try await cloud.bought(t.jwsRepresentation)
            found = true
        }
        if !found { throw StoreError("There's no Nines plan on this Apple Account.") }
    }

    /// Kept until the server has it, so a purchase can't get lost. The App Store hands it over again next time.
    private func hand(over t: VerificationResult<Transaction>) async -> Bool {
        guard cloud.signedIn != nil else { return false }
        do {
            try await cloud.bought(t.jwsRepresentation)
            await t.unsafePayloadValue.finish()
            return true
        } catch let e as ServerError where e.status == 400 || e.status == 409 {
            // Someone else's, or not one of ours. Sending it again won't change that.
            await t.unsafePayloadValue.finish()
        } catch {}
        return false
    }
}
