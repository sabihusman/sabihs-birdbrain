import Foundation
import SwiftData
import Testing
@testable import Birdbrain

/// The web app's sighting exports, written by its own exporters (web-export.*, export-ios-fixtures.mts; #158).
@MainActor
struct WebImportTests {
    private func fixture(_ name: String, _ ext: String) throws -> Data {
        try Data(contentsOf: try #require(Bundle(for: Fixture.Token.self).url(forResource: name, withExtension: ext)))
    }

    private struct Original: Decodable {
        let id: String, scientific: String, common: String, firstTime: Double, lastTime: Double, peakConfidence: Double
        let hits: Int, lat: Double?, lon: Double?, accuracy: Double?, source: String, soundOnly: Bool?
        let recordingId: String?, offsetSec: Double?
    }

    /// Settings › Export (#177): the iPhone writes the very bytes the web app's `sightingsToCsv` wrote for the same
    /// sightings, and its GeoJSON reads back the same as the web app's.
    @Test func exportWritesWhatTheWebAppWrites() throws {
        let originals = try JSONDecoder().decode([Original].self, from: fixture("web-export-sightings", "json"))
        let rows = originals.map {
            WebExport.Row(id: $0.id, firstTime: Date(timeIntervalSince1970: $0.firstTime / 1000),
                          lastTime: Date(timeIntervalSince1970: $0.lastTime / 1000), scientific: $0.scientific, common: $0.common,
                          peakConfidence: $0.peakConfidence, hits: $0.hits, latitude: $0.lat, longitude: $0.lon,
                          accuracy: $0.accuracy, recordingId: $0.recordingId, offsetSec: $0.offsetSec, source: $0.source,
                          soundOnly: $0.soundOnly ?? false)
        }
        #expect(WebExport.csv(rows) == String(decoding: try fixture("web-export", "csv"), as: UTF8.self))
        let mine = try WebImport.read(WebExport.geoJSON(rows))
        let theirs = try WebImport.read(fixture("web-export", "geojson"))
        #expect(mine == theirs)
        #expect(WebExport.fileName(Date(timeIntervalSince1970: 0), ext: "csv").hasPrefix("birdbrain-sightings-19"))
    }

    @Test func csvGivesBackWhatTheWebAppWrote() throws {
        let originals = try JSONDecoder().decode([Original].self, from: fixture("web-export-sightings", "json"))
        let read = try WebImport.read(fixture("web-export", "csv"))
        #expect(read.count == originals.count)
        for (r, o) in zip(read, originals) {
            #expect(r.id == o.id && r.scientific == o.scientific && r.common == o.common && r.hits == o.hits && r.source == o.source)
            #expect(r.firstTime == Date(timeIntervalSince1970: o.firstTime / 1000) && r.lastTime == Date(timeIntervalSince1970: o.lastTime / 1000))
            // The CSV keeps 4 decimals of confidence and whole metres of accuracy.
            #expect(abs(r.peakConfidence - o.peakConfidence) < 0.00005)
            #expect(r.accuracy == o.accuracy.map { ($0 + 0.5).rounded(.down) })
            #expect(r.latitude == o.lat && r.longitude == o.lon && r.soundOnly == (o.soundOnly ?? false))
        }
        #expect(read[0].common == "Swainson's Thrush, \"olive\"") // a comma and quotes survive
    }

    @Test func geoJsonHasOnlyTheSightingsWithAPlace() throws {
        let read = try WebImport.read(fixture("web-export", "geojson"))
        #expect(read.map(\.id) == ["w1", "w3", "w4"])
        #expect(read[0].latitude == 41.6721 && read[0].longitude == -93.6983 && read[0].accuracy == 12.6)
        #expect(read[1].soundOnly && read[2].source == "import")
    }

    @Test func importingTwiceAddsNothingTwiceAndUsesV3Names() throws {
        let store = try SightingStore.inMemory()
        let names = try WebImport.Names.bundled()
        let csv = try store.importWebSightings(WebImport.read(fixture("web-export", "csv")), names: names)
        #expect(csv.added == 4 && csv.skipped == 0)
        let geo = try store.importWebSightings(WebImport.read(fixture("web-export", "geojson")), names: names)
        #expect(geo.added == 0 && geo.skipped == 3)
        let all = try store.context.fetch(FetchDescriptor<SightingRecord>(sortBy: [SortDescriptor(\.firstTime)]))
        #expect(all.count == 4 && all.allSatisfy { $0.fromWebApp && $0.recordingId == nil })
        // V2.4's Lesser Redpoll is V3.0's Redpoll, as the web app shows it.
        #expect(all[1].scientific == "Acanthis flammea" && all[1].common == "Redpoll" && !all[1].hasPosition)
        #expect(all[2].soundOnly && all[0].hits == 7)
    }

    @Test func csvEdgeCases() throws {
        #expect(WebImport.parseCSV("\u{FEFF}a,b\r\n\"x\"\"y\",\"1\n2\"\r\n") == [["a", "b"], ["x\"y", "1\n2"]])
        #expect(throws: WebImport.ReadError.self) { try WebImport.read(Data("name,age\nBob,3\n".utf8)) }
        #expect(throws: WebImport.ReadError.self) { try WebImport.read(Data("{\"type\":\"Feature\"}".utf8)) }
    }
}
