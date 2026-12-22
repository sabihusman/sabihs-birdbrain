import Foundation
import SwiftData
import Testing
@testable import Birdbrain

/// Friends and the bird list against the web app's own sharing.ts and friends.ts (shared-list.json, written in
/// America/Chicago; DECISIONS.md #160).
@MainActor
struct FriendsTests {
    private struct Expected: Decodable {
        struct Sighting: Decodable { let scientific: String; let lastTime: Double }
        let timeZone: String
        let sightings: [Sighting]
        let list: [BirdList.Entry]
        let capped: [BirdList.Entry]
        let friends: [FriendBirds]
        let spotted: [String: [Row]]
        let described: [String]
        struct Row: Decodable { let name: String; let lastSeen: String }
    }

    private func expected() throws -> Expected {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "shared-list", withExtension: "json"))
        return try JSONDecoder().decode(Expected.self, from: Data(contentsOf: url))
    }

    @Test func theSharedListIsTheWebAppsToTheDay() throws {
        let e = try expected()
        let tz = try #require(TimeZone(identifier: e.timeZone))
        let input = e.sightings.map { ($0.scientific, Date(timeIntervalSince1970: $0.lastTime / 1000)) }
        #expect(BirdList.build(input, timeZone: tz) == e.list)
        #expect(BirdList.build(input, cap: 5, timeZone: tz) == e.capped)
    }

    @Test func spottedByAsTheWebApp() throws {
        let e = try expected()
        let ours = BirdList.index(e.friends)
        #expect(Set(ours.keys) == Set(e.spotted.keys))
        for (sci, rows) in e.spotted {
            #expect(ours[sci]?.map(\.name) == rows.map(\.name) && ours[sci]?.map(\.lastSeen) == rows.map(\.lastSeen), "\(sci)")
        }
        #expect(BirdList.describe(ours["Turdus migratorius"] ?? []) == e.described[0])
        #expect(BirdList.describe(ours["Spinus tristis"] ?? []) == e.described[1])
    }

    @Test func thisPhoneHasAStableIdTheServerAccepts() {
        let id = FriendsModel.deviceId
        #expect(id == FriendsModel.deviceId)
        #expect(id.range(of: #"^[A-Za-z0-9-]{8,64}$"#, options: .regularExpression) != nil)
        #expect(FriendsModel.deviceLabel.count <= 40)
    }

    @Test func nothingIsSentWhenNotAMember() async throws {
        let model = FriendsModel(account: Account(loadFromKeychain: false))
        let store = try SightingStore.inMemory()
        await model.sync(context: store.context)
        await model.load()
        #expect(model.birdList == nil && model.lastSync == nil && model.error == nil)
    }
}
