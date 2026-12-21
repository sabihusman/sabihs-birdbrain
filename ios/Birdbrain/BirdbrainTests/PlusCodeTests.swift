import Foundation
import Testing
@testable import Birdbrain

/// Plus Codes and the location words against the web app's own output (`pluscode.json` from
/// scripts/export-ios-fixtures.mts: Google's open-location-code 1.0.3 and position-watch.ts; #182).
struct PlusCodeTests {
    struct Web: Decodable {
        struct Point: Decodable { let lat: Double, lon: Double, code: String, text: String, url: String }
        struct Stamp: Decodable {
            let accuracy: Double?, fixTime: Double?, time: Double
            let describe: String, approximate: Bool, imprecise: Bool
        }
        struct Words: Decodable { let help, imprecise, legacy: String }
        let points: [Point]
        let stamps: [Stamp]
        let words: Words
    }

    static func web() throws -> Web {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "pluscode", withExtension: "json"))
        return try JSONDecoder().decode(Web.self, from: Data(contentsOf: url))
    }

    @Test func codesMatchGooglesLibrary() throws {
        let web = try Self.web()
        #expect(web.points.count > 300)
        for p in web.points {
            #expect(PlusCode.encode(latitude: p.lat, longitude: p.lon) == p.code, "\(p.lat), \(p.lon)")
            #expect(PlusCode.coordinates(latitude: p.lat, longitude: p.lon) == p.text, "\(p.lat), \(p.lon)")
            #expect(PlusCode.googleMapsURL(latitude: p.lat, longitude: p.lon).absoluteString == p.url, "\(p.lat), \(p.lon)")
        }
        // Google's own example.
        #expect(PlusCode.encode(latitude: 47.365590, longitude: 8.524997) == "8FVC9G8F+6X")
    }

    @Test func accuracyWordsMatchTheWebApp() throws {
        let web = try Self.web()
        for s in web.stamps {
            let fix = s.fixTime.map { Date(timeIntervalSince1970: $0 / 1000) }, at = Date(timeIntervalSince1970: s.time / 1000)
            #expect(PlusCode.describe(accuracy: s.accuracy, fixTime: fix, at: at) == s.describe, "\(s)")
            #expect(PlusCode.isApproximate(accuracy: s.accuracy, fixTime: fix, at: at) == s.approximate, "\(s)")
            #expect(PlusCode.looksImprecise(accuracy: s.accuracy) == s.imprecise, "\(s)")
        }
        #expect([PlusCode.help, PlusCode.imprecise, PlusCode.legacy] == [web.words.help, web.words.imprecise, web.words.legacy])
    }
}
