import Foundation
import Testing
@testable import Birdbrain

/// The Map tab's 1 km areas against the web app's own groupIntoAreas on 300 seeded sightings (map-areas.json,
/// scripts/export-ios-fixtures.mts; DECISIONS.md #155).
struct AreasTests {
    private struct Expected: Decodable {
        struct P: Decodable { let id: String; let scientific: String; let lat: Double?; let lon: Double?; let firstTime: Double; let lastTime: Double }
        struct A: Decodable { let key: String; let lat: Double; let lon: Double; let near: String; let ids: [String]; let species: [String] }
        let points: [P]
        let areas: [A]
        let distances: [[Double]]
    }

    private func load() throws -> Expected {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "map-areas", withExtension: "json"))
        return try JSONDecoder().decode(Expected.self, from: Data(contentsOf: url))
    }

    @Test func sameAreasAsTheWebApp() throws {
        let f = try load()
        let points = f.points.map {
            Areas.Point(id: $0.id, scientific: $0.scientific, latitude: $0.lat, longitude: $0.lon,
                        firstTime: Date(timeIntervalSince1970: $0.firstTime / 1000), lastTime: Date(timeIntervalSince1970: $0.lastTime / 1000))
        }
        let ours = Areas.group(points)
        #expect(ours.count == f.areas.count)
        for (a, w) in zip(ours, f.areas) {
            #expect(a.cell.key == w.key)
            #expect(a.latitude == w.lat && a.longitude == w.lon)
            #expect(a.points.map(\.id) == w.ids, "area \(w.key)")
            #expect(a.species == w.species, "area \(w.key)")
            #expect(Areas.formatNear(a.cell) == w.near)
        }
        // Sightings without a position are left out; every located one is in exactly one area.
        #expect(ours.flatMap(\.points).count == f.points.filter { $0.lat != nil }.count)
        // Centres at least 1 km apart, so the circles never overlap.
        for (i, a) in ours.enumerated() {
            for b in ours[(i + 1)...] {
                #expect(Areas.haversine(a.latitude, a.longitude, b.latitude, b.longitude) >= Areas.spacing)
            }
        }
    }

    @Test func distancesAndRounding() throws {
        for d in try load().distances {
            #expect(abs(Areas.haversine(d[0], d[1], d[2], d[3]) - d[4]) < 1e-6)
        }
        #expect(Areas.roundCell(latitude: 41.6725, longitude: -93.6985).key == "41.673,-93.698") // halves up, as Math.round
        #expect(Areas.roundCell(latitude: -0.0001, longitude: 0.0004).key == "0.000,0.000") // no "-0.000"
        #expect(Areas.formatNear(Areas.roundCell(latitude: 41.672, longitude: -93.698)) == "Near 41.672, −93.698")
    }

    @Test func aNewerSightingNeverMovesTheAreas() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let a = Areas.Point(id: "a", scientific: "x", latitude: 41.68, longitude: -93.70, firstTime: t, lastTime: t)
        let b = Areas.Point(id: "b", scientific: "x", latitude: 41.6845, longitude: -93.70, firstTime: t + 60, lastTime: t + 60) // 500 m–1 km: edge rule
        let c = Areas.Point(id: "c", scientific: "y", latitude: 41.695, longitude: -93.70, firstTime: t + 120, lastTime: t + 120) // over 1 km
        let areas = Areas.group([c, b, a])
        #expect(areas.count == 2)
        #expect(areas[0].points.map(\.id) == ["b", "a"] && areas[0].cell.key == "41.680,-93.700")
        #expect(areas[1].points.map(\.id) == ["c"])
    }
}


/// Place names from Apple's answers as seen live (DECISIONS.md #155).
struct PlaceNameTests {
    private func label(_ n: String?, _ c: String?, _ ctx: String?) -> String {
        PlaceNames.label(name: n, city: c, cityWithContext: ctx).map { "\($0.title) | \($0.line2)" } ?? "nil"
    }

    @Test func tidiedAsTheCardsShowThem() {
        #expect(label("6150 Merle Hay Rd", "Johnston", "Johnston, IA") == "Merle Hay Rd | Johnston, IA")
        #expect(label("296–298 Sapsucker Woods Rd", "Ithaca", "Ithaca, NY") == "Sapsucker Woods Rd | Ithaca, NY")
        #expect(label("50109", "Granger", "Granger, IA") == "Granger | IA")
        #expect(label("Spandauer Straße", "Berlin", "Berlin, Germany") == "Spandauer Straße | Berlin, Germany")
        #expect(label("North Pacific Ocean", nil, nil) == "North Pacific Ocean | ")
        #expect(label("Jester Park", "Granger", "Granger, IA") == "Jester Park | Granger, IA")
        #expect(label(nil, nil, nil) == "nil")
        #expect(label("1st Avenue", "Ames", "Ames, IA") == "1st Avenue | Ames, IA") // not a house number
        #expect(label("12B Main St", "Ames", "Ames, IA") == "Main St | Ames, IA")
    }
}
