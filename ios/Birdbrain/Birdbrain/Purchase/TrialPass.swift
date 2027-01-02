import Foundation
import Observation
import StoreKit

/// What this person may do (DECISIONS.md #250): the download is free, listening is free for 7 days, and then a single
/// purchase keeps it. Only listening waits for it: saved birds, recordings, the map and the calendar stay open.
nonisolated enum Access: Equatable, Sendable {
    /// Neither the trial nor the app was ever taken.
    case new
    /// Whole days left, 7 on the first day and 1 on the last.
    case trial(daysLeft: Int)
    case ended
    case owned

    var mayListen: Bool {
        switch self {
        case .trial, .owned: true
        case .new, .ended: false
        }
    }
}

/// The rules, apart from Apple's store so that they can be tested.
nonisolated enum TrialRules {
    static let days = 7
    /// Apple's rule 3.1.1: a trial is a free, non-consumable purchase named "7-day Trial". Apple keeps its date, so
    /// deleting the app does not start it again.
    static let trialID = "com.sabihusman.Birdbrain.trial7"
    static let fullID = "com.sabihusman.Birdbrain.full"

    static func access(owned: Bool, trialStarted: Date?, now: Date) -> Access {
        if owned { return .owned }
        guard let start = trialStarted else { return .new }
        let left = start.addingTimeInterval(Double(days) * 86_400).timeIntervalSince(now)
        return left > 0 ? .trial(daysLeft: min(days, Int((left / 86_400).rounded(.up)))) : .ended
    }

    static func leftText(_ n: Int) -> String { n == 1 ? "day left to try Birdbrain" : "days left to try Birdbrain" }

    /// The line in Settings.
    static func settingsText(_ access: Access) -> String {
        switch access {
        case .new: "7 days free"
        case .trial(let n): n == 1 ? "1 day left" : "\(n) days left"
        case .ended: "Trial ended"
        case .owned: "Bought"
        }
    }
}

/// Apple's store, or a made-up one in tests.
protocol TrialStore: Sendable {
    /// What this Apple Account owns here: each product's id and first purchase date. Kept on the phone, so it works offline.
    func owned() async -> [String: Date]
    /// The full app's price as the App Store writes it ("$1.99"); nil when it can't be reached or the products are missing.
    func price() async -> String?
    func buy(_ id: String) async throws -> TrialPass.Outcome
    /// Asks Apple again (the person may have to sign in).
    func restore() async throws
}

nonisolated struct AppleStore: TrialStore {
    func owned() async -> [String: Date] {
        var all: [String: Date] = [:]
        // Each product's latest purchase, not `currentEntitlements`: that list stayed empty after a confirmed purchase
        // (iOS 27, Apple's test store), while this one was right at once. A refund has a revocation date.
        for id in [TrialRules.trialID, TrialRules.fullID] {
            if case .verified(let t) = await Transaction.latest(for: id), t.revocationDate == nil { all[id] = t.originalPurchaseDate }
        }
        return all
    }

    func price() async -> String? {
        let found = (try? await Product.products(for: [TrialRules.fullID, TrialRules.trialID])) ?? []
        // Both must be there: a trial without the price after it may not be offered.
        guard found.count == 2 else { return nil }
        return found.first { $0.id == TrialRules.fullID }?.displayPrice
    }

    func buy(_ id: String) async throws -> TrialPass.Outcome {
        guard let product = try await Product.products(for: [id]).first else { throw TrialPass.Problem.unreachable }
        switch try await product.purchase() {
        case .success(.verified(let t)):
            await t.finish()
            return .done
        case .success(.unverified): throw TrialPass.Problem.unverified
        case .pending: return .waiting
        case .userCancelled: return .cancelled
        @unknown default: return .cancelled
        }
    }

    func restore() async throws { try await AppStore.sync() }
}

/// The trial and the purchase on this phone, and the sheet that offers them when someone taps Start listening.
@MainActor @Observable final class TrialPass {
    static let shared = TrialPass(store: AppleStore())

    enum Outcome: Sendable { case done, waiting, cancelled }
    enum Problem: Error { case unreachable, unverified }
    /// Why the sheet is open: a tap on Start, or the row in Settings (then nothing starts afterwards).
    enum Asked: String, Identifiable { case start, settings; var id: String { rawValue } }

    private(set) var access: Access = .new
    private(set) var price: String?
    private(set) var busy = false
    /// What went wrong or is being waited for, in words.
    private(set) var note: String?
    var asked: Asked?

    @ObservationIgnored private let store: any TrialStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var waiting: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var goesOn = false
    /// Bought just now: Apple's own list can be a moment behind its answer to the purchase.
    @ObservationIgnored private var justBought: [String: Date] = [:]
    @ObservationIgnored private var updates: Task<Void, Never>?

    /// The day the "days left" page was last shown; it shows once a day.
    nonisolated static let shownKey = "birdbrain.trial.shown"

    init(store: any TrialStore, defaults: UserDefaults = .standard, now: @escaping () -> Date = { .now }) {
        self.store = store
        self.defaults = defaults
        self.now = now
    }

    /// Purchases made elsewhere (a code from a link, a parent's approval, another device) arrive here while the app runs.
    func watch() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await self?.refresh()
            }
        }
    }

    func refresh() async {
        let listed = await store.owned()
        for id in listed.keys { justBought[id] = nil } // from here on Apple's list decides, refunds included
        let owned = listed.merging(justBought) { listed, _ in listed }
        access = TrialRules.access(owned: owned[TrialRules.fullID] != nil, trialStarted: owned[TrialRules.trialID], now: now())
        // Opened by Start and bought meanwhile (an approval came through): it goes on by itself.
        if access == .owned && asked == .start { finish(true) }
    }

    func loadPrice() async {
        price = await store.price() ?? price
        if price == nil && access != .owned { note = "The App Store can’t be reached. Check your connection and try again." }
    }

    /// Before every listen. True at once for someone who bought it, or whose trial runs and who saw the days left today;
    /// else the sheet decides.
    func mayListen() async -> Bool {
        await refresh()
        if access == .owned { return true }
        if case .trial = access, defaults.string(forKey: Self.shownKey) == today { return true }
        waiting?.resume(returning: false) // an older question that never got its answer
        goesOn = false
        note = nil
        return await withCheckedContinuation { done in
            waiting = done
            asked = .start
        }
    }

    /// The sheet has gone, by a button or a swipe: the listen that waited starts, or does not.
    func closed() {
        waiting?.resume(returning: goesOn)
        waiting = nil
        goesOn = false
    }

    func openFromSettings() { note = nil; asked = .settings }

    func startTrial() async { await buy(TrialRules.trialID) }
    func buyFull() async { await buy(TrialRules.fullID) }

    /// "Continue trial".
    func carryOn() { finish(access.mayListen) }
    func notNow() { finish(false) }

    private func buy(_ id: String) async {
        guard !busy else { return }
        busy = true
        note = nil
        defer { busy = false }
        do {
            switch try await store.buy(id) {
            case .done:
                justBought[id] = now()
                await refresh()
                finish(access.mayListen)
            case .waiting: note = "Waiting for approval. You can go on as soon as it is given."
            case .cancelled: break
            }
        } catch Problem.unverified {
            // Apple may have taken the payment, so this must not say that it didn't.
            note = "The purchase couldn’t be confirmed on this iPhone. Tap Restore purchase before you try to buy again."
        } catch {
            note = "That didn’t work. Check your connection and try again."
        }
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        note = nil
        defer { busy = false }
        do { try await store.restore() } catch {
            if case StoreKitError.userCancelled = error { return }
            note = "The App Store can’t be reached. Check your connection and try again."
            return
        }
        await refresh()
        if access == .owned { finish(true) } else { note = "No purchase was found for this Apple Account." }
    }

    /// Apple's own page for codes has closed: what the code gave is looked up again.
    func codeEntered(_ id: String? = nil) async {
        if let id { justBought[id] = now() }
        await refresh()
        if access == .owned { finish(true) }
    }

    private func finish(_ on: Bool) {
        guard asked != nil else { return }
        goesOn = on && asked == .start
        if goesOn, case .trial = access { defaults.set(today, forKey: Self.shownKey) }
        asked = nil
    }

    private var today: String { WhatsNew.localDay(now()) }

    #if DEBUG
    /// Pictures and tests: a pass that is already in some state.
    static func demo(_ access: Access, price: String? = "$1.99") -> TrialPass {
        let p = TrialPass(store: DemoStore(shownPrice: price))
        p.access = access
        p.asked = .start
        p.price = price
        return p
    }
    #endif
}

#if DEBUG
/// Sells nothing and asks Apple nothing.
nonisolated struct DemoStore: TrialStore {
    var shownPrice: String? = "$1.99"
    func owned() async -> [String: Date] { [:] }
    func price() async -> String? { shownPrice }
    func buy(_ id: String) async throws -> TrialPass.Outcome { .cancelled }
    func restore() async throws {}
}
#endif
