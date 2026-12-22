import Foundation

/// Reading the web app's sighting exports (Settings › Export › "Export CSV" / "Export GeoJSON"; `src/export/csv.ts`,
/// `geojson.ts`; DECISIONS.md #158). Both carry one entry per sighting; the GeoJSON leaves out sightings without a
/// position. Older sightings may carry V2.4 names: they are brought under V3.0's, as the web app shows them (#136).
nonisolated enum WebImport {
    struct Sighting: Equatable, Sendable {
        let id: String
        let firstTime: Date
        let lastTime: Date
        var scientific: String
        var common: String
        let peakConfidence: Double
        let hits: Int
        let latitude: Double?
        let longitude: Double?
        let accuracy: Double?
        let source: String
        let soundOnly: Bool
    }

    enum ReadError: LocalizedError {
        case notAnExport(String)
        var errorDescription: String? {
            switch self {
            case .notAnExport(let why): "This file is not a Birdbrain sightings export (\(why))."
            }
        }
    }

    static let soundOnlyTag = "sound only" // SOUND_ONLY_TAG

    // MARK: CSV

    /// The web app's CSV (`sightingsToCsv`): a header row, then one row per sighting, RFC 4180 quoting.
    static func fromCSV(_ text: String) throws -> [Sighting] {
        let rows = parseCSV(text)
        guard let header = rows.first else { throw ReadError.notAnExport("it is empty") }
        let col = Dictionary(header.enumerated().map { ($1.trimmingCharacters(in: .whitespaces), $0) }, uniquingKeysWith: { a, _ in a })
        for needed in ["id", "first_time_iso", "last_time_iso", "scientific_name", "common_name", "peak_confidence", "hits"] where col[needed] == nil {
            throw ReadError.notAnExport("no “\(needed)” column")
        }
        return try rows.dropFirst().filter { $0.count > 1 || $0.first?.isEmpty == false }.map { r in
            func v(_ k: String) -> String? {
                guard let i = col[k], i < r.count, !r[i].isEmpty else { return nil }
                return r[i]
            }
            guard let id = v("id"), let first = v("first_time_iso").flatMap(date), let last = v("last_time_iso").flatMap(date),
                  let sci = v("scientific_name"), let peak = v("peak_confidence").flatMap(Double.init) else {
                throw ReadError.notAnExport("a row is missing its id, times, bird or confidence")
            }
            return Sighting(id: id, firstTime: first, lastTime: last, scientific: sci, common: v("common_name") ?? sci,
                            peakConfidence: peak, hits: v("hits").flatMap(Int.init) ?? 1,
                            latitude: v("latitude").flatMap(Double.init), longitude: v("longitude").flatMap(Double.init),
                            accuracy: v("accuracy_m").flatMap(Double.init), source: v("source") ?? "live",
                            soundOnly: v("location_check") == soundOnlyTag)
        }
    }

    /// RFC 4180: commas and line ends inside double quotes, "" for a quote; CRLF or LF rows.
    static func parseCSV(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var chars = Array(text.unicodeScalars)[...]
        if chars.first == "\u{FEFF}" { chars = chars.dropFirst() } // a byte-order mark from a spreadsheet
        var i = chars.startIndex
        while i < chars.endIndex {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if chars.index(after: i) < chars.endIndex && chars[chars.index(after: i)] == "\"" {
                        field.unicodeScalars.append("\"")
                        i = chars.index(after: i)
                    } else {
                        quoted = false
                    }
                } else {
                    field.unicodeScalars.append(c)
                }
            } else if c == "\"" && field.isEmpty {
                quoted = true
            } else if c == "," {
                row.append(field); field = ""
            } else if c == "\r" || c == "\n" {
                if c == "\r", chars.index(after: i) < chars.endIndex, chars[chars.index(after: i)] == "\n" { i = chars.index(after: i) }
                row.append(field); field = ""
                rows.append(row); row = []
            } else {
                field.unicodeScalars.append(c)
            }
            i = chars.index(after: i)
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    // MARK: GeoJSON

    /// The web app's GeoJSON (`sightingsToGeoJson`): Point features, coordinates [longitude, latitude].
    static func fromGeoJSON(_ data: Data) throws -> [Sighting] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["type"] as? String == "FeatureCollection", let features = json["features"] as? [[String: Any]] else {
            throw ReadError.notAnExport("not a GeoJSON FeatureCollection")
        }
        return try features.map { f in
            let p = f["properties"] as? [String: Any] ?? [:]
            let coords = (f["geometry"] as? [String: Any])?["coordinates"] as? [Double]
            guard let id = p["id"] as? String, let first = (p["first_time"] as? String).flatMap(date),
                  let last = (p["last_time"] as? String).flatMap(date), let sci = p["scientific_name"] as? String,
                  let peak = p["peak_confidence"] as? Double else {
                throw ReadError.notAnExport("a feature is missing its id, times, bird or confidence")
            }
            return Sighting(id: id, firstTime: first, lastTime: last, scientific: sci, common: p["common_name"] as? String ?? sci,
                            peakConfidence: peak, hits: p["hits"] as? Int ?? 1,
                            latitude: coords.flatMap { $0.count >= 2 ? $0[1] : nil }, longitude: coords?.first,
                            accuracy: p["accuracy_m"] as? Double, source: p["source"] as? String ?? "live",
                            soundOnly: p["location_check"] as? String == soundOnlyTag)
        }
    }

    /// Either kind, by content (a GeoJSON starts with "{").
    static func read(_ data: Data) throws -> [Sighting] {
        let text = String(decoding: data, as: UTF8.self)
        if text.drop(while: { $0.isWhitespace || $0 == "\u{FEFF}" }).first == "{" { return try fromGeoJSON(data) }
        return try fromCSV(text)
    }

    /// `2026-11-18T11:06:40.000Z`, as `toISOString()` writes it (with or without milliseconds).
    static func date(_ s: String) -> Date? {
        let withMs = ISO8601DateFormatter()
        withMs.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withMs.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    // MARK: Names

    /// V2.4 names V3.0 renamed or merged, and V3.0's English names: from the web app's `v24-names.json` and V3.0's
    /// `labels.json`, copied into the app by `ios/scripts/fetch-models.sh`.
    struct Names: Sendable {
        let v24ToV3: [String: String]
        let v3Common: [String: String]

        static func bundled(_ bundle: Bundle = .main) throws -> Names {
            guard let mapURL = bundle.url(forResource: "birdnet-v3.0-v24-names", withExtension: "json"),
                  let labelsURL = bundle.url(forResource: BirdNETV3Classifier.labelsName, withExtension: "json") else {
                throw BirdNETClassifier.LoadError.missing("birdnet-v3.0-v24-names.json")
            }
            let map = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: mapURL))
            let species = try Species.v3List(labelsJSON: Data(contentsOf: labelsURL)).species
            return Names(v24ToV3: map, v3Common: Dictionary(species.map { ($0.scientific, $0.common) }, uniquingKeysWith: { a, _ in a }))
        }

        /// A sighting under V3.0's name (`canonicalName` and `renamed`); unchanged when V3.0 did not rename it.
        func renamed(_ s: Sighting) -> Sighting {
            guard let now = v24ToV3[s.scientific] else { return s }
            var out = s
            out.scientific = now
            out.common = v3Common[now] ?? s.common
            return out
        }
    }
}
