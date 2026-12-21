import CoreLocation
import Foundation
import Testing
@testable import Birdbrain

/// Picking a place by name (#190): what a result is called, the short name "Near …" uses, the two-letter minimum,
/// and that a picked place is the filter's location, kept across launches, and given up for the phone's own.
@Suite(.serialized)
struct PlacePickingTests {
    @Test func namesAndSearch() {
        #expect(PlacePicking.name(title: "Ithaca", cityWithContext: "Ithaca, NY") == "Ithaca, NY")
        #expect(PlacePicking.name(title: "Helsinki", cityWithContext: nil) == "Helsinki")
        #expect(PlacePicking.name(title: " ", cityWithContext: "") == nil)
        #expect(LocationService.PickedPlace(name: "Ithaca, NY", latitude: 42.44, longitude: -76.5).shortName == "Ithaca")
        #expect(LocationService.PickedPlace(name: "Helsinki", latitude: 60.17, longitude: 24.94).shortName == "Helsinki")
        #expect(!PlacePicking.isSearchable(" a "))
        #expect(PlacePicking.isSearchable("Ys"))
        // "Near Ithaca" in the status line, as the web app's `pickedName`.
        #expect(StatusLine.text(hasLocation: true, place: "Ithaca", threshold: 0.6).text.hasPrefix("Near Ithaca · "))
    }

    @Test @MainActor func aPickedPlaceIsTheFiltersLocation() {
        let service = LocationService.shared
        let before = service.picked
        defer { service.pick(before) }
        service.pick(.init(name: "Ithaca, NY", latitude: 42.44, longitude: -76.5))
        #expect(service.filterLocation?.coordinate.latitude == 42.44)
        #expect(service.picked?.name == "Ithaca, NY")
        let stored = UserDefaults.standard.data(forKey: "birdbrain.location.place.v1")
        #expect(stored.flatMap { try? JSONDecoder().decode(LocationService.PickedPlace.self, from: $0) }?.name == "Ithaca, NY")
        service.pick(nil)
        #expect(service.picked == nil && UserDefaults.standard.data(forKey: "birdbrain.location.place.v1") == nil)
        #expect(service.filterLocation == service.location)
    }
}
