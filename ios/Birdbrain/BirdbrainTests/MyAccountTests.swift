import Foundation
import Testing
@testable import Birdbrain

/// Answers for bird-brain.duckdns.org inside the tests, so they never reach the real server; records what was sent.
final class FakeServer: URLProtocol, @unchecked Sendable {
    /// Registered once and never removed: while tests run, nothing can reach the real server (an earlier version
    /// unregistered it per test, and a parallel suite then let one request through; #163).
    static let installed: Bool = { URLProtocol.registerClass(FakeServer.self); return true }()

    nonisolated(unsafe) static var replies: [String: (Int, String)] = [:]
    nonisolated(unsafe) static var sent: [(path: String, body: [String: Any], auth: String?)] = []

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "bird-brain.duckdns.org" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        var data = request.httpBody
        if data == nil, let stream = request.httpBodyStream {
            stream.open(); var buf = [UInt8](repeating: 0, count: 65_536); let n = stream.read(&buf, maxLength: buf.count); stream.close()
            data = Data(buf.prefix(max(0, n)))
        }
        let body = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        Self.sent.append((path, body, request.value(forHTTPHeaderField: "Authorization")))
        let (status, json) = Self.replies[path] ?? (404, #"{"error":"not_found"}"#)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Every test that talks to "the server", one at a time, so they never share FakeServer's replies.
@Suite(.serialized) struct ServerTests {}

/// My account against the fake server (DECISIONS.md #161).
extension ServerTests {
@MainActor
@Suite(.serialized)
struct MyAccountTests {
    private let user = #"{"id":"u1","email":"a@b.c","name":"Old","status":"approved","role":"member"}"#

    private func signedIn() async throws -> Account {
        FakeServer.replies = ["/v1/auth/login": (200, #"{"token":"t1","expiresAt":null,"user":\#(user)}"#)]
        FakeServer.sent = []
        let a = Account(loadFromKeychain: false)
        #expect(try await a.signIn(email: "a@b.c", password: "pw-123456") == .signedIn)
        return a
    }

    private func withFakeServer(_ body: () async throws -> Void) async throws {
        _ = FakeServer.installed
        let before = SessionKeychain.load()
        defer { SessionKeychain.save(before) }
        try await body()
    }

    @Test func nameAndPassword() async throws {
        try await withFakeServer {
            let a = try await signedIn()
            FakeServer.replies["/v1/me/name"] = (200, #"{"ok":true,"user":{"id":"u1","email":"a@b.c","name":"Sabih","status":"approved","role":"member"}}"#)
            try await a.setName("  Sabih ")
            #expect(a.user?.name == "Sabih" && a.session?.token == "t1")
            #expect(FakeServer.sent.last?.body["name"] as? String == "Sabih" && FakeServer.sent.last?.auth == "Bearer t1")

            FakeServer.replies["/v1/me/password"] = (200, #"{"token":"t2","expiresAt":null,"user":\#(user)}"#)
            try await a.changePassword(current: "pw-123456", new: "new-pw-789")
            #expect(a.session?.token == "t2") // the server's new token replaces the old one
            #expect(FakeServer.sent.last?.body["newPassword"] as? String == "new-pw-789")

            FakeServer.replies["/v1/me/password"] = (400, #"{"error":"wrong_current_password"}"#)
            await #expect(throws: API.Failure.self) { try await a.changePassword(current: "x", new: "new-pw-789") }
            #expect(a.session?.token == "t2")
        }
    }

    @Test func deletingTakesTheWordDeleteAndEndsTheSession() async throws {
        try await withFakeServer {
            let a = try await signedIn()
            FakeServer.replies["/v1/me/delete"] = (400, #"{"error":"wrong_password"}"#)
            do {
                try await a.deleteAccount(password: "nope", confirm: "DELETE")
                Issue.record("a refused delete went through")
            } catch let f as API.Failure {
                #expect(f.localizedDescription == "That password is wrong. Your account was not deleted.")
            }
            #expect(a.session != nil) // a refusal keeps the session

            FakeServer.replies["/v1/me/delete"] = (200, #"{"ok":true}"#)
            try await a.deleteAccount(password: "pw-123456", confirm: "DELETE")
            #expect(a.session == nil)
            #expect(FakeServer.sent.last?.path == "/v1/me/delete" && FakeServer.sent.last?.body["confirm"] as? String == "DELETE")
        }
    }
}
}
