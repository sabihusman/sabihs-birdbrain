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
        #expect(SeasonYear.line(year.arriving(from: 47)[0], arriving: true) == "Stays until late October")
        #expect(SeasonYear.line(year.leaving(from: 47)[0], arriving: false) == "Back at the end of September")
        #expect(SeasonYear.line(year.leaving(from: 13)[1], arriving: false) == "Back in early April")
        #expect(SeasonYear.grouped(year.leaving(from: 13)).map(\.week) == [17, 38])
    }

    /// The real models for central Iowa: the same numbers as the tree, and birds everyone there knows.
    @Test(arguments: [BirdModelChoice.v3, .v24]) func iowaThroughTheModel(_ choice: BirdModelChoice) throws {
        let model: any BirdClassifier = choice == .v3 ? try BirdNETV3Classifier() : try BirdNETClassifier()
        let level = choice == .v3 ? TreeOfVoices.likely : TreeOfVoices.likelyV24
        let scores = try (1...48).map { try model.locationConfidences(latitude: 41.6, longitude: -93.6, week: $0) }
        let year = SeasonYear.build(scores, species: model.species, level: level) { BirdNames.v3($0) }
        for w in [0, 16, 47] {
            #expect(year.counts[w] == TreeOfVoices.expected(scores[w], species: model.species, level: level) { BirdNames.v3($0) }.count)
        }
        let arriving = Dictionary(uniqueKeysWithValues: year.arriving(from: 47).map { ($0.bird.scientific, $0.week) })
        let leaving = Dictionary(uniqueKeysWithValues: year.leaving(from: 47).map { ($0.bird.scientific, $0.week) })
        #expect((10...15).contains(try #require(arriving["Hirundo rustica"])))      // Barn Swallow: late March to April
        #expect((13...17).contains(try #require(arriving["Icterus galbula"])))      // Baltimore Oriole: late April
        #expect((14...20).contains(try #require(leaving["Junco hyemalis"])))        // Dark-eyed Junco: gone by May
        #expect(arriving["Turdus migratorius"] == nil && leaving["Cardinalis cardinalis"] == nil)
        print("season \(choice): \(year.birds.count) come and go, \(year.allYear) all year, now \(year.counts[47]); first: "
              + year.arriving(from: 47).prefix(8).map { "\($0.bird.common) \(SeasonYear.when($0.week))" }.joined(separator: ", "))
    }
}
