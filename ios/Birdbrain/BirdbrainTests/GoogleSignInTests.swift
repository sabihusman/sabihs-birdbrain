import CryptoKit
import Foundation
import Testing
@testable import Birdbrain

/// "Continue with Google" (DECISIONS.md #227) against the fake server; Google itself is never reached.
extension ServerTests {
@MainActor
@Suite(.serialized)
struct GoogleSignInTests {
    private let user = #"{"id":"g1","email":"sam@gmail.com","name":"Sam","status":"pending","role":"member"}"#
    private let proof = GoogleSignIn.Proof(code: "c", verifier: "v")

    private func withFakeServer(_ body: () async throws -> Void) async throws {
        _ = FakeServer.installed
        FakeServer.sent = []
        FakeServer.replies = [:]
        try await body()
    }

    @Test func opensOurServerWithTheHashOfASecretThatStaysHere() throws {
        let v = GoogleSignIn.newVerifier()
        #expect(v.wholeMatch(of: /[A-Za-z0-9_-]{43}/) != nil && v != GoogleSignIn.newVerifier())
        // RFC 7636's own example pair.
        let url = GoogleSignIn.startURL(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(url.absoluteString == "https://bird-brain.duckdns.org/v1/auth/google/start?app=iphone&challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func readsWhatCameBack() throws {
        #expect(try GoogleSignIn.code(from: URL(string: "birdbrain://google?code=abc_-1")!) == "abc_-1")
        #expect(throws: API.Failure(status: 400, code: "google_email")) { try GoogleSignIn.code(from: URL(string: "birdbrain://google?error=google_email")!) }
        for bad in ["birdbrain://google", "birdbrain://listen?code=a", "birdbrain://google?code="] {
            #expect(throws: API.Failure(status: 400, code: "google_failed")) { try GoogleSignIn.code(from: URL(string: bad)!) }
        }
        #expect(!WidgetLink.isListen(URL(string: "birdbrain://google?code=abc")!))
    }

    @Test func signsInOrAsksTheAdminForTheEmailedCode() async throws {
        try await withFakeServer { () async throws -> Void in
            let a = Account(loadFromKeychain: false)
            FakeServer.replies["/v1/auth/google/finish"] = (200, #"{"token":"t1","expiresAt":null,"user":\#(user)}"#)
            #expect(try await a.finishGoogle(proof) == .signedIn)
            #expect(a.user?.status == "pending" && FakeServer.sent.last?.body as? [String: String] == ["code": "c", "verifier": "v"])
            FakeServer.replies["/v1/auth/google/finish"] = (200, #"{"challenge":"x","expiresInSeconds":600,"email":"boss@gmail.com"}"#)
            #expect(try await Account(loadFromKeychain: false).finishGoogle(proof) == .needsCode(.init(challenge: "x", expiresInSeconds: 600, email: "boss@gmail.com")))
        }
    }

    @Test func theButtonAndTheWaysInFollowTheServer() async throws {
        try await withFakeServer { () async throws -> Void in
            let a = Account(loadFromKeychain: false)
            #expect(await GoogleSignIn.offered() == .init()) // an older server
            #expect(await a.signInWays() == .init(password: true, google: false))
            FakeServer.replies = ["/v1/auth/options": (200, #"{"google":true}"#), "/v1/me/sign-in": (200, #"{"password":false,"google":true}"#)]
            #expect(await GoogleSignIn.offered() == .init(google: true)) // from before Apple
            FakeServer.replies["/v1/auth/options"] = (200, #"{"google":true,"apple":true}"#)
            #expect(await GoogleSignIn.offered() == .init(google: true, apple: true))
            #expect(await a.signInWays() == .init(password: false, google: true))
        }
    }

    @Test func anAccountWithoutAPasswordIsDeletedWithGoogle() async throws {
        try await withFakeServer { () async throws -> Void in
            let a = Account(loadFromKeychain: false)
            FakeServer.replies["/v1/auth/google/finish"] = (200, #"{"token":"t1","expiresAt":null,"user":\#(user)}"#)
            _ = try await a.finishGoogle(proof)
            FakeServer.replies["/v1/me/delete"] = (400, #"{"error":"wrong_google_account"}"#)
            await #expect(throws: API.Failure(status: 400, code: "wrong_google_account")) { try await a.deleteAccount(google: proof, confirm: "DELETE") }
            #expect(a.session != nil)
            FakeServer.replies["/v1/me/delete"] = (200, #"{"ok":true}"#)
            try await a.deleteAccount(google: proof, confirm: "DELETE")
            #expect(a.session == nil && FakeServer.sent.last?.body["google"] as? [String: String] == ["code": "c", "verifier": "v"])
        }
    }

    /// "Sign in with Apple" (#232); Apple's sheet itself is not opened.
    @Test func appleSendsTheCodeTheSecretAndTheNameOnce() async throws {
        // SHA-256 of "abc", from FIPS 180-2.
        #expect(AppleSignIn.hash("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(throws: API.Failure(status: 0, code: "apple_failed")) { try AppleSignIn.result(code: nil, name: nil, nonce: "n") }
        var name = PersonNameComponents()
        #expect(try AppleSignIn.result(code: Data("c".utf8), name: name, nonce: "n").name == nil)
        name.givenName = "Sam"
        let r = try AppleSignIn.result(code: Data("c".utf8), name: name, nonce: "n")
        try await withFakeServer { () async throws -> Void in
            let a = Account(loadFromKeychain: false)
            FakeServer.replies["/v1/auth/apple/finish"] = (200, #"{"token":"t1","expiresAt":null,"user":\#(user)}"#)
            #expect(try await a.finishApple(r) == .signedIn)
            #expect(FakeServer.sent.last?.body as? [String: String] == ["code": "c", "nonce": "n", "name": "Sam"])
            FakeServer.replies["/v1/me/delete"] = (200, #"{"ok":true}"#)
            try await a.deleteAccount(apple: r.proof, confirm: "DELETE")
            #expect(a.session == nil && FakeServer.sent.last?.body["apple"] as? [String: String] == ["code": "c", "nonce": "n"])
        }
    }
}
}
