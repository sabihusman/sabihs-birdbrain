import Foundation
import MapKit
import Testing
@testable import Birdbrain

/// Members' Sighting history (#181): who may open it, when the map starts on heat, and its lines, as the web app's
/// `species-history.ts`, `access.ts` and `describeSighting`.
struct SpeciesHistoryTests {
    @Test func membersOnlyWithTheWebAppsNotes() {
        #expect(History.access(status: nil) == .signedOut)
        #expect(History.access(status: "approved") == .member)
        #expect(History.access(status: "pending") == .pending)
        #expect(History.access(status: "disabled") == .blocked)
        #expect(History.lockedNote(.signedOut) == "Sign in to unlock Sighting history.")
        #expect(History.lockedNote(.pending) == "Sighting history unlocks once your account is approved.")
        #expect(History.lockedNote(.blocked) == "Your account cannot use Sighting history.")
    }

    @Test func mapStartsOnHeatFromTenPlaces() {
        #expect(History.defaultMode(located: 0) == .pins)
        #expect(History.defaultMode(located: 9) == .pins)
        #expect(History.defaultMode(located: 10) == .heat)
        #expect(History.heatWeight(0.05) == 0.2 && History.heatWeight(0.9) == 0.9)
        #expect(History.region([]) == nil)
        let one = try! #require(History.region([(41.6, -93.7)]))
        #expect(one.span.latitudeDelta == 0.014 && one.center.latitude == 41.6)
        let two = try! #require(History.region([(41.0, -93.0), (42.0, -94.0)]))
        #expect(abs(two.span.latitudeDelta - 1.4) < 1e-9 && abs(two.center.longitude + 93.5) < 1e-9)
    }

    @Test func linesReadAsTheWebApps() {
        let t = Date(timeIntervalSince1970: 1_766_000_000)
        #expect(History.summary(count: 0, windows: 0, located: 0, first: nil, last: nil) == "No sightings of this species yet.")
        #expect(History.summary(count: 1, windows: 1, located: 0, first: t, last: t)
                == "1 sighting (1 analysed window), 0 with a position · first \(History.when(t)) · last \(History.when(t))")
        #expect(History.summary(count: 3, windows: 12, located: 2, first: t, last: t + 60).hasPrefix("3 sightings (12 analysed windows), 2 with a position"))
        #expect(History.describe(first: t, last: t, peak: 0.954, hits: 1) == "\(History.when(t)) · peak 95% · 1 window")
        #expect(History.describe(first: t, last: t + 90, peak: 0.6, hits: 4).hasSuffix(" · peak 60% · 4 windows"))
        #expect(History.position(latitude: nil, longitude: 2, accuracy: nil) == "No position recorded")
        #expect(History.position(latitude: 41.60051, longitude: -93.72409, accuracy: 12.4) == "41.6005, -93.7241 · ±12 m")
    }
}
