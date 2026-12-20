import Foundation
import Testing
@testable import Birdbrain

/// The location line's words, as the web app's locationBanner and notUsualToggleText (src/species/sound-only.ts).
struct LocationBannerTests {
    @Test func saysWhatTheFilterIsDoing() {
        #expect(LocationBanner(hasLocation: true, locating: false, heldBack: 0, open: false)
            == LocationBanner(hasLocation: true, locating: true, heldBack: 0, open: true))
        let filtering = LocationBanner(hasLocation: true, locating: false, heldBack: 0, open: false)
        #expect(filtering.kind == .filter)
        #expect(filtering.text == "Birds not usual here are held back")
        #expect(filtering.count == nil)

        let held = LocationBanner(hasLocation: true, locating: false, heldBack: 2, open: false)
        #expect(held.kind == .held && held.text == "Not usual here:" && held.count == "2 · show")
        #expect(LocationBanner(hasLocation: true, locating: false, heldBack: 2, open: true).count == "2 · hide")

        let locating = LocationBanner(hasLocation: false, locating: true, heldBack: 3, open: false)
        #expect(locating.kind == .locating && locating.text == "Finding your location…" && locating.count == nil)

        let none = LocationBanner(hasLocation: false, locating: false, heldBack: 0, open: false)
        #expect(none.kind == .none && none.text == "No location: every species can show")
    }

    @Test func toggleText() {
        #expect(LocationBanner.toggleText(count: 1, open: false) == "1 bird not usual here · show")
        #expect(LocationBanner.toggleText(count: 3, open: false) == "3 birds not usual here · show")
        #expect(LocationBanner.toggleText(count: 3, open: true) == "Hide birds not usual here")
    }
}

/// Birds the location model does not expect are held back, not lost (the web app's #93).
@Suite(.serialized)
struct NotUsualHereTests {
    /// Its own instance: a classifier is used from one thread at a time, and other suites run alongside.
    static let classifier: BirdNETClassifier? = try? BirdNETClassifier()

    @Test func strongMatchesOutOfRangeAreHeldBackNotDropped() {
        let species = [
            Species(index: 0, scientific: "Turdus merula", common: "Eurasian Blackbird"),
            Species(index: 1, scientific: "Turdus migratorius", common: "American Robin"),
        ]
        // In Ithaca: the robin is expected, the blackbird is not.
        let ranked = Detections.ranked([0.9, 0.8], species: species, location: [0.001, 0.95])
        let shown = Detections.selected(ranked)
        let held = Detections.selected(ranked, applyLocation: false).filter { !$0.inRange }
        #expect(shown.map(\.species.common) == ["American Robin"])
        #expect(held.map(\.species.common) == ["Eurasian Blackbird"])
    }

    /// The whole path: the sample clip through the audio model, filtered for a place and week, gives the same birds
    /// shown and held back as the web app's scores do (web-sample-scores.tsv, web-geo-scores.tsv).
    @Test(arguments: [
        // Berlin in October: the web app keeps Common Redpoll (location 0.046) and holds back Lesser Redpoll (0.021).
        (52.5, 13.4, 42, ["Common Redpoll"], ["Lesser Redpoll"]),
        // Ithaca in May: neither redpoll is expected.
        (42.44, -76.5, 20, [], ["Lesser Redpoll", "Common Redpoll"]),
        // Ithaca all year: Common Redpoll winters there (0.17).
        (42.44, -76.5, -1, ["Common Redpoll"], ["Lesser Redpoll"]),
    ])
    func sampleClipFilteredLikeTheWebApp(lat: Double, lon: Double, week: Int, shown: [String], held: [String]) throws {
        let c = try #require(Self.classifier)
        let window = try BirdNETClassifierTests().sampleWindow()
        let ranked = Detections.ranked(try c.confidences(for: window), species: c.species,
                                       location: try c.locationConfidences(latitude: lat, longitude: lon, week: week))
        #expect(Detections.selected(ranked).map(\.species.common) == shown)
        #expect(Detections.selected(ranked, applyLocation: false).filter { !$0.inRange }.map(\.species.common) == held)

        // And the web app's own scores give the same split.
        let webAudio = try Fixture.rows("web-sample-scores").map { Float($0[1])! }
        let webRow = try #require(try Fixture.rows("web-geo-scores").first {
            Double($0[0]) == lat && Double($0[1]) == lon && Int($0[2]) == week })
        let webRanked = Detections.ranked(webAudio, species: c.species,
                                          location: webRow[3].split(separator: ",").map { Float($0)! })
        #expect(Detections.selected(webRanked).map(\.species.common) == shown)
    }
}
