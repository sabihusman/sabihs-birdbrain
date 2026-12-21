import Foundation
import Testing
@testable import Birdbrain

/// What's new (#183): the web app's once-only rules (`src/app/whats-new.ts`, tests/whats-new.test.ts) on the iPhone's
/// own list.
struct WhatsNewTests {
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private func day(_ s: String, _ hour: Int = 12) -> Date {
        ISO8601DateFormatter().date(from: "\(s)T\(String(format: "%02d", hour)):00:00Z")!
    }
    private let card = WhatsNew.Card(title: "T", text: "X", symbol: "star")
    private var sample: [WhatsNew.Entry] {
        [WhatsNew.Entry(id: "b", from: "2026-12-10", until: "2026-12-20", kind: .new, title: "B", text: "",
                        strip: [.member: "New: B"], cards: [.member: [card]]),
         WhatsNew.Entry(id: "a", from: "2026-12-01", until: "2027-01-01", kind: .new, title: "A", text: "",
                        strip: [.member: "New: A", .signedOut: "New: A"], cards: [.member: [card], .signedOut: [card]]),
         WhatsNew.Entry(id: "c", from: "2026-11-01", kind: .fixed, title: "C", text: "")]
    }

    @Test func theNewestUnseenRunningOneShowsOnce() {
        let s = sample
        let pick = { (now: Date, a: WhatsNew.Audience?, st: WhatsNew.State) in
            WhatsNew.pick(entries: s, now: now, audience: a, state: st, calendar: utc)?.id
        }
        #expect(pick(day("2026-12-15"), .member, .init()) == "b")
        #expect(pick(day("2026-12-15"), .member, .init(seen: ["b"])) == "a")
        #expect(pick(day("2026-12-15"), .signedOut, .init()) == "a") // b has no strip for the signed out.
        #expect(pick(day("2026-12-20"), .member, .init()) == "a") // b's last day was the 19th.
        #expect(pick(day("2026-11-30"), .member, .init()) == nil) // Nothing has started.
        #expect(pick(day("2026-12-15"), .member, .init(muted: true)) == nil)
        #expect(pick(day("2026-12-15"), nil, .init()) == nil) // Blocked accounts.
        #expect(pick(day("2026-12-15"), .member, .init(seen: ["a", "b"])) == nil)
    }

    @Test func listDotAndAudience() {
        let now = day("2026-12-15")
        #expect(WhatsNew.listed(now, entries: sample, calendar: utc).map(\.id) == ["b", "a", "c"])
        #expect(WhatsNew.hasDot(.init(), now: now, entries: sample, calendar: utc))
        #expect(!WhatsNew.hasDot(.init(opened: "b"), now: now, entries: sample, calendar: utc))
        #expect(WhatsNew.localDay(day("2026-12-05", 23), calendar: utc) == "2026-12-05")
        #expect(WhatsNew.audience(status: nil) == .signedOut)
        #expect(WhatsNew.audience(status: "pending") == .pending)
        #expect(WhatsNew.audience(status: "approved") == .member)
        #expect(WhatsNew.audience(status: "disabled") == nil)
    }

    @Test func storedAsTheWebAppStoresItAndMerged() throws {
        #expect(WhatsNew.parse(nil) == .init())
        #expect(WhatsNew.parse(Data("not json".utf8)) == .init())
        #expect(WhatsNew.parse(Data(#"{"seen":["a",3,"b"],"muted":true,"opened":"a"}"#.utf8)) == .init(seen: ["a", "b"], muted: true, opened: "a"))
        let saved = try JSONEncoder().encode(WhatsNew.State(seen: ["x"], muted: false, opened: nil))
        #expect(WhatsNew.parse(saved) == .init(seen: ["x"]))
        #expect(WhatsNew.merge(.init(seen: ["a"], opened: "a"), remoteSeen: ["b", "a"], remoteMuted: true)
                == .init(seen: ["a", "b"], muted: true, opened: "a"))
    }

    @Test func theServiceMarksSeenOncePerLaunch() throws {
        let defaults = try #require(UserDefaults(suiteName: "whatsnew-test-\(UUID().uuidString)"))
        let service = WhatsNewService(defaults: defaults, account: Account(loadFromKeychain: false))
        let first = try #require(service.pick(audience: .signedOut, now: day("2026-12-21")))
        service.markSeen(first.id)
        #expect(service.pick(audience: .signedOut, now: day("2026-12-21")) == nil) // One strip per launch.
        let again = WhatsNewService(defaults: defaults, account: Account(loadFromKeychain: false))
        #expect(again.state.seen == [first.id])
        #expect(again.pick(audience: .signedOut, now: day("2026-12-21")) == nil) // Seen stays seen.
        again.setMuted(true)
        #expect(WhatsNewService(defaults: defaults, account: Account(loadFromKeychain: false)).state.muted)
    }

    /// The iPhone's own list (Sabih, Dec 20): ids apart from the web app's, valid for the account's store, newest first,
    /// and every strip has cards.
    @Test func theIPhonesList() {
        let ids = WhatsNew.entries.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { $0.hasPrefix("ios-") && $0.range(of: #"^[a-z0-9][a-z0-9-]{0,39}$"#, options: .regularExpression) != nil })
        #expect(WhatsNew.entries.map(\.from) == WhatsNew.entries.map(\.from).sorted(by: >))
        for e in WhatsNew.entries {
            for (audience, _) in e.strip { #expect(!(e.cards[audience] ?? []).isEmpty, "\(e.id)") }
        }
    }
}
