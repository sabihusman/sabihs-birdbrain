import Foundation
import Testing
@testable import Birdbrain

/// The Species list's account banner and share switch (#205), as the web app's `share-banner.ts` and `sharingRow`.
struct ShareBirdsTests {
    @Test func bannerOnlySignedOutAndUntilClosed() {
        #expect(ShareBanner.wanted(signedIn: false, stored: ""))
        #expect(!ShareBanner.wanted(signedIn: false, stored: "closed"))
        #expect(!ShareBanner.wanted(signedIn: true, stored: "")) // members, and people waiting for approval
    }

    @Test func wordsAsTheWebApp() throws {
        let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../src/ui/components").standardized
        let banner = try String(contentsOf: src.appendingPathComponent("share-banner.ts"), encoding: .utf8)
        for s in [ShareBanner.key, ShareBanner.closed, ShareBanner.title, ShareBanner.text, ShareBanner.create, ShareBanner.signIn] {
            #expect(banner.contains("'\(s)'"), "\(s)")
        }
        let panel = try String(contentsOf: src.appendingPathComponent("friends-panel.ts"), encoding: .utf8)
        for s in [SharingSwitch.status(true), SharingSwitch.status(false), "Share my species list"] { #expect(panel.contains("'\(s)'"), "\(s)") }
    }
}

extension ServerTests {
@MainActor
@Suite(.serialized)
struct SharingTests {
    @Test func theSwitchFollowsTheServer() async throws {
        _ = FakeServer.installed
        let before = SessionKeychain.load()
        defer { SessionKeychain.save(before) }
        FakeServer.sent = []
        func login(_ status: String) -> (Int, String) {
            (200, #"{"token":"t1","expiresAt":null,"user":{"id":"u1","email":"a@b.c","name":"A","status":"\#(status)","role":"member"}}"#)
        }
        let account = Account(loadFromKeychain: false)
        let model = FriendsModel(account: account)
        // Signed out: nothing is sent.
        #expect(await model.setAccountSharing(true) == nil)
        #expect(FakeServer.sent.isEmpty)

        FakeServer.replies = ["/v1/auth/login": login("approved"),
                              "/v1/me/sharing": (200, #"{"sharing":true,"species":[],"devices":[]}"#)]
        _ = try await account.signIn(email: "a@b.c", password: "pw-123456")
        #expect(await model.setAccountSharing(true) == nil)
        #expect(model.sharingOn)
        #expect(FakeServer.sent.last?.path == "/v1/me/sharing" && FakeServer.sent.last?.body["on"] as? Bool == true)

        // Refused: the reason comes back and the switch stays where the server has it.
        FakeServer.replies["/v1/me/sharing"] = (500, #"{"error":"server_error"}"#)
        #expect(await model.setAccountSharing(false) != nil)
        #expect(model.sharingOn)

        FakeServer.replies["/v1/me/sharing"] = (200, #"{"sharing":false,"species":[],"devices":[]}"#)
        #expect(await model.setAccountSharing(false) == nil)
        #expect(!model.sharingOn)
    }
}
}
