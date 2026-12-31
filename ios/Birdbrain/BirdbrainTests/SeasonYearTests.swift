import Foundation
import Testing
@testable import Birdbrain

/// When birds come and go through the year (DECISIONS.md #217).
struct SeasonYearTests {
    private typealias Stay = SeasonYear.Stay
    private func present(_ weeks: Range<Int>...) -> [Bool] {
        (0..<48).map { w in weeks.contains { $0.contains(w) || $0.contains(w + 48) } }
    }

    @Test func staysRunOverNewYearAndSkipShortBlips() {
        #expect(SeasonYear.stays(present(12..<38)) == [Stay(start: 12, length: 26)])
        #expect(SeasonYear.stays(present(35..<65)) == [Stay(start: 35, length: 30)]) // September to April
        #expect(SeasonYear.stays(present(5..<20, 34..<49)).map(\.start) == [5, 34]) // spring and autumn passage
        #expect(SeasonYear.stays(present(12..<20, 21..<38)) == [Stay(start: 12, length: 26)]) // one week missing
        #expect(SeasonYear.stays(present(12..<13)).isEmpty) // one week only
        #expect(SeasonYear.stays(present(0..<48)).isEmpty && SeasonYear.stays(present()).isEmpty)
        #expect(Stay(start: 35, length: 30).end == 17)
        #expect(Stay(start: 35, length: 30).contains(0) && !Stay(start: 35, length: 30).contains(17))
    }

    /// The model blurs the seasons (DECISIONS.md #235): a bird is here near its own best, not down to the tree's 25%.
    @Test func aBlurredBirdIsHereNearItsBest() {
        // Barn Swallow in Chicago, as V3.0's location model has it: 25% from early March to the middle of December.
        let swallow: [Float] = [
            14, 11, 9, 9, 9, 10, 11, 16, 25, 38, 55, 77, 89, 95, 98, 99, 99, 99, 99, 100, 100, 100, 100, 100,
            99, 99, 99, 99, 99, 99, 99, 99, 99, 98, 97, 96, 94, 91, 87, 83, 75, 64, 52, 41, 31, 24, 20, 17].map { $0 / 100 }
        #expect(SeasonYear.stays(swallow.map { $0 >= TreeOfVoices.likely }) == [Stay(start: 8, length: 37)])
        #expect(SeasonYear.stays(of: swallow) == [Stay(start: 11, length: 30)]) // the end of March to mid-November
        // The migration map says the same.
        #expect(FlywayWords.here(swallow, week: 30) == "Near you, mostly gone by mid-November")
        #expect(FlywayWords.isHere(swallow, week: 40) && !FlywayWords.isHere(swallow, week: 41))
    }

    @Test func aQuietJulyIsNotLeaving() {
        func summer(dip: Float) -> [Float] { (0..<48).map { (24..<28).contains($0) ? dip : (16..<36).contains($0) ? 0.9 : 0.02 } }
        #expect(SeasonYear.stays(of: summer(dip: 0.58)) == [Stay(start: 16, length: 20)])                       // a breeding bird
        #expect(SeasonYear.stays(of: summer(dip: 0.4)) == [Stay(start: 16, length: 8), Stay(start: 28, length: 8)]) // passing through
        // Over New Year too.
        let winter = (0..<48).map { w -> Float in w < 3 ? 0.58 : w < 12 || w >= 40 ? 0.9 : 0.02 }
        #expect(SeasonYear.stays(of: winter) == [Stay(start: 40, length: 20)])
        // Seven tenths of a small best is still never under the tree's line.
        #expect(SeasonYear.stays(of: (0..<48).map { $0 < 10 ? 0.3 : 0.24 }) == [Stay(start: 0, length: 10)])
        #expect(SeasonYear.stays(of: [Float](repeating: 0.2, count: 48)).isEmpty)
    }

    /// A summer visitor, a winter one, one that is always here, one that hovers at the line, and a frog.
    private var year: SeasonYear {
        let species = [Species(index: 0, scientific: "S s", common: "Swallow"), Species(index: 1, scientific: "J j", common: "Junco"),
                       Species(index: 2, scientific: "R r", common: "Robin"), Species(index: 3, scientific: "H h", common: "Hoverer"),
                       Species(index: 4, scientific: "F f", common: "Frog", isBird: false)]
        let scores = (0..<48).map { w -> [Float] in
            [(12..<38).contains(w) ? 0.9 : 0.01, w < 17 || w >= 35 ? 0.9 : 0, 0.99, w % 8 < 4 ? 0.3 : 0.2, w < 20 ? 1 : 0]
        }
        return SeasonYear.build(scores, species: species)
    }

    @Test func onlyVisitingBirdsComeAndGo() {
        #expect(year.birds.map(\.common) == ["Junco", "Swallow"])
        #expect(year.allYear == 1)
        #expect(year.counts[0] == 3 && year.counts[14] == 3 && year.counts[20] == 2 && year.counts[25] == 3 && year.counts[28] == 2)
    }

    @Test func saysWhoIsNextFromAnyWeek() throws {
        // End of December: the swallow is away, the junco here.
        let swallow = try #require(year.arriving(from: 47).first), junco = try #require(year.leaving(from: 47).first)
        #expect(year.arriving(from: 47).count == 1 && year.leaving(from: 47).count == 1)
        #expect((swallow.week, swallow.ahead, swallow.until) == (12, 13, 38))
        #expect((junco.week, junco.ahead, junco.until) == (17, 18, 35))
        // The week itself counts; the week after, the swallow is here and leaves in October.
        #expect(year.arriving(from: 12).first?.ahead == 0)
        #expect(year.arriving(from: 13).isEmpty)
        #expect(year.leaving(from: 13).map(\.bird.common) == ["Junco", "Swallow"])
        #expect(year.leaving(from: 17).first?.ahead == 0)
        // Each visitor is always in one list or the other.
        for w in 0..<48 { #expect(year.arriving(from: w).count + year.leaving(from: w).count == 2) }
    }

    @Test func twoOldNamesOfOneBirdAreOneCurve() {
        let species = [Species(index: 0, scientific: "A a", common: "Lesser"), Species(index: 1, scientific: "B b", common: "Hoary")]
        let scores = (0..<48).map { w -> [Float] in [w < 10 ? 0.8 : 0, (10..<20).contains(w) ? 0.6 : 0] }
        let year = SeasonYear.build(scores, species: species) { Species(index: $0.index, scientific: "R r", common: "Redpoll") }
        #expect(year.birds.count == 1 && year.birds[0].stays == [Stay(start: 0, length: 20)])
        #expect(year.counts[5] == 1)
    }

    @Test func words() {
        #expect([0, 13, 14, 47].map(SeasonYear.when) == ["early January", "mid-April", "late April", "the end of December"])
        #expect(SeasonYear.capitalised(SeasonYear.when(47)) == "The end of December")
        #expect([0, 1, 5, 13].map(SeasonYear.distance) == ["this week", "next week", "in 5 weeks", "in 3 months"])
        #expect(SeasonYear.line(year.arriving(from: 47)[0], arriving: true) == "Mostly gone by late October")
        #expect(SeasonYear.line(year.leaving(from: 47)[0], arriving: false) == "Back at the end of September")
        #expect(SeasonYear.line(year.leaving(from: 13)[1], arriving: false) == "Back in early April")
        #expect(SeasonYear.grouped(year.leaving(from: 13)).map(\.week) == [17, 38])
    }

    /// The real models for central Iowa: the same numbers as the tree, and birds everyone there knows.
    @Test func iowaThroughTheModel() throws {
        let model = try BirdNETV3Classifier()
        let scores = try (1...48).map { try model.locationConfidences(latitude: 41.6, longitude: -93.6, week: $0) }
        let year = SeasonYear.build(scores, species: model.species) { BirdNames.v3($0) }
        for w in [0, 16, 47] { #expect(year.expected(w).count == year.counts[w]) }
        let arriving = Dictionary(uniqueKeysWithValues: year.arriving(from: 47).map { ($0.bird.scientific, $0.week) })
        let leaving = Dictionary(uniqueKeysWithValues: year.leaving(from: 47).map { ($0.bird.scientific, $0.week) })
        #expect((10...15).contains(try #require(arriving["Hirundo rustica"])))      // Barn Swallow: late March to April
        #expect((13...17).contains(try #require(arriving["Icterus galbula"])))      // Baltimore Oriole: late April
        #expect((14...20).contains(try #require(leaving["Junco hyemalis"])))        // Dark-eyed Junco: gone by May
        #expect((33...37).contains(try #require(year.leaving(from: 24).first { $0.bird.scientific == "Hirundo rustica" }?.week))) // by October
        #expect(arriving["Turdus migratorius"] == nil && leaving["Cardinalis cardinalis"] == nil)
        print("season: \(year.birds.count) come and go, \(year.allYear) all year, now \(year.counts[47]); first: "
              + year.arriving(from: 47).prefix(8).map { "\($0.bird.common) \(SeasonYear.when($0.week))" }.joined(separator: ", "))
    }

    /// The real model for Chicago, where it is blurred most, against real sightings (eBird in Cook County, 2015-2024).
    @Test func chicagoThroughTheModel() throws {
        let model = try BirdNETV3Classifier()
        let scores = try (1...48).map { try model.locationConfidences(latitude: 41.963, longitude: -87.634, week: $0) }
        let year = SeasonYear.build(scores, species: model.species) { BirdNames.v3($0) }
        // Arrivals within two weeks of the real ones; leaving no longer months late, though still late for the swallows.
        for (name, came, gone) in [("Icterus galbula", 16, 36...38), ("Progne subis", 14, 33...36), ("Archilochus colubris", 16, 36...40),
                                   ("Tyrannus tyrannus", 16, 34...37), ("Chaetura pelagica", 15, 38...40), ("Hirundo rustica", 13, 35...41)] {
            let bird = try #require(year.birds.first { $0.scientific == name })
            try #require(bird.stays.count == 1)
            #expect(abs(bird.stays[0].start - came) <= 2, "\(name) \(bird.stays[0].start)")
            #expect(gone.contains(bird.stays[0].end), "\(name) \(bird.stays[0].end)")
        }
        // Gone from the tree and the count too, also a bird the calendar does not list: juncos winter in Chicago (#236).
        func expected(_ name: String, _ week: Int) -> Bool { year.expected(week).contains { $0.scientific == name } }
        #expect(expected("Hirundo rustica", 24) && !expected("Hirundo rustica", 42))
        #expect(expected("Junco hyemalis", 0) && !expected("Junco hyemalis", 24))
        #expect((150...200).contains(year.counts[42])) // late November: 219 by the 25% line alone, about 95 really reported
        // A warbler that only passes through comes twice; it does not spend the summer.
        #expect(year.birds.first { $0.scientific == "Setophaga magnolia" }?.stays.count == 2)
    }
}
