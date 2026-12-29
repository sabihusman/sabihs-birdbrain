import Foundation

/// The Americas as an even pattern of dots (DECISIONS.md #218), written by `scripts/export-ios-flyway.mts` from the
/// location model itself. A dot's x (east) and y (north) are kilometres from the centre of a Lambert azimuthal
/// equal-area map, so a dot stands for the same area everywhere.
nonisolated struct FlywayMap: Decodable, Sendable {
    struct Dot: Equatable, Sendable {
        let x: Double, y: Double
        let latitude: Double, longitude: Double
    }

    let dots: [Dot]
    /// Kilometres between neighbours.
    let spacing: Double
    let latitude: Double, longitude: Double
    /// The dots' extent, in kilometres.
    let west: Double, east: Double, south: Double, north: Double

    static let shared: FlywayMap? = Bundle.main.url(forResource: "flyway-americas", withExtension: "json")
        .flatMap { try? JSONDecoder().decode(FlywayMap.self, from: Data(contentsOf: $0)) }

    private enum Key: CodingKey { case latitude, longitude, spacing, dots }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let lat = try c.decode(Double.self, forKey: .latitude), lon = try c.decode(Double.self, forKey: .longitude)
        let xy = try c.decode([[Double]].self, forKey: .dots)
        guard !xy.isEmpty, xy.allSatisfy({ $0.count == 2 }) else {
            throw DecodingError.dataCorruptedError(forKey: .dots, in: c, debugDescription: "a dot is [x, y]")
        }
        latitude = lat; longitude = lon
        spacing = try c.decode(Double.self, forKey: .spacing)
        dots = xy.map { p in
            let place = Self.place(x: p[0], y: p[1], latitude: lat, longitude: lon)
            return Dot(x: p[0], y: p[1], latitude: place.latitude, longitude: place.longitude)
        }
        west = dots.map(\.x).min()!; east = dots.map(\.x).max()!
        south = dots.map(\.y).min()!; north = dots.map(\.y).max()!
    }

    // MARK: The projection

    private static let earth = 6371.0

    static func place(x: Double, y: Double, latitude: Double, longitude: Double) -> (latitude: Double, longitude: Double) {
        let r = hypot(x, y), rad = Double.pi / 180
        guard r > 1e-6 else { return (latitude, longitude) }
        let c = 2 * asin(min(1, r / 2 / earth)), a = latitude * rad
        return (asin(cos(c) * sin(a) + y * sin(c) * cos(a) / r) / rad,
                longitude + atan2(x * sin(c), r * cos(a) * cos(c) - y * sin(a) * sin(c)) / rad)
    }

    func point(latitude lat: Double, longitude lon: Double) -> (x: Double, y: Double) {
        let rad = Double.pi / 180, a = latitude * rad, b = lat * rad, l = (lon - longitude) * rad
        let k = sqrt(2 / max(1e-9, 1 + sin(a) * sin(b) + cos(a) * cos(b) * cos(l))) * Self.earth
        return (k * cos(b) * sin(l), k * (cos(a) * sin(b) - sin(a) * cos(b) * cos(l)))
    }

    /// Whether the map covers a place: some dot is within about two dots of it.
    func covers(latitude lat: Double, longitude lon: Double) -> Bool {
        let p = point(latitude: lat, longitude: lon)
        return dots.contains { hypot($0.x - p.x, $0.y - p.y) < 2 * spacing }
    }

    /// Kilometres between two places.
    static func distance(_ aLat: Double, _ aLon: Double, _ bLat: Double, _ bLon: Double) -> Double {
        let rad = Double.pi / 180
        let h = pow(sin((bLat - aLat) * rad / 2), 2) + cos(aLat * rad) * cos(bLat * rad) * pow(sin((bLon - aLon) * rad / 2), 2)
        return 2 * earth * asin(min(1, sqrt(h)))
    }
}
