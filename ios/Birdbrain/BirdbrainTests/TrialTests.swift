import Foundation
import StoreKitTest
import Testing
@testable import Birdbrain

/// The free trial and the purchase (#250), over a made-up store: nothing is bought.
@MainActor
struct TrialTests {
    final class FakeStore: TrialStore, @unchecked Sendable {
        var has: [String: Date] = [:]
        var outcome: TrialPass.Outcome = .done
        var fails = false
        var shownPrice: String? = "$1.99"
        var comesBack: [String: Date] = [:]
        /// Apple's list has not caught up with the purchase yet.
        var lags = false
        let now: Date
        init(now: Date) { self.now = now }
        func owned() async -> [String: Date] { has }
        func price() async -> String? { shownPrice }
        func buy(_ id: String) async throws -> TrialPass.Outcome {
            if fails { throw TrialPass.Problem.unreachable }
            if outcome == .done && !lags { has[id] = now }
            return outcome
        }
        func restore() async throws { if fails { throw TrialPass.Problem.unreachable }; has.merge(comesBack) { $1 } }
    }

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let store: FakeStore
    let defaults: UserDefaults
    init() {
        store = FakeStore(now: now)
        defaults = UserDefaults(suiteName: "trial-\(UUID())")!
    }
    private func pass(_ at: Date? = nil) -> TrialPass { let t = at ?? now; return TrialPass(store: store, defaults: defaults, now: { t }) }
    private func ask(_ p: TrialPass, then act: (TrialPass) async -> Void) async -> Bool {
        async let answer = p.mayListen()
        while p.asked == nil { await Task.yield() }
        await act(p)
        p.closed() // what the sheet's onDismiss does
        return await answer
    }

    @Test func theDaysCountDown() {
        func at(_ days: Double) -> Access { TrialRules.access(owned: false, trialStarted: now, now: now.addingTimeInterval(days * 86_400)) }
        #expect(at(0) == .trial(daysLeft: 7) && at(0.9) == .trial(daysLeft: 7) && at(1.1) == .trial(daysLeft: 6))
        #expect(at(6.99) == .trial(daysLeft: 1) && at(7) == .ended && at(400) == .ended)
        #expect(at(-3) == .trial(daysLeft: 7)) // a clock set back never shows more than 7
        #expect(TrialRules.access(owned: false, trialStarted: nil, now: now) == .new)
        #expect(TrialRules.access(owned: true, trialStarted: now, now: now.addingTimeInterval(9e6)) == .owned)
        #expect(TrialRules.leftText(1) == "day left to try Birdbrain" && TrialRules.settingsText(.trial(daysLeft: 5)) == "5 days left")
    }

    @Test func aNewPersonStartsTheTrialAndListens() async {
        let p = pass()
        #expect(await ask(p) { await $0.startTrial() })
        #expect(p.access == .trial(daysLeft: 7) && p.asked == nil)
        #expect(await p.mayListen()) // no second question that day
    }

    /// Seen with Apple's test store: bought, and not in its list yet. The listen still starts.
    @Test func aLateListDoesNotStopTheListen() async {
        store.lags = true
        #expect(await ask(pass()) { await $0.startTrial() })
        #expect(await ask(pass()) { await $0.buyFull() })
        #expect(await ask(pass()) { await $0.codeEntered(TrialRules.fullID) })
    }

    @Test func swipingItAwayDoesNotListen() async {
        #expect(!(await ask(pass()) { $0.asked = nil }))
        #expect(!(await ask(pass()) { $0.carryOn() })) // nothing to carry on with
    }

    @Test func theDaysLeftShowOncePerDay() async {
        store.has[TrialRules.trialID] = now
        let tomorrow = pass(now.addingTimeInterval(86_400 * 2))
        let goes = await ask(tomorrow) { #expect($0.access == .trial(daysLeft: 5)); $0.carryOn() }
        #expect(goes)
        #expect(await tomorrow.mayListen())
        #expect(await ask(pass(now.addingTimeInterval(86_400 * 3))) { $0.carryOn() })
    }

    @Test func afterTheTrialOnlyThePurchaseListens() async {
        store.has[TrialRules.trialID] = now.addingTimeInterval(-8 * 86_400)
        #expect(!(await ask(pass()) { $0.notNow() }))
        #expect(await ask(pass()) { await $0.buyFull() })
        #expect(await pass().mayListen()) // owned: never asked again
    }

    @Test func problemsSaySoAndKeepTheSheetOpen() async {
        let p = pass()
        let goes = await ask(p) {
            store.outcome = .waiting
            await $0.buyFull()
            #expect($0.note?.hasPrefix("Waiting") == true && $0.asked != nil)
            store.fails = true
            await $0.buyFull()
            #expect($0.note?.contains("didn’t work") == true && !$0.busy)
        }
        #expect(!goes)
        store.shownPrice = nil
        await p.loadPrice()
        #expect(p.note?.contains("can’t be reached") == true)
    }

    @Test func aPurchaseComesBack() async {
        let none = await ask(pass()) { await $0.restore(); #expect($0.note?.hasPrefix("No purchase") == true) }
        #expect(!none)
        store.comesBack = [TrialRules.fullID: now]
        #expect(await ask(pass()) { await $0.restore() })
    }

    /// A code gives the full app, and the listen that waited starts.
    @Test func aCodeOpensIt() async {
        #expect(!(await ask(pass()) { await $0.codeEntered() })) // closed without one
        #expect(await ask(pass()) { store.has[TrialRules.fullID] = now; await $0.codeEntered() })
    }

    @Test func fromSettingsNothingStarts() async {
        let p = pass()
        p.openFromSettings()
        await p.buyFull()
        #expect(p.access == .owned && p.asked == nil)
    }

    @Test func listeningWaitsForIt() async throws {
        let model = ListenModel(store: try SightingStore.inMemory())
        model.mayListen = { false }
        await model.start()
        #expect(model.state == .idle)
    }

    /// Apple's own code over its test store on this Mac's file: no Apple Account, no money.
    @Test(.timeLimit(.minutes(1))) func applesStore() async throws {
        let session = try SKTestSession(configurationFileNamed: "Birdbrain")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        defer { session.clearTransactions() }
        let apple = AppleStore()
        // The test store takes a moment to take over from the real one; before that it has no products.
        var price = await apple.price()
        for _ in 0..<20 where price == nil {
            try await Task.sleep(for: .milliseconds(500))
            price = await apple.price()
        }
        #expect(price?.contains("1.99") == true)
        #expect(await apple.owned().isEmpty)
        for id in [TrialRules.trialID, TrialRules.fullID] {
            #expect(try await apple.buy(id) == .done)
            var has = await apple.owned()[id] != nil
            for _ in 0..<20 where !has {
                try await Task.sleep(for: .milliseconds(500))
                has = await apple.owned()[id] != nil
            }
            #expect(has, "\(id)")
        }
        // A refund takes the full app back.
        let full = try #require(session.allTransactions().first { $0.productIdentifier == TrialRules.fullID })
        try session.refundTransaction(identifier: full.identifier)
        var still = true
        for _ in 0..<20 where still {
            try await Task.sleep(for: .milliseconds(250))
            still = await apple.owned()[TrialRules.fullID] != nil
        }
        #expect(!still)
    }
}
