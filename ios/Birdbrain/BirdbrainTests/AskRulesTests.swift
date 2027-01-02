import Foundation
import SwiftData
import Testing
@testable import Birdbrain

/// The Ask rules (DECISIONS.md #229) and blocking (#230) against the fake server.
extension ServerTests {
@MainActor
@Suite(.serialized)
struct AskRulesTests {
    private let user = #"{"id":"u-test","email":"a@b.c","name":"Sam","status":"approved","role":"member"}"#
    private let answer = #"{"answer":"Seeds.","source":{"title":"Redpoll","url":"https://en.wikipedia.org/wiki/Redpoll"},"left":2}"#

    private func withMember(_ body: (Account) async throws -> Void) async throws {
        _ = FakeServer.installed
        FakeServer.replies = ["/v1/auth/login": (200, #"{"token":"t1","expiresAt":null,"user":\#(user)}"#)]
        let a = Account(loadFromKeychain: false)
        _ = try await a.signIn(email: "a@b.c", password: "pw-123456")
        FakeServer.sent = []
        try await body(a)
    }

    @Test func permissionIsPerAccountAndPerCompanyAndCanBeTakenBack() throws {
        let d = try #require(UserDefaults(suiteName: "ask-test-\(UUID())"))
        let two = ["Anthropic Claude", "Google Gemini"]
        #expect(AskRules.needsConsent("a", services: two, defaults: d))
        AskRules.give("a", services: two, defaults: d)
        #expect(!AskRules.needsConsent("a", services: two, defaults: d) && !AskRules.needsConsent("a", services: nil, defaults: d))
        #expect(AskRules.needsConsent("b", services: two, defaults: d) && AskRules.needsConsent("a", services: two + ["Ollama Cloud"], defaults: d))
        AskRules.withdraw("a", defaults: d)
        #expect(AskRules.needsConsent("a", services: two, defaults: d))
        d.set(two, forKey: "birdbrain.ask-consent.v1:a") // a yes from before the age was asked (#246)
        #expect(AskRules.needsConsent("a", services: two, defaults: d))
        #expect(AskRules.consentLines(two).contains("Asking is for people 18 and over.") && AskRules.allow == "I’m 18 or over. Allow")
        #expect(AskRules.consentLines(two)[0] == "Your question is answered by an AI company: Anthropic Claude, or Google Gemini as backup.")
    }

    /// The count before the first question is the server's (#248); nil when it can't say, as an older server.
    @Test func questionsLeftComesFromTheServer() async throws {
        try await withMember { a in
            FakeServer.replies["/v1/ask/left"] = (200, #"{"left":2}"#)
            #expect(await a.questionsLeft() == 2)
            FakeServer.replies["/v1/ask/left"] = (404, #"{"error":"not_found"}"#)
            #expect(await a.questionsLeft() == nil)
        }
        #expect(AskRules.leftText(2) == "2 questions left today." && AskRules.leftText(0)?.hasPrefix("No questions left today") == true)
    }

    /// Questions and answers stay on the phone, per account and per bird, in the order asked (#248).
    @Test func pastQuestionsAreKeptPerAccount() throws {
        let folder = URL.temporaryDirectory.appending(path: "ask-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = try JSONDecoder().decode(API.Answer.self, from: Data(answer.utf8))
        let robin = Species(index: 1, scientific: "Turdus migratorius", common: "American Robin"), jay = Species(index: 2, scientific: "Cyanocitta cristata", common: "Blue Jay")
        let now = Date(timeIntervalSince1970: 1_798_800_000)
        let h = AskHistory(folder: folder)
        h.add(robin, question: "Nobody is signed in", answer: a, now: now)
        #expect(h.entries.isEmpty)
        h.open("u1")
        for (bird, q) in [(robin, "First?"), (jay, "Jay?"), (robin, "Second?")] { h.add(bird, question: q, answer: a, now: now) }

        let again = AskHistory(folder: folder) // the app opened anew
        again.open("u1")
        #expect(again.about(robin).map(\.question) == ["First?", "Second?"] && again.about(jay).first?.answer.answer == "Seeds.")
        #expect(again.leftToday(now: now.addingTimeInterval(60)) == 2 && again.leftToday(now: now.addingTimeInterval(86_400)) == nil)
        again.open("u2")
        #expect(again.entries.isEmpty)
        again.open("u1")
        again.clear()
        #expect(again.entries.isEmpty)
        let after = AskHistory(folder: folder)
        after.open("u1")
        #expect(after.entries.isEmpty)
    }

    @Test func settingsRowsSayWhatIsSet() {
        #expect(SettingsText.alerts(vibrate: true, sound: true) == "Vibrate, sound" && SettingsText.alerts(vibrate: false, sound: false) == "Off")
        #expect(SettingsText.percent(0.6) == "60%" && SettingsText.percent(0.05) == "5%")
    }

    /// eBird is off until the server says it is on, and without it no position is sent (#237).
    @Test func ebirdFollowsTheServer() async throws {
        let d = try #require(UserDefaults(suiteName: "ebird-test-\(UUID())"))
        #expect(!EbirdSwitch.isOn(d) && EbirdSwitch.isDue(d))
        EbirdSwitch.store(true, defaults: d)
        #expect(EbirdSwitch.isOn(d) && !EbirdSwitch.isDue(d) && EbirdSwitch.isDue(d, now: .now.addingTimeInterval(90_000)))
        EbirdSwitch.store(nil, defaults: d) // an older server that does not say
        #expect(!EbirdSwitch.isOn(d))
        let q = "Is it common near me?"
        #expect(AskRegion.shape(species: "Turdus merula", question: q, latitude: 41.67, longitude: -93.7, nearby: false).near == nil)
        #expect(AskRegion.shape(species: "Turdus merula", question: q, latitude: 41.67, longitude: -93.7).near != nil)
        #expect(AskRules.sentNote(question: q, position: (41.67, -93.7), nearby: false) == "Sends: species, question, region Iowa (US-IA). Nothing else.")
        #expect(!EbirdSwitch.sources(false).contains("eBird"))
    }

    @Test func words() {
        #expect([nil, 19, 2, 1, 0].map(AskRules.leftText) == [nil, nil, "2 questions left today.", "1 question left today.", "No questions left today. Come back tomorrow."])
        #expect(API.Failure(status: 403, code: "not_your_bird").errorDescription == "You can ask only about birds you’ve found.")
    }

    @Test func onlyBirdsFoundUnderEitherName() async throws {
        let store = try SightingStore.inMemory()
        let friends = FriendsModel(account: Account(loadFromKeychain: false))
        let redpoll = Species(index: 0, scientific: "Acanthis flammea", common: "Redpoll")
        let old = Species(index: 0, scientific: "Acanthis cabaret", common: "Lesser Redpoll")
        #expect(!AskRules.hasFound(redpoll, friends: friends, context: store.context))
        try store.saveLive([.init(species: redpoll, confidence: 0.9)], time: .now, position: nil, sessionId: "a", model: "v3.0")
        #expect(AskRules.hasFound(redpoll, friends: friends, context: store.context) && AskRules.hasFound(old, friends: friends, context: store.context))
    }

    @Test func aBirdFoundAMomentAgoSendsTheListAndAsksOnceMore() async throws {
        try await withMember { a in
            let store = try SightingStore.inMemory()
            let friends = FriendsModel(account: a)
            FakeServer.replies["/v1/ask"] = (403, #"{"error":"not_your_bird"}"#)
            FakeServer.replies["/v1/me/birds/sync"] = (200, #"{"sharing":false,"species":[],"devices":[]}"#)
            let request = AskRegion.shape(species: "Acanthis flammea", question: "What does it eat?", latitude: nil, longitude: nil)
            await #expect(throws: API.Failure(status: 403, code: "not_your_bird")) {
                _ = try await AskRules.send(request, account: a, friends: friends, context: store.context)
            }
            #expect(FakeServer.sent.map(\.path) == ["/v1/ask", "/v1/me/birds/sync", "/v1/ask"])
            FakeServer.replies["/v1/ask"] = (200, answer)
            #expect(try await AskRules.send(request, account: a, friends: friends, context: store.context).left == 2)
        }
    }

    @Test func blockingAndReporting() async throws {
        try await withMember { a in
            let model = FriendsModel(account: a)
            FakeServer.replies["/v1/friends"] = (200, #"{"friends":[],"invites":[],"blocked":[{"id":"f2","name":"Alex"}]}"#)
            FakeServer.replies["/v1/me/birds"] = (200, #"{"sharing":false,"species":[],"devices":[]}"#)
            FakeServer.replies["/v1/blocks"] = (200, #"{"ok":true}"#)
            await model.block(.friend, id: "f2", name: "Alex", report: .unwanted)
            #expect(FakeServer.sent.first?.path == "/v1/blocks" && FakeServer.sent.first?.body as? [String: String] == ["kind": "friend", "id": "f2", "report": "unwanted"])
            #expect(model.message == "Alex is blocked, and your report was sent." && model.blocked.map(\.name) == ["Alex"] && model.error == nil)
            // The report's mail failed: still blocked, and said so.
            FakeServer.replies["/v1/blocks"] = (502, #"{"error":"report_not_sent"}"#)
            await model.block(.invite, id: "i1", name: "Kim", report: .name)
            #expect(model.error?.hasPrefix("They are blocked, but your report didn’t send.") == true)
            FakeServer.replies["/v1/blocks/f2/remove"] = (200, #"{"ok":true}"#)
            FakeServer.replies["/v1/friends"] = (200, #"{"friends":[],"invites":[]}"#) // an older server names nobody
            await model.unblock(.init(id: "f2", name: "Alex"))
            #expect(model.blocked.isEmpty)
        }
    }
}
}
