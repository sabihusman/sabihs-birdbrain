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

    @Test func heldText() {
        #expect(LocationBanner.heldText(1) == "1 bird not usual here" && LocationBanner.heldText(3) == "3 birds not usual here")
    }
}

/// Birds the location model does not expect are held back, not lost (the web app's #93).
@Suite(.serialized)
struct NotUsualHereTests {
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
}
