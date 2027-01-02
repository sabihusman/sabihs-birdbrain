import CoreLocation
import Foundation
import MapKit
import Observation

/// Listen's one status line before listening (DECISIONS.md #108, #184), as the web app's `src/app/status-line.ts`:
///   "Near Johnston · December birds · Only birds it’s fairly sure of"
///   "No location · All year · Only birds it’s fairly sure of" + "Turn on location to filter for your area ›"
/// The iPhone always filters by BirdNET's week, so the month is always named; the month is only the word for it.
/// No number: testers did not know what "60% or more" meant. It is in Settings › Identification (#251).
nonisolated enum StatusLine {
    static let noLocationLink = "Turn on location to filter for your area ›"
    static let sureEnough = "Only birds it’s fairly sure of"

    static func text(hasLocation: Bool, place: String?, now: Date = .now, calendar: Calendar = .current)
        -> (text: String, link: String?) {
        guard hasLocation else { return ("No location · All year · \(sureEnough)", noLocationLink) }
        let month = calendar.monthSymbols[calendar.component(.month, from: now) - 1]
        return ("\(place.map { "Near \($0)" } ?? "Your area") · \(month) birds · \(sureEnough)", nil)
    }

    /// The point the town is looked up for: the position rounded to 2 decimals (about 1 km), so the answer is kept per
    /// square kilometre and the request never carries a precise position (`nearCell`; JavaScript's rounding, and
    /// never "-0.00").
    struct Cell: Equatable, Sendable {
        let key: String
        let latitude: Double
        let longitude: Double
    }

    static func cell(latitude: Double, longitude: Double) -> Cell {
        func r(_ v: Double) -> Double { (v * 100 + 0.5).rounded(.down) / 100 + 0 }
        let lat = r(latitude), lon = r(longitude)
        return Cell(key: String(format: "near:%.2f,%.2f", lat == 0 ? 0 : lat, lon == 0 ? 0 : lon), latitude: lat, longitude: lon)
    }

    /// The town for "Near …" from Apple's answer: its city, else the place's own name without a house number.
    static func town(city: String?, name: String?) -> String? {
        if let city, !city.isEmpty { return city }
        return PlaceNames.label(name: name, city: nil, cityWithContext: nil)?.title
    }
}

/// The town near the phone, for the status line: Apple's reverse geocoding of the ~1 km cell, once per cell, kept on
/// the phone for 180 days (as the web app keeps Nominatim's answer). Asked only while Listen shows the line.
@Observable
final class NearTown {
    static let shared = NearTown()

    private struct Saved: Codable { let name: String; let fetchedAt: Date }

    /// The name for the cell last asked about, nil until known (the line says "Your area").
    private(set) var name: String?
    @ObservationIgnored private var cellKey: String?
    @ObservationIgnored private var saved: [String: Saved]
    @ObservationIgnored private let defaults: UserDefaults
    private static let storeKey = "birdbrain.nearTown.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let all = (defaults.data(forKey: Self.storeKey)).flatMap { try? JSONDecoder().decode([String: Saved].self, from: $0) } ?? [:]
        saved = all.filter { Date.now.timeIntervalSince($0.value.fetchedAt) < PlaceNames.keepFor }
    }

    /// Names the town near `location`: at once from the phone when known, else asks Apple (a failure leaves "Your area").
    func update(for location: CLLocation) async {
        let cell = StatusLine.cell(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        guard cell.key != cellKey else { return }
        cellKey = cell.key
        if let known = saved[cell.key] {
            name = known.name
            return
        }
        name = nil
        guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: cell.latitude, longitude: cell.longitude)),
              let item = try? await request.mapItems.first,
              let town = StatusLine.town(city: item.addressRepresentations?.cityName, name: item.name) else {
            cellKey = nil // try again next time
            return
        }
        guard cellKey == cell.key else { return }
        name = town
        saved[cell.key] = Saved(name: town, fetchedAt: .now)
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.storeKey) }
    }
}
