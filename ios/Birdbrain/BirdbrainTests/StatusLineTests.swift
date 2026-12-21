import Foundation
import Testing
@testable import Birdbrain

/// Listen's status line and the cell its town is looked up for, against the web app's own output (`status-line.json`
/// from scripts/export-ios-fixtures.mts; src/app/status-line.ts, #108, #184).
struct StatusLineTests {
    struct Web: Decodable {
        struct Line: Decodable { let hasLocation: Bool, place: String?, threshold: Float, month: Int, text: String, link: String? }
        struct Cell: Decodable { let inLat: Double, inLon: Double, key: String, lat: Double, lon: Double }
        let link: String
        let lines: [Line]
        let cells: [Cell]
    }

    static func web() throws -> Web {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "status-line", withExtension: "json"))
        return try JSONDecoder().decode(Web.self, from: Data(contentsOf: url))
    }

    @Test func linesMatchTheWebApp() throws {
        let web = try Self.web()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        #expect(StatusLine.noLocationLink == web.link)
        for l in web.lines {
            let now = calendar.date(from: DateComponents(year: 2026, month: l.month, day: 15, hour: 12))!
            let ours = StatusLine.text(hasLocation: l.hasLocation, place: l.place, threshold: l.threshold, now: now, calendar: calendar)
            #expect(ours.text == l.text)
            #expect(ours.link == l.link)
        }
    }

    @Test func cellsMatchTheWebApp() throws {
        for c in try Self.web().cells {
            let ours = StatusLine.cell(latitude: c.inLat, longitude: c.inLon)
            #expect(ours.key == c.key, "\(c.inLat), \(c.inLon)")
            #expect(abs(ours.latitude - c.lat) < 1e-9 && abs(ours.longitude - c.lon) < 1e-9, "\(c.inLat), \(c.inLon)")
        }
    }

    @Test func theTownFromApplesAnswer() {
        #expect(StatusLine.town(city: "Johnston", name: "6150 Merle Hay Rd") == "Johnston")
        #expect(StatusLine.town(city: nil, name: "296 Sapsucker Woods Rd") == "Sapsucker Woods Rd")
        #expect(StatusLine.town(city: "", name: "50131") == nil)
        #expect(StatusLine.town(city: nil, name: nil) == nil)
    }
}
