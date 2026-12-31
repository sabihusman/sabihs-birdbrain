import Foundation
import Testing
@testable import Birdbrain

/// Accounts (DECISIONS.md #159): the Ask region rules against the web app's own region.ts (ask-region.json), the
/// server's two login answers, the web app's error words, and the Keychain.
struct AccountTests {
    private struct Expected: Decodable {
        struct Shaped: Decodable, Equatable {
            struct Near: Decodable, Equatable { let lat: Double; let lon: Double }
            let species: String, question: String, region: String
            let near: Near?
        }
        let regions: [[Region]]
        let nearby: [[Nearby]]
        let shaped: [Shaped]
        let shapedNoLocation: Shaped
        enum Region: Decodable { case number(Double), code(String)
            init(from d: Decoder) throws { let c = try d.singleValueContainer(); if let n = try? c.decode(Double.self) { self = .number(n) } else { self = .code(try c.decode(String.self)) } }
            var number: Double { if case .number(let n) = self { n } else { .nan } }
            var code: String { if case .code(let s) = self { s } else { "" } }
        }
        enum Nearby: Decodable { case text(String), flag(Bool)
            init(from d: Decoder) throws { let c = try d.singleValueContainer(); if let b = try? c.decode(Bool.self) { self = .flag(b) } else { self = .text(try c.decode(String.self)) } }
        }
    }

    private func expected() throws -> Expected {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "ask-region", withExtension: "json"))
        return try JSONDecoder().decode(Expected.self, from: Data(contentsOf: url))
    }

    @Test func regionsAsTheWebApp() throws {
        let e = try expected()
        #expect(e.regions.count == 632)
        for r in e.regions {
            #expect(AskRegion.region(latitude: r[0].number, longitude: r[1].number) == r[2].code, "\(r[0].number), \(r[1].number)")
        }
    }

    @Test func nearbyQuestionsAndWhatIsSent() throws {
        let e = try expected()
        for pair in e.nearby {
            guard case .text(let q) = pair[0], case .flag(let near) = pair[1] else { continue }
            #expect(AskRegion.isNearbyQuestion(q) == near, "\(q)")
        }
        for w in e.shaped {
            let ours = AskRegion.shape(species: w.species, question: w.question, latitude: 41.6721, longitude: -93.6983)
            #expect(ours.region == w.region && ours.near?.lat == w.near?.lat && ours.near?.lon == w.near?.lon, "\(w.question)")
        }
        let none = AskRegion.shape(species: "Turdus migratorius", question: "Is it common near me?", latitude: nil, longitude: nil)
        #expect(none.region == e.shapedNoLocation.region && none.near == nil)
        #expect(AskRegion.describe("US-IA") == "Iowa (US-IA)")
    }

    @Test func theServersTwoLoginAnswers() throws {
        let session = #"{"token":"t","expiresAt":"2027-01-19T00:00:00.000Z","user":{"id":"u","email":"a@b.c","name":"A","status":"approved","role":"member"}}"#
        if case .session(let s) = try JSONDecoder().decode(Account.LoginReply.self, from: Data(session.utf8)) {
            #expect(s.user.status == "approved")
        } else { Issue.record("a session was read as a challenge") }
        let challenge = #"{"challenge":"0123456789abcdef0123","expiresInSeconds":600}"#
        if case .challenge(let c) = try JSONDecoder().decode(Account.LoginReply.self, from: Data(challenge.utf8)) {
            #expect(c.expiresInSeconds == 600)
        } else { Issue.record("a challenge was read as a session") }
    }

    @Test func theWebAppsErrorWords() {
        #expect(API.Failure(status: 401, code: "invalid_credentials").localizedDescription == "Email or password is wrong.")
        #expect(API.Failure(status: 0, code: "network").localizedDescription == "Could not reach the server. Check your connection.")
        #expect(API.Failure(status: 429, code: "user_cap").localizedDescription == "You’ve reached today’s limit of questions. Try again tomorrow.")
    }

    @Test func theSessionIsKeptInTheKeychain() {
        let before = SessionKeychain.load()
        defer { SessionKeychain.save(before) }
        let s = API.Session(token: "test-token", expiresAt: nil, user: .init(id: "u", email: "a@b.c", name: "A", status: "pending", role: "member"))
        SessionKeychain.save(s)
        #expect(SessionKeychain.load() == s)
        SessionKeychain.save(nil)
        #expect(SessionKeychain.load() == nil)
    }

    /// "Ask" on a bird's picture (#175): questions to tap, each one a real question the server's checks accept, and a
    /// sample answer that says it is a sample.
    @MainActor @Test func askSheetSuggestionsAndSample() {
        for on in [true, false] {
            let list = AskSheet.suggestions(ebird: on)
            #expect(list.count == 4 && list.allSatisfy { $0.hasSuffix("?") && $0.count >= 3 && $0.count <= 500 })
            #expect(list.contains { AskRegion.isNearbyQuestion($0) } == on)
        }
        let sample = AskSheet.sample(for: Species(index: 0, scientific: "Acanthis flammea", common: "Redpoll"), question: "Hi?")
        #expect(sample.answer.hasPrefix("Sample answer for the mock-up"))
        #expect(sample.sources?.map(\.name) == ["Wikipedia", "eBird", "NatureServe"])
    }
}
