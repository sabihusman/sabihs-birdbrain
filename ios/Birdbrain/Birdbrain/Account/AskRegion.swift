import Foundation

/// What "Ask about this bird" sends instead of a position: a port of the web app's `src/geo/region.ts`
/// (DECISIONS.md #159). A state/province code from bounding boxes (the Mississippi splits Iowa from Illinois;
/// southern Ontario is an outline along its border, #204), or "none"; only a question about birds near the asker adds the position, rounded to one decimal (about 10 km).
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

    /// Ontario south of 49° (`SOUTHERN_ONTARIO`, the same points).
    private static let southernOntario: [(lat: Double, lon: Double)] = [
        (49.0, -84.8), // Lake Superior, east end of the north-shore box
        (46.6, -84.8), // Whitefish Bay
        (46.5, -84.45),
        (46.506, -84.34), // Sault Ste Marie: Ontario north, Michigan south
        (46.53, -84.13), // north of Sugar Island MI
        (46.25, -84.11), // St Marys River, west of St Joseph Island ON
        (46.08, -83.9),
        (46.1, -83.58), // north of Drummond Island MI
        (45.82, -83.5),
        (45.35, -82.52), // Lake Huron
        (43.6, -82.13),
        (43.0, -82.415), // Port Huron MI / Sarnia ON
        (42.96, -82.42),
        (42.9, -82.46), // St Clair River
        (42.71, -82.483),
        (42.61, -82.515),
        (42.55, -82.58),
        (42.42, -82.78), // Lake St Clair
        (42.35, -82.92),
        (42.333, -82.97), // south of Belle Isle MI
        (42.323, -83.04), // Detroit MI north, Windsor ON south
        (42.3, -83.09),
        (42.24, -83.12), // Detroit River
        (42.1, -83.125),
        (41.96, -83.11),
        (41.68, -82.7), // Lake Erie, south of Pelee Island ON
        (41.68, -82.4),
        (42.2, -81.25),
        (42.55, -79.75),
        (42.82, -78.95),
        (42.905, -78.905), // Buffalo NY / Fort Erie ON
        (42.95, -78.93), // Niagara River, west of Grand Island NY
        (43.06, -79.02),
        (43.09, -79.067), // Niagara Falls
        (43.16, -79.047),
        (43.26, -79.063), // Niagara-on-the-Lake ON / Youngstown NY
        (43.45, -79.2), // Lake Ontario
        (43.63, -78.69),
        (43.63, -76.8),
        (44.1, -76.44), // Wolfe Island ON / Cape Vincent NY
        (44.2, -76.31),
        (44.345, -75.97), // Thousand Islands
        (44.583, -75.665), // Brockville ON / Morristown NY
        (44.703, -75.5), // Prescott ON / Ogdensburg NY
        (44.88, -75.19),
        (45.0, -74.75), // Cornwall ON / Massena NY
        (45.0, -74.6),
        (45.2, -74.32), // Quebec from here north
        (45.57, -74.38),
        (45.63, -74.6), // Ottawa River, Hawkesbury ON
        (45.52, -75.4),
        (45.4265, -75.707), // Ottawa ON / Gatineau QC
        (45.38, -75.85),
        (45.52, -76.2),
        (45.5, -76.45),
        (45.75, -76.75),
        (45.85, -77.12), // Pembroke ON
        (46.2, -77.7),
        (46.32, -78.7), // Mattawa ON
        (46.9, -79.1),
        (47.55, -79.5), // Lake Timiskaming
        (49.0, -79.52),
    ]

    /// Even-odd rule (`inOutline`).
    private static func inOutline(_ lat: Double, _ lon: Double, _ outline: [(lat: Double, lon: Double)]) -> Bool {
        var inside = false
        var b = outline[outline.count - 1]
        for a in outline {
            if (a.lat > lat) != (b.lat > lat), lon > a.lon + (lat - a.lat) / (b.lat - a.lat) * (b.lon - a.lon) { inside.toggle() }
            b = a
        }
        return inside
    }

    /// The region code, or "none" (`regionFor`).
    static func region(latitude lat: Double, longitude lon: Double) -> String {
        guard lat.isFinite, lon.isFinite else { return "none" }
        for (code, box) in boxes where inBox(lat, lon, box) {
            if code == "US-IA" && inBox(lat, lon, boxes[1].box) && lon > mississippiLon(lat) { continue } // east of the river: Illinois
            return code
        }
        return inOutline(lat, lon, southernOntario) ? "CA-ON" : "none"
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
    /// known position, the position rounded to one decimal. Never the raw position. Without eBird (`nearby` false, #237) the
    /// position has no use, so it is not sent.
    static func shape(species: String, question: String, latitude: Double?, longitude: Double?, nearby: Bool = true) -> Request {
        guard let lat = latitude, let lon = longitude else { return Request(species: species, question: question, region: "none") }
        var r = Request(species: species, question: question, region: region(latitude: lat, longitude: lon))
        if nearby, isNearbyQuestion(question) { r.near = .init(lat: roundCoordinate(lat), lon: roundCoordinate(lon)) }
        return r
    }

    /// "Iowa (US-IA)" or "none (outside Iowa, Illinois, Washington, Alberta and Ontario)" (`describeRegion`).
    static func describe(_ region: String) -> String {
        region == "none" ? "none (outside Iowa, Illinois, Washington, Alberta and Ontario)" : "\(names[region] ?? region) (\(region))"
    }
}
