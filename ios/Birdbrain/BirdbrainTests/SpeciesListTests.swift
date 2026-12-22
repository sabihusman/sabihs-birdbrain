import Foundation
import Testing
@testable import Birdbrain

/// The Species list (#186) against the web app's own output: its search and list rules on V3.0's labels
/// (`species-list.json`), and the local list for Ithaca from its own V3Runner (`web-v3-local.json`).
@Suite(.serialized)
struct SpeciesListTests {
    struct Web: Decodable {
        struct Search: Decodable { let q: String; let names: [String] }
        struct Case: Decodable {
            let name, all: String
            let showAll, spottedOnly, friendsOnly, localKnown, friendsAvailable: Bool
            let friendCount, count: Int
            let first: [String]
            let line: String
            let note: String?
            let noteKind, spottedCount, friendsCount: String
            let friendsOnlyOut: Bool
        }
        let spotted: [String]
        let friends: [String]
        let searches: [Search]
        let cases: [Case]
    }
    struct Local: Decodable { let lat: Double; let lon: Double; let threshold: Float; let local: [Int] }

    private func json<T: Decodable>(_ name: String) throws -> T {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: name, withExtension: "json"))
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    @Test func searchMatchesTheWebApp() throws {
        let c = try #require(BirdNETV3Tests.classifier, "run ios/scripts/fetch-models.sh first")
        let web: Web = try json("species-list")
        let birds = c.species.filter(\.isBird)
        for s in web.searches {
            #expect(SpeciesList.search(birds, query: s.q, limit: 25).map(\.scientific) == s.names, "“\(s.q)”")
        }
    }

    @Test func listRulesMatchTheWebApp() throws {
        let c = try #require(BirdNETV3Tests.classifier)
        let web: Web = try json("species-list")
        let local: Local = try json("web-v3-local")
        for w in web.cases {
            let sc = SpeciesList.scope(.init(
                all: w.all == "birds" ? c.species.filter(\.isBird) : c.species,
                local: w.localKnown ? Set(local.local) : nil,
                localNote: w.localKnown ? nil : "All species: no location (denied).",
                showAll: w.showAll, spotted: Set(web.spotted), spottedOnly: w.spottedOnly,
                friendSpecies: w.friendsAvailable ? Set(web.friends) : [], friendsAvailable: w.friendsAvailable,
                friendsOnly: w.friendsOnly, friendCount: w.friendCount))
            #expect(sc.shown.count == w.count, "\(w.name)")
            #expect(sc.shown.prefix(5).map(\.scientific) == w.first, "\(w.name)")
            #expect(sc.line == w.line, "\(w.name)")
            #expect(sc.note == w.note, "\(w.name)")
            #expect(sc.noteIsInfo == (w.noteKind == "info"), "\(w.name)")
            #expect(sc.spottedCount == w.spottedCount && sc.friendsCount == w.friendsCount, "\(w.name)")
            #expect(sc.friendsOnly == w.friendsOnlyOut, "\(w.name)")
        }
    }

    @Test func localListMatchesTheWebApp() throws {
        let c = try #require(BirdNETV3Tests.classifier)
        let web: Local = try json("web-v3-local")
        let weeks = try (1...48).map { try c.locationConfidences(latitude: web.lat, longitude: web.lon, week: $0) }
        let ours = SpeciesList.localIndices(SpeciesList.maxOverWeeks(weeks), threshold: web.threshold)
        let theirs = Set(web.local)
        let differ = ours.symmetricDifference(theirs)
        print("Local list at Ithaca: \(ours.count) classes, web \(theirs.count); \(differ.count) differ")
        // Native ONNX Runtime and ONNX Runtime Web agree to ~1e-5; a class exactly at 0.03 could fall either side.
        #expect(differ.count <= 2, "\(differ.sorted().map { c.species[$0].common })")
    }

    @Test func distanceAndMaxima() {
        #expect(abs(LocalSpecies.km(42.44, -76.5, 42.44, -76.5)) < 1e-9)
        #expect(abs(LocalSpecies.km(0, 0, 0, 1) - 111.19) < 0.01)
        #expect(SpeciesList.maxOverWeeks([[0.1, 0.5], [0.3, 0.2]]) == [0.3, 0.5])
        #expect(SpeciesList.localIndices([0.02, 0.03, 0.5]) == [1, 2])
        #expect(SpeciesList.normalize("Swainson’s Thrush é") == "swainsons thrush e")
    }
}
