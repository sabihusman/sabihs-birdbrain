import Foundation

/// Settings › Export (DECISIONS.md #177): the web app's CSV and GeoJSON of the saved sightings (`src/export/csv.ts`,
/// `geojson.ts`), column for column, so `WebImport` and the web app read them back.
nonisolated enum WebExport {
    struct Row: Sendable {
        let id: String
        let firstTime: Date
        let lastTime: Date
        let scientific: String
        let common: String
        let peakConfidence: Double
        let hits: Int
        let latitude: Double?
        let longitude: Double?
        let accuracy: Double?
        let recordingId: String?
        let offsetSec: Double?
        let source: String
        let soundOnly: Bool
    }

    static let columns = ["id", "first_time_iso", "last_time_iso", "scientific_name", "common_name", "peak_confidence",
                          "hits", "latitude", "longitude", "accuracy_m", "recording_id", "offset_sec", "source",
                          "location_check"]

    /// `toISOString()`: UTC with milliseconds.
    static func iso(_ d: Date) -> String {
        d.formatted(.iso8601.year().month().day().dateSeparator(.dash).time(includingFractionalSeconds: true)
            .timeSeparator(.colon).timeZone(separator: .omitted)).replacingOccurrences(of: "+0000", with: "Z")
    }

    /// JavaScript's `String(number)` for the numbers the export carries: no ".0" on whole numbers.
    static func js(_ x: Double) -> String {
        x == x.rounded() && abs(x) < 1e15 ? String(Int(x)) : String(x)
    }

    static func csvEscape(_ s: String) -> String {
        s.contains(where: { "\",\r\n".contains($0) }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    static func csv(_ rows: [Row]) -> String {
        var lines = [columns.joined(separator: ",")]
        for r in rows {
            let cells: [String] = [
                r.id, iso(r.firstTime), iso(r.lastTime), r.scientific, r.common, String(format: "%.4f", r.peakConfidence),
                String(r.hits), r.latitude.map(js) ?? "", r.longitude.map(js) ?? "",
                r.accuracy.map { String(Int($0.rounded())) } ?? "", r.recordingId ?? "", r.offsetSec.map(js) ?? "", r.source,
                r.soundOnly ? WebImport.soundOnlyTag : "",
            ]
            lines.append(cells.map(csvEscape).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Sightings with a position, as Point features ([lon, lat], RFC 7946).
    static func geoJSON(_ rows: [Row]) throws -> Data {
        let features: [[String: Any]] = rows.compactMap { r in
            guard let lat = r.latitude, let lon = r.longitude else { return nil }
            let props: [String: Any] = [
                "id": r.id, "first_time": iso(r.firstTime), "last_time": iso(r.lastTime), "scientific_name": r.scientific,
                "common_name": r.common, "peak_confidence": (r.peakConfidence * 10_000).rounded() / 10_000, "hits": r.hits,
                "accuracy_m": r.accuracy as Any? ?? NSNull(), "recording_id": r.recordingId as Any? ?? NSNull(),
                "offset_sec": r.offsetSec as Any? ?? NSNull(), "source": r.source,
                "location_check": r.soundOnly ? WebImport.soundOnlyTag : NSNull(),
            ]
            return ["type": "Feature", "geometry": ["type": "Point", "coordinates": [lon, lat]], "properties": props]
        }
        return try JSONSerialization.data(withJSONObject: ["type": "FeatureCollection", "features": features],
                                          options: [.prettyPrinted, .sortedKeys])
    }

    /// `birdbrain-sightings-20261220-153000`, as the web app names its files.
    static func fileName(_ date: Date = .now, ext: String) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "birdbrain-sightings-%04d%02d%02d-%02d%02d%02d.%@", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!, ext)
    }
}

extension WebExport.Row {
    init(_ s: SightingRecord) {
        self.init(id: s.id, firstTime: s.firstTime, lastTime: s.lastTime, scientific: s.scientific, common: s.common,
                  peakConfidence: s.peakConfidence, hits: s.hits, latitude: s.latitude, longitude: s.longitude,
                  accuracy: s.accuracy, recordingId: s.recordingId, offsetSec: s.offsetSec, source: s.source,
                  soundOnly: s.soundOnly)
    }
}
