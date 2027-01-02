import Foundation
import Testing
@testable import Birdbrain

/// The admin pages' rules and words, the web app's own test cases (tests/admin-users.test.ts, admin-costs.test.ts,
/// usage-labels.test.ts; DECISIONS.md #163).
struct AdminTests {
    private func user(_ status: String, _ role: String = "member") -> Admin.User {
        .init(id: "u", email: "sam@example.com", name: "Sam", status: status, role: role, emailVerified: true, createdAt: nil)
    }

    @Test func buttonsPerStatusAndNoneOnTheAdmin() {
        #expect(Admin.actions(for: user("pending"), isSelf: false) == [.approve, .reject, .reset, .delete])
        #expect(Admin.actions(for: user("approved"), isSelf: false) == [.disable, .reset, .delete])
        #expect(Admin.actions(for: user("disabled"), isSelf: false) == [.approve, .reset, .delete])
        #expect(Admin.actions(for: user("rejected"), isSelf: false) == [.approve, .reset, .delete])
        #expect(Admin.actions(for: user("approved", "admin"), isSelf: true).isEmpty)
        #expect(Admin.actions(for: user("approved", "admin"), isSelf: false).isEmpty)
    }

    @Test func asksFirstAndReportsInPlainWords() {
        #expect(Admin.confirmText(.reset, email: "sam@example.com") == "Email sam@example.com a reset link? Their password stays until they use it.")
        #expect(Admin.confirmText(.delete, email: "sam@example.com") == "Delete sam@example.com and all their server data? No undo. Type their email to confirm.")
        #expect(Admin.resultText(.reset, email: "sam@example.com", emailed: true) == "Reset link sent to sam@example.com. It works once, for 60 minutes.")
        #expect(Admin.resultText(.reset, email: "sam@example.com", emailed: false) == "The reset link could not be emailed. Nothing was changed. Try again.")
        #expect(Admin.resultText(.delete, email: "sam@example.com", emailed: true).contains("was deleted"))
        #expect(!Admin.deleteConfirmed("", email: "sam@example.com"))
        #expect(!Admin.deleteConfirmed("sam@example", email: "sam@example.com"))
        #expect(!Admin.deleteConfirmed("alex@example.com", email: "sam@example.com"))
        #expect(Admin.deleteConfirmed("  Sam@Example.com ", email: "sam@example.com"))
    }

    @Test func costs() {
        let day = { (d: String, r: Int, p: Int, a: Int, th: Int, c: Int, u: Int, h: Int) in
            Admin.CostDay(day: d, requests: r, promptTokens: p, answerTokens: a, thinkingTokens: th, cachedTokens: 0, costMicros: c, unpricedRequests: u, cacheHits: h)
        }
        let t = Admin.sum([day("2026-10-19", 2, 3000, 200, 100, 4000, 0, 1), day("2026-10-18", 1, 1500, 0, 0, 1500, 1, 0)])
        #expect(t.requests == 3 && t.promptTokens == 4500 && t.costMicros == 5500 && t.unpricedRequests == 1 && t.cacheHits == 1)
        #expect(Admin.usd(5500) == "$0.0055" && Admin.usd(0) == "$0.0000")
        let rows = Admin.providerRows(.init(model: "m", days: [], month: nil, providerOrder: ["ollama", "gemini"],
                                           models: ["ollama": "gemma4:31b", "gemini": "gemini-3.5-flash-lite"],
                                           providers: [.init(provider: "gemini", requests: 2, promptTokens: 3000, answerTokens: 200, fallbacks: 2)], estimates: nil))
        #expect(rows == [
            .init(provider: "ollama", model: "gemma4:31b", requests: 0, fallbacks: 0, promptTokens: 0, answerTokens: 0, cost: "plan"),
            .init(provider: "gemini", model: "gemini-3.5-flash-lite", requests: 2, fallbacks: 2, promptTokens: 3000, answerTokens: 200, cost: "below"),
        ])
        let claude = Admin.providerRows(.init(model: "m", days: [], month: nil, providerOrder: ["anthropic", "gemini"], models: ["anthropic": "claude-model"],
                                             providers: [.init(provider: "anthropic", requests: 3, promptTokens: 6000, answerTokens: 1500, fallbacks: 0)],
                                             estimates: ["anthropic": 27000]))
        #expect(claude[0].cost == "$0.0270" && claude[0].model == "claude-model")
    }

    @Test func usageLabels() {
        #expect(Admin.screenLabel("species-detail") == "Species" && Admin.screenLabel("recording") == "Recordings" && Admin.screenLabel("nope") == "Other")
        #expect(Admin.deviceLabel("iOS|Safari|Mobile") == "iPhone Safari")
        #expect(Admin.deviceLabel("iOS|Safari|Tablet") == "iPad Safari")
        #expect(Admin.deviceLabel("Android|Chrome|Mobile") == "Android Chrome")
        #expect(Admin.deviceLabel("macOS|Firefox|Desktop") == "Desktop")
        #expect(Admin.deviceLabel("||") == "Other")
        for (tz, label) in [("America/Chicago", "US Central"), ("America/Indiana/Indianapolis", "US Eastern"), ("America/Indiana/Knox", "US Central"),
                            ("America/Phoenix", "US Mountain"), ("America/Toronto", "Canada Eastern"), ("America/Halifax", "Canada Atlantic"),
                            ("Europe/Zurich", "Other"), ("", "Other")] {
            #expect(Admin.timeZoneLabel(tz) == label, "\(tz)")
        }
        let rows = [("America/Chicago", 50), ("America/Menominee", 5), ("America/New_York", 40), ("Europe/Zurich", 3)].map { Admin.Count(value: $0.0, count: $0.1) }
        #expect(Admin.group(rows, label: Admin.timeZoneLabel) == [.init(label: "US Central", count: 55), .init(label: "US Eastern", count: 40), .init(label: "Other", count: 3)])
        let many = ["a", "b", "c", "d"].enumerated().map { Admin.Count(value: $0.element, count: 10 - $0.offset) }
        #expect(Admin.group(many, label: { $0.uppercased() }, max: 3) == [.init(label: "A", count: 10), .init(label: "B", count: 9), .init(label: "Other", count: 15)])
        #expect(Admin.layoutLabel("dock") == "Dock" && Admin.backendLabel("webgl") == "WebGL (fast)" && Admin.micLabel("denied") == "Microphone blocked")
        #expect(Admin.shortDuration(250) == "4m 10s" && Admin.shortDuration(42.4) == "42s" && Admin.shortDuration(3700) == "1h 1m" && Admin.shortDuration(nil) == "–")
        let now = WebImport.date("2026-11-10T18:12:00Z")!
        #expect(Admin.updatedText("2026-11-10T18:00:00Z", now: now, stale: false) == "Updated 12 min ago (every 15 min).")
        #expect(Admin.updatedText("2026-11-10T18:11:50Z", now: now, stale: false) == "Updated just now (every 15 min).")
        #expect(Admin.updatedText("2026-11-10T16:00:00Z", now: now, stale: true) == "PostHog didn’t answer; showing the numbers from 2 h ago.")
    }
}

/// The user actions go to the right admin endpoints with the token (FakeServer, never the real server).
extension ServerTests {
@MainActor
@Suite(.serialized)
struct AdminCallTests {
    @Test func resetAndDeleteHitTheAdminEndpoints() async throws {
        _ = FakeServer.installed
        FakeServer.sent = []
        FakeServer.replies = ["/v1/admin/users/u9/reset-password": (200, #"{"ok":true,"emailed":true}"#),
                              "/v1/admin/users/u9/delete": (200, #"{"ok":true,"emailed":false}"#),
                              "/v1/admin/usage": (200, #"{"configured":false}"#)]
        struct Empty: Encodable {}
        // The app itself runs beside the tests and may send its bird list meanwhile: only the admin calls count.
        var sent: [(path: String, body: [String: Any], auth: String?)] { FakeServer.sent.filter { $0.path.hasPrefix("/v1/admin/") } }
        struct Confirm: Encodable { let confirm: String }
        let r1: Admin.ActionReply = try await API.call("/v1/admin/users/u9/\(Admin.Action.reset.path)", body: Empty(), token: "tok")
        let r2: Admin.ActionReply = try await API.call("/v1/admin/users/u9/delete", body: Confirm(confirm: "sam@example.com"), token: "tok")
        #expect(r1.emailed == true && r2.emailed == false)
        #expect(sent.map(\.path) == ["/v1/admin/users/u9/reset-password", "/v1/admin/users/u9/delete"])
        #expect(sent.allSatisfy { $0.auth == "Bearer tok" } && sent[1].body["confirm"] as? String == "sam@example.com")
        // A query stays a query.
        struct NotConfigured: Decodable { let configured: Bool }
        let u: NotConfigured = try await API.call("/v1/admin/usage?range=7d", token: "tok")
        #expect(!u.configured && sent.last?.path == "/v1/admin/usage")
    }
}
}
