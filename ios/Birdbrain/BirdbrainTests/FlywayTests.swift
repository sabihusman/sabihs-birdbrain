import CoreLocation
import Foundation
import Testing
@testable import Birdbrain

/// The migration map (DECISIONS.md #218).
struct FlywayTests {
    private let desMoines = CLLocationCoordinate2D(latitude: 41.6, longitude: -93.6)

    @Test func theMapIsTheAmericas() throws {
        let map = try #require(FlywayMap.shared)
        #expect(map.dots.count == 1148)
        // There and back again.
        for dot in map.dots {
            let p = map.point(latitude: dot.latitude, longitude: dot.longitude)
            #expect(abs(p.x - dot.x) < 0.01 && abs(p.y - dot.y) < 0.01)
        }
        for (lat, lon) in [(41.6, -93.6), (61.2, -149.9), (19.4, -99.1), (-34.6, -58.4), (45.5, -73.6)] { #expect(map.covers(latitude: lat, longitude: lon)) }
        for (lat, lon) in [(51.5, -0.1), (35.7, 139.7), (-33.9, 151.2), (30, -45)] { #expect(!map.covers(latitude: lat, longitude: lon)) }
        #expect(abs(FlywayMap.distance(41.6, -93.6, 29.76, -95.37) - 1326) < 10) // Des Moines to Houston
    }

    @Test func framesFillInFromThisWeek() {
        let order = FlywayTrack.order(from: 23)
        #expect(order.count == 24 && Set(order).count == 24)
        #expect(order.prefix(3) == [23, 7, 15])
        #expect(!FlywayTrack.playable(order.prefix(11), from: 23) && FlywayTrack.playable(order.prefix(12), from: 23))
    }

    @Test func weeksBetweenFramesAreBlended() {
        #expect(FlywayTrack().values(at: 0) == nil)
        #expect(FlywayTrack(scores: [5: [10]]).values(at: 30) == [10]) // the only frame there is
        let track = FlywayTrack(scores: [0: [0, 200], 1: [100, 0], 23: [0, 100]])
        #expect(track.values(at: 0) == [0, 200])
        #expect(track.values(at: 1) == [50, 100])
        #expect(track.values(at: 2) == [100, 0])
        #expect(track.values(at: 47) == [0, 150]) // between the last frame and the first
    }

    @Test func words() {
        func curve(_ weeks: Range<Int>) -> [Float] { (0..<48).map { weeks.contains($0) || weeks.contains($0 + 48) ? 0.9 : 0 } }
        #expect(FlywayWords.here(curve(14..<38), week: 47) == "Reaches you in late April")
        #expect(FlywayWords.here(curve(15..<38), week: 47) == "Reaches you at the end of April")
        #expect(FlywayWords.here(curve(35..<65), week: 47) == "Near you, mostly gone by mid-May")
        #expect(FlywayWords.here(curve(0..<48), week: 3) == "Near you all year")
        #expect(FlywayWords.here(curve(0..<0), week: 3) == "Not expected near you")
        #expect(FlywayWords.distance(1040, metric: true) == "1,050 km" && FlywayWords.distance(1040, metric: false) == "650 miles")
        func to(_ lat: Double, _ lon: Double) -> String { FlywayWords.direction(from: desMoines, to: .init(latitude: lat, longitude: lon)) }
        #expect([to(60, -93.6), to(20, -93.6), to(41, -70), to(41, -120), to(25, -80)] == ["north", "south", "east", "west", "southeast"])
    }

    @Test func theMiddleOfTheRange() throws {
        let map = try #require(FlywayMap.shared)
        func only(_ here: (FlywayMap.Dot) -> Bool) -> String {
            FlywayWords.middle(map.dots.map { here($0) ? 200 : 20 }, map: map, home: desMoines, metric: false)
        }
        let south = only { $0.latitude < -15 }
        #expect(south.hasPrefix("The middle of its range is about ") && south.hasSuffix(" miles southeast"))
        #expect(only { abs($0.latitude - 41.6) < 8 && abs($0.longitude + 93.6) < 10 } == "You are in the middle of its range")
        #expect(only { _ in false } == "Not expected anywhere in the Americas")
    }

    /// The real location model: orioles winter in Central America (a few at feeders near the Atlantic) and are
    /// on the Plains in June; asked in batches it answers as asked one place at a time.
    @Test func followsAnOriole() async throws {
        let scorer = try FlywayScorer(), map = try #require(FlywayMap.shared)
        let row = try #require(scorer.row["Icterus galbula"])
        func north(_ week: Int) async throws -> (iowa: Float, south: Int, plains: Int) {
            let s = try await scorer.scores(map.dots.map { .init(latitude: $0.latitude, longitude: $0.longitude, week: week) }, rows: [row])[0]
            let at = zip(map.dots, s).filter { $0.1 >= TreeOfVoices.likely }.map(\.0)
            let iowa = try await scorer.scores([.init(latitude: 41.6, longitude: -93.6, week: week)], rows: [row])[0][0]
            return (iowa, at.count { (5...20).contains($0.latitude) }, at.count { (38...48).contains($0.latitude) && (-105 ... -90).contains($0.longitude) })
        }
        let january = try await north(2), june = try await north(22)
        #expect(january.iowa < 0.1 && june.iowa > 0.7)
        #expect(january.south > 10 && january.plains == 0)
        #expect(june.south < 5 && june.plains > 15)
        let v3 = try BirdNETV3Classifier()
        let index = try #require(v3.species.firstIndex { $0.scientific == "Icterus galbula" })
        #expect(try abs(v3.locationConfidences(latitude: 41.6, longitude: -93.6, week: 22)[index] - june.iowa) < 0.001)
    }

    /// A newer fix cancels the load under way; the next one must start the place again, not take it for done.
    @Test @MainActor func aLoadGivenUpLeavesNothingHalfDone() async throws {
        let model = FlywayModel(), here = CLLocation(latitude: 41.6, longitude: -93.6)
        for wait in [0, 30, 120] {
            let first = Task { await model.load([], at: here, now: 47) }
            try await Task.sleep(for: .milliseconds(wait))
            first.cancel()
            await first.value
            #expect((model.home == nil) == (model.year == nil))
        }
        await model.load([], at: here, now: 47)
        #expect(model.home != nil && !model.failed && model.tracks.values.allSatisfy { $0.scores.count == FlywayTrack.frames })
        #expect(model.year?.birds.count ?? 0 > 100)
        #expect(model.tracks["Icterus galbula"]?.scores.count == FlywayTrack.frames)
        // From its own page: a bird that is not one of the place's visitors joins them.
        #expect(model.tracks["Fratercula arctica"] == nil)
        await model.load([Species(index: 0, scientific: "Fratercula arctica", common: "Atlantic Puffin", isBird: true)], at: here, now: 47)
        #expect(model.tracks["Fratercula arctica"]?.scores.count == FlywayTrack.frames && model.tracks["Icterus galbula"]?.scores.count == FlywayTrack.frames)
        await model.load([Species(index: 0, scientific: "No bird", common: "No bird", isBird: true)], at: here, now: 47)
        #expect(model.unknown == ["No bird"])
    }

    /// Typed names find birds as people type them, with American names where V3.0 has another.
    @Test func findsBirdsByName() throws {
        func bird(_ scientific: String, _ common: String) -> Species { Species(index: 0, scientific: scientific, common: common, isBird: true) }
        let search = FlywaySearch([bird("Riparia riparia", "Sand Martin"), bird("Poecile atricapillus", "Black-capped Chickadee"),
                                   bird("Leiothlypis peregrina", "Tennessee Warbler"), bird("Buteo plagiatus", "Grey Hawk"),
                                   bird("Chordeiles minor", "Common Nighthawk"), bird("Botaurus exilis", "Least Bittern")],
                                  old: [bird("Riparia riparia", "Bank Swallow"), bird("Ixobrychus exilis", "Least Bittern")],
                                  renamed: ["Ixobrychus exilis": "Botaurus exilis"])
        func names(_ typed: String, near: Set<String> = []) -> [String] { search.find(typed, near: near).elsewhere.map(\.species.common) }
        #expect(names("black capped") == ["Black-capped Chickadee"] && names("  CHICKADEE ") == ["Black-capped Chickadee"])
        #expect(names("warbler tenn") == ["Tennessee Warbler"] && names("leiothlypis") == ["Tennessee Warbler"])
        #expect(names("gray hawk") == ["Grey Hawk"] && names("hawk") == ["Grey Hawk", "Common Nighthawk"])
        #expect(names("penguin").isEmpty && names("").isEmpty)
        #expect(search.find("bank sw", near: []).elsewhere.first?.also == "Bank Swallow")
        #expect(search.find("sand", near: []).elsewhere.first?.also == nil && search.find("least", near: []).elsewhere.first?.also == nil)
        let split = search.find("a", near: ["Riparia riparia"])
        #expect(split.near.map(\.species.common) == ["Sand Martin"] && !split.elsewhere.contains { $0.id == "Riparia riparia" })
        #expect(search.find(" ", near: ["Riparia riparia"]).near.count == 1)
    }

    /// The app's own lists: American names find V3.0's birds, and every bird found is one the map can work out.
    @Test @MainActor func searchKnowsTheRealBirds() async throws {
        let model = FlywayModel()
        await model.prepareSearch()
        let search = try #require(model.search), scorer = try FlywayScorer()
        for (typed, scientific) in [("bank swallow", "Riparia riparia"), ("rough-legged hawk", "Buteo lagopus"), ("american robin", "Turdus migratorius"),
                                    ("atlantic puffin", "Fratercula arctica")] {
            #expect(search.find(typed, near: []).elsewhere.first?.id == scientific, "\(typed)")
        }
        #expect(search.find("a", near: []).elsewhere.allSatisfy { scorer.row[$0.id] != nil })
    }
}
