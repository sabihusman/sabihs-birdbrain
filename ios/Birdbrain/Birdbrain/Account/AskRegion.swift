import Foundation

/// What "Ask about this bird" sends instead of a position: a port of the web app's `src/geo/region.ts`
/// (DECISIONS.md #159). A state/province code from five bounding boxes (the Mississippi splits Iowa from Illinois),
/// or "none"; only a question about birds near the asker adds the position, rounded to one decimal (about 10 km).
nonisolated enum AskRegion {
    static let codes = ["US-IA", "US-IL", "US-WA", "CA-AB", "CA-ON"]
    static let names = ["US-IA": "Iowa", "US-IL": "Illinois", "US-WA": "Washington", "CA-AB": "Alberta", "CA-ON": "Ontario"]

    private struct Box { let south, north, west, east: Double }

    private static let boxes: [(code: String, box: Box)] = [
        ("US-IA", Box(south: 40.37, north: 43.5, west: -96.64, east: -90.14)),
        ("US-IL", Box(south: 36.97, north: 42.51, west: -91.51, east: -87.49)),
        ("US-WA", Box(south: 45.54, north: 49.0, west: -124.85, east: -116.92)),
        ("CA-AB", Box(south: 49.0, north: 60.0, west: -120.0, east: -110.0)),
        ("CA-ON", Box(south: 49.0, north: 56.86, west: -95.16, east: -79.0)),
        ("CA-ON", Box(south: 41.68, north: 49.0, west: -84.8, east: -74.32)),
        ("CA-ON", Box(south: 48.3, north: 49.0, west: -91.0, east: -84.8)),
    ]

    private static func inBox(_ lat: Double, _ lon: Double, _ b: Box) -> Bool {
        lat >= b.south && lat <= b.north && lon >= b.west && lon <= b.east
    }

    /// The Mississippi between Dubuque and Keokuk, north to south.
    private static let mississippi: [(lat: Double, lon: Double)] = [
        (42.5, -90.65), (41.84, -90.18), (41.42, -91.03), (40.8, -91.09), (40.39, -91.4),
    ]

    private static func mississippiLon(_ lat: Double) -> Double {
        if lat >= mississippi[0].lat { return mississippi[0].lon }
        for i in 1..<mississippi.count {
            let (lat0, lon0) = mississippi[i - 1], (lat1, lon1) = mississippi[i]
            if lat >= lat1 { return lon0 + (lat0 - lat) / (lat0 - lat1) * (lon1 - lon0) }
        }
        return mississippi[mississippi.count - 1].lon
    }

    /// The region code, or "none" (`regionFor`).
    static func region(latitude lat: Double, longitude lon: Double) -> String {
        guard lat.isFinite, lon.isFinite else { return "none" }
        for (code, box) in boxes where inBox(lat, lon, box) {
            if code == "US-IA" && inBox(lat, lon, boxes[1].box) && lon > mississippiLon(lat) { continue } // east of the river: Illinois
            return code
        }
        return "none"
    }

    /// One decimal, about 10 km (`roundCoordinate`, halves up as `Math.round`).
    static func roundCoordinate(_ x: Double) -> Double { (x * 10 + 0.5).rounded(.down) / 10 }

    private static let nearby = try! NSRegularExpression(
        pattern: #"\b(near(by| me| here| us)?|around here|close (by|to (me|here|us))|in my area|my area|local(ly)?|this county|my county|my (state|province)|around me)\b"#,
        options: .caseInsensitive)

    /// A question about sightings around the asker (`isNearbyQuestion`).
    static func isNearbyQuestion(_ q: String) -> Bool {
        nearby.firstMatch(in: q, range: NSRange(location: 0, length: (q as NSString).length)) != nil
    }

    struct Request: Encodable, Equatable {
        struct Near: Encodable, Equatable { let lat: Double; let lon: Double }
        let species: String
        let question: String
        let region: String
        var near: Near?
    }

    /// Exactly what is sent (`shapeAskRequest`): species, question, region, and only for a nearby question with a
    /// known position, the position rounded to one decimal. Never the raw position.
    static func shape(species: String, question: String, latitude: Double?, longitude: Double?) -> Request {
        guard let lat = latitude, let lon = longitude else { return Request(species: species, question: question, region: "none") }
        var r = Request(species: species, question: question, region: region(latitude: lat, longitude: lon))
        if isNearbyQuestion(question) { r.near = .init(lat: roundCoordinate(lat), lon: roundCoordinate(lon)) }
        return r
    }

    /// "Iowa (US-IA)" or "none (outside Iowa, Illinois, Washington, Alberta and Ontario)" (`describeRegion`).
    static func describe(_ region: String) -> String {
        region == "none" ? "none (outside Iowa, Illinois, Washington, Alberta and Ontario)" : "\(names[region] ?? region) (\(region))"
    }
}
