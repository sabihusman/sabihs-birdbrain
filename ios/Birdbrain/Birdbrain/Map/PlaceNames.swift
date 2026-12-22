import CoreLocation
import Foundation
import MapKit
import Observation

/// Names for the Map tab's places (DECISIONS.md #155): Apple's reverse geocoding of each area's centre rounded to
/// about 100 m (the same rounded point the web app sends to OpenStreetMap's Nominatim, #73), one at a time and only
/// while Places is shown, kept on the phone for 180 days as the web app keeps them.
@Observable
final class PlaceNames {
    struct Name: Codable, Equatable {
        let title: String
        /// Town and region, without repeating the title.
        let line2: String
        let fetchedAt: Date
    }

    static let keepFor: TimeInterval = 180 * 86_400

    private(set) var names: [String: Name] = [:]
    /// Cells with no name at all (open water, say): they keep "Near …".
    private(set) var nameless: Set<String> = []
    @ObservationIgnored private var queue: [Areas.Cell] = []
    @ObservationIgnored private var running = false
    @ObservationIgnored private let defaults: UserDefaults
    private static let storeKey = "birdbrain.placeNames.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storeKey),
           let saved = try? JSONDecoder().decode([String: Name].self, from: data) {
            names = saved.filter { Date.now.timeIntervalSince($0.value.fetchedAt) < Self.keepFor }
        }
    }

    /// Asks for names of the cells that have none yet, one after another; stops at the first failure (offline).
    func lookUp(_ cells: [Areas.Cell]) {
        let wanted = cells.filter { names[$0.key] == nil && !nameless.contains($0.key) && !queue.contains($0) }
        queue.append(contentsOf: wanted)
        guard !running, !queue.isEmpty else { return }
        running = true
        Task { await drain() }
    }

    private func drain() async {
        while !queue.isEmpty {
            let cell = queue.removeFirst()
            let location = CLLocation(latitude: cell.latitude, longitude: cell.longitude)
            guard let request = MKReverseGeocodingRequest(location: location) else { continue }
            do {
                let items = try await request.mapItems
                if let item = items.first, let name = Self.label(item) {
                    names[cell.key] = name
                    save()
                } else {
                    nameless.insert(cell.key)
                }
            } catch {
                queue.removeAll() // offline or refused: try again next time Places is opened
                break
            }
        }
        running = false
    }

    static func label(_ item: MKMapItem) -> Name? {
        label(name: item.name, city: item.addressRepresentations?.cityName,
              cityWithContext: item.addressRepresentations?.cityWithContext)
    }

    /// Title: the place's name without a house number ("6150 Merle Hay Rd" → "Merle Hay Rd", "296–298 Sapsucker
    /// Woods Rd" → "Sapsucker Woods Rd"), or the town when the name is only a postcode ("50109"); second line: the town
    /// with its state or country ("Johnston, IA", "Berlin, Germany") without repeating the title. Seen live on
    /// Dec 19, 2026 (DECISIONS.md #155).
    static func label(name: String?, city: String?, cityWithContext: String?, now: Date = .now) -> Name? {
        let stripped = name.map {
            $0.replacingOccurrences(of: #"^[0-9]+[A-Za-z]?([–/-][0-9]+[A-Za-z]?)?\s+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        let isPostcode = stripped.map { $0.isEmpty || $0.allSatisfy { $0.isNumber || $0 == " " || $0 == "-" } } ?? true
        guard let title = isPostcode ? city : stripped, !title.isEmpty else { return nil }
        var line2 = cityWithContext ?? city ?? ""
        if title == city, let ctx = cityWithContext, ctx.hasPrefix("\(title), ") {
            line2 = String(ctx.dropFirst(title.count + 2)) // "Granger" over "IA", not "Granger, IA"
        }
        if line2 == title { line2 = "" }
        return Name(title: title, line2: line2, fetchedAt: now)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(names) { defaults.set(data, forKey: Self.storeKey) }
    }
}
