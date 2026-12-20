import Foundation

/// Areas of about 1 km across for the Map tab's Places view: a port of the web app's `src/geo/areas.ts` and
/// `formatNear` (DECISIONS.md #73, #155). Leader clustering in time order, oldest sighting first, so areas already on
/// the phone stay put as new sightings arrive: a sighting under 1 km from the nearest centre joins that area (within
/// 500 m it is inside its circle; 500 m–1 km is the edge rule), otherwise it starts a new area centred on itself.
/// Centres never move, so the 1 km circles never overlap.
nonisolated enum Areas {
    /// Radius of the circle drawn round an area's centre.
    static let radius = 500.0
    /// Minimum distance between two centres.
    static let spacing = 1000.0

    struct Point: Sendable, Equatable {
        let id: String
        let scientific: String
        let latitude: Double?
        let longitude: Double?
        let firstTime: Date
        let lastTime: Date
    }

    struct Cell: Sendable, Equatable, Hashable {
        /// "41.673,-93.698": the only thing sent to the place-name look-up, and its cache key.
        let key: String
        let latitude: Double
        let longitude: Double
    }

    struct Area: Sendable, Identifiable {
        /// The centre: the position of the area's oldest sighting. Never sent anywhere.
        let latitude: Double
        let longitude: Double
        let cell: Cell
        /// Newest first.
        let points: [Point]
        /// Scientific names, most sightings first, then the most recent.
        let species: [String]
        var id: String { cell.key }
    }

    /// Rounded to 3 decimals (about 100 m), as JavaScript's `Math.round(v * 1000) / 1000` (halves up, no -0).
    static func roundCell(latitude: Double, longitude: Double) -> Cell {
        func r(_ v: Double) -> Double {
            let x = (v * 1000 + 0.5).rounded(.down) / 1000
            return x == 0 ? 0 : x
        }
        let la = r(latitude), lo = r(longitude)
        return Cell(key: "\(String(format: "%.3f", la)),\(String(format: "%.3f", lo))", latitude: la, longitude: lo)
    }

    static func haversine(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let rad = { (d: Double) in d * .pi / 180 }
        let a = pow(sin(rad(lat2 - lat1) / 2), 2) + cos(rad(lat1)) * cos(rad(lat2)) * pow(sin(rad(lon2 - lon1) / 2), 2)
        return 2 * 6_371_000 * asin(min(1, a.squareRoot()))
    }

    static func speciesOrder(_ points: [Point]) -> [String] {
        var count: [String: (n: Int, last: Date, first: Int)] = [:]
        for (i, p) in points.enumerated() {
            let v = count[p.scientific] ?? (0, .distantPast, i)
            count[p.scientific] = (v.n + 1, max(v.last, p.lastTime), v.first)
        }
        // JavaScript's Map keeps insertion order and its sort is stable: ties keep the first-seen order.
        return count.sorted { a, b in
            a.value.n != b.value.n ? a.value.n > b.value.n
                : a.value.last != b.value.last ? a.value.last > b.value.last
                : a.value.first < b.value.first
        }.map(\.key)
    }

    /// Groups located sightings into areas (`groupIntoAreas`); sightings without a position are left out. Areas are
    /// ordered by number of sightings, then by the most recent one.
    static func group(_ points: [Point]) -> [Area] {
        let ordered = points.enumerated()
            .filter { $0.element.latitude != nil && $0.element.longitude != nil }
            .sorted { $0.element.firstTime != $1.element.firstTime ? $0.element.firstTime < $1.element.firstTime : $0.offset < $1.offset }
            .map(\.element)
        var centres: [(lat: Double, lon: Double, points: [Point])] = []
        for p in ordered {
            let lat = p.latitude!, lon = p.longitude!
            var best: Int?
            var bestD = Double.infinity
            for (i, c) in centres.enumerated() {
                let d = haversine(lat, lon, c.lat, c.lon)
                if d < bestD { best = i; bestD = d }
            }
            if let best, bestD < spacing { centres[best].points.append(p) } else { centres.append((lat, lon, [p])) }
        }
        let areas = centres.map { c -> Area in
            let newestFirst = c.points.enumerated()
                .sorted { $0.element.lastTime != $1.element.lastTime ? $0.element.lastTime > $1.element.lastTime : $0.offset < $1.offset }
                .map(\.element)
            return Area(latitude: c.lat, longitude: c.lon, cell: roundCell(latitude: c.lat, longitude: c.lon),
                        points: newestFirst, species: speciesOrder(c.points))
        }
        return areas.enumerated().sorted { a, b in
            a.element.points.count != b.element.points.count ? a.element.points.count > b.element.points.count
                : a.element.points[0].lastTime != b.element.points[0].lastTime ? a.element.points[0].lastTime > b.element.points[0].lastTime
                : a.offset < b.offset
        }.map(\.element)
    }

    /// "Near 41.672, −93.698" (a real minus sign): the title until a name is known.
    static func formatNear(_ cell: Cell) -> String {
        let f = { (v: Double) in v < 0 ? "−\(String(format: "%.3f", abs(v)))" : String(format: "%.3f", v) }
        return "Near \(f(cell.latitude)), \(f(cell.longitude))"
    }
}
