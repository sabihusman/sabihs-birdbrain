import Foundation
import SwiftUI
import Testing
@testable import Birdbrain

/// Which birds sit on the tree of voices, and where (DECISIONS.md #216).
struct TreeOfVoicesTests {
    private let noon = Date(timeIntervalSince1970: 1_766_000_000)
    private func bird(_ i: Int, _ chance: Float, _ kind: String = "Warbler") -> TreeOfVoices.Expected {
        .init(scientific: "Avis n\(i)", common: "Bird\(i) \(kind)", chance: chance)
    }
    private var many: [TreeOfVoices.Expected] {
        (0..<80).map { bird($0, 1 - Float($0) * 0.009) } + (80..<90).map { bird($0, 0.3, "Goose") }
    }
    private func voice(_ i: Int, after minutes: Double, _ kind: String = "Warbler") -> TreeOfVoices.Heard {
        let t = noon.addingTimeInterval(minutes * 60)
        return .init(scientific: "Avis n\(i)", common: "Bird\(i) \(kind)", first: t, last: t, best: 0.8)
    }

    @Test func expectsOnlyLikelyBirdsMostLikelyFirst() {
        let species = [Species(index: 0, scientific: "A a", common: "Alpha"), Species(index: 1, scientific: "B b", common: "Beta"),
                       Species(index: 2, scientific: "C c", common: "Frog", isBird: false), Species(index: 3, scientific: "D d", common: "Delta"),
                       Species(index: 9, scientific: "E e", common: "Beyond the scores")]
        func year(_ now: [Float], rename: (Species) -> Species = { $0 }) -> SeasonYear {
            SeasonYear.build([[Float]](repeating: now, count: 48), species: species, rename: rename)
        }
        let got = year([0.25, 0.9, 1, 0.24]).expected(0)
        #expect(got.map(\.common) == ["Beta", "Alpha"] && got.map(\.chance) == [0.9, 0.25])
        // Two of V2.4's birds under one V3.0 name count once.
        #expect(year([0.5, 0.9, 1, 0.2]) { Species(index: $0.index, scientific: "R r", common: "Redpoll") }.expected(0).count == 1)
    }

    /// A bird well past its best weeks is not expected, even above 25% (#236).
    @Test func aBirdThatHasLeftIsNotOnTheTree() {
        let species = [Species(index: 0, scientific: "S s", common: "Swallow"), Species(index: 1, scientific: "R r", common: "Robin")]
        let year = SeasonYear.build((0..<48).map { w in [(12..<38).contains(w) ? 0.99 : (38..<44).contains(w) ? 0.6 : 0.02, 0.9] }, species: species)
        #expect(year.expected(20).map(\.common) == ["Swallow", "Robin"])
        #expect(year.expected(40).map(\.common) == ["Robin"])
        #expect(year.counts[37] == 2 && year.counts[40] == 1 && year.allYear == 1)
    }

    @Test func everyPlaceIsTakenOnceAndGeeseStayOnTheGround() {
        let birds = TreeOfVoices.perched(expected: many, heard: [], day: "2026-12-29")
        #expect(birds.map(\.spot) == Array(0..<(TreeOfVoices.branches + TreeOfVoices.ground)))
        #expect(Set(birds.map(\.id)).count == birds.count)
        #expect(birds.filter { $0.common.hasSuffix("Goose") }.map(\.spot) == [12, 13])
        #expect(birds == TreeOfVoices.perched(expected: many, heard: [], day: "2026-12-29"))
        #expect(birds.map(\.id) != TreeOfVoices.perched(expected: many, heard: [], day: "2026-12-30").map(\.id))
        #expect(TreeOfVoicesView.spots.count == TreeOfVoices.branches + TreeOfVoices.ground)
    }

    @Test func aHeardBirdTakesAPalePlaceAndNobodyElseMoves() {
        let day = "2026-12-29"
        var before = TreeOfVoices.perched(expected: many, heard: [], day: day)
        // Birds heard one after another, some on the tree and some not expected at all.
        var heard: [TreeOfVoices.Heard] = []
        for (n, i) in [200, 3, 201, 70, 202, 8].enumerated() {
            heard.append(voice(i, after: Double(n)))
            let after = TreeOfVoices.perched(expected: many, heard: heard, day: day)
            #expect(after.first { $0.scientific == "Avis n\(i)" }?.heard != nil)
            #expect(zip(before, after).filter { $0.id != $1.id }.count <= 1)
            #expect(after.count { $0.heard != nil } == n + 1)
            before = after
        }
        #expect(before.first { $0.scientific == "Avis n200" }?.chance == nil)
    }

    @Test func aFullTreeKeepsTheNewestVoices() {
        let heard = (100..<115).map { voice($0, after: Double($0)) }
        let birds = TreeOfVoices.perched(expected: many, heard: heard, day: "d").filter { $0.spot < TreeOfVoices.branches }
        #expect(birds.count == 12 && birds.allSatisfy { $0.heard != nil })
        #expect(birds.contains { $0.scientific == "Avis n114" } && !birds.contains { $0.scientific == "Avis n100" })
        // Without a location only the heard birds sit there.
        #expect(TreeOfVoices.perched(expected: [], heard: [voice(1, after: 0)], day: "d").map(\.spot) == [0])
    }

    @Test func todaysSightingsBecomeOneVoicePerBird() {
        let start = noon.addingTimeInterval(-3600)
        let got = TreeOfVoices.heard([
            ("B b", "Beta", noon, noon.addingTimeInterval(60), 0.7),
            ("A a", "Alpha", start.addingTimeInterval(-600), start.addingTimeInterval(60), 0.6), // over midnight
            ("B b", "Beta", noon.addingTimeInterval(600), noon.addingTimeInterval(900), 0.9),
            ("C c", "Gamma", start.addingTimeInterval(-900), start.addingTimeInterval(-600), 0.9), // yesterday
            ("Canis lupus", "Dog", noon, noon, 0.9), ("Engine", "Engine", noon, noon, 0.9),
        ], since: start, nonBirds: ["Canis lupus"])
        #expect(got.map(\.common) == ["Alpha", "Beta"])
        #expect(got[0].first == start)
        #expect(got[1].best == 0.9 && got[1].last == noon.addingTimeInterval(900))
    }

    /// "best 84%" stands beside "How sure is it?" (#226), so the line above it no longer says it; an unheard bird has neither.
    @Test func theCardsLines() {
        let heard = TreeOfVoices.Heard(scientific: "A a", common: "Alpha", first: noon, last: noon, best: 0.84)
        let bird = TreeOfVoices.Perched(spot: 0, scientific: "A a", common: "Alpha", chance: 0.6, heard: heard)
        #expect(TreeOfVoices.best(bird) == "best 84%")
        #expect(TreeOfVoices.line(bird, calling: true, everHeard: true) == "Calling now")
        #expect(!TreeOfVoices.line(bird, calling: false, everHeard: true).contains("best"))
        let expected = TreeOfVoices.Perched(spot: 0, scientific: "A a", common: "Alpha", chance: 0.6, heard: nil)
        #expect(TreeOfVoices.best(expected) == nil)
    }

    @Test func wordsShapesAndSeasons() {
        #expect(TreeOfVoices.headline(heard: 0, expected: 81) == ("No birds\nheard today", "81 kinds likely nearby"))
        #expect(TreeOfVoices.headline(heard: 1, expected: 0) == ("1 bird\nheard today", nil))
        #expect(TreeOfVoices.headline(heard: 6, expected: 214).0 == "6 birds\nheard today")
        // A bird only expected is never worded as found, and shows no percentage (#239).
        let downy = TreeOfVoices.Perched(spot: 0, scientific: "A a", common: "Alpha", chance: 0.999, heard: nil)
        #expect(TreeOfVoices.label(downy) == "Not heard today · Listen for it")
        #expect(TreeOfVoices.line(downy, calling: false, everHeard: true) == "Very likely nearby this week.")
        #expect(TreeOfVoices.line(downy, calling: false, everHeard: false).hasSuffix("New to your list."))
        #expect(TreeOfVoices.likelyText(0.4) == "It may be nearby this week.")
        #expect(BirdShape.of("Eastern Screech-Owl") == .owl && BirdShape.of("Common Nighthawk") == .songbird)
        #expect(BirdShape.of("Red-tailed Hawk") == .raptor && BirdShape.of("Canada Goose") == .goose && BirdShape.of("Mallard").onGround)
        #expect(TreeOfVoices.Season.of(month: 12, latitude: 41.6) == .winter)
        #expect(TreeOfVoices.Season.of(month: 12, latitude: -33.9) == .summer)
        #expect(TreeOfVoices.Season.of(month: 4, latitude: -33.9) == .autumn)
        #expect(TreeOfVoices.Season.of(month: 1, latitude: 1.3) == .summer)
    }

    /// A misspelt name would leave a painted bird in the species colour, unnoticed.
    @Test func everyPaintedBirdIsInTheModelsList() throws {
        let url = try #require(Bundle.main.url(forResource: BirdNETV3Classifier.labelsName, withExtension: "json"))
        let list = try Species.v3List(labelsJSON: Data(contentsOf: url)).species
        let birds = Set(list.filter(\.isBird).map(\.scientific))
        #expect(Plumage.painted.keys.filter { !birds.contains($0) } == [])
    }

    @Test func outlinesParse() {
        #expect(SVG.path("M0 0 L10 0 C10 5 5 10 0 10 Z").boundingRect.width >= 9.9)
        for (shape, parts) in SVG.silhouette { #expect(parts.allSatisfy { !$0.isEmpty }, "\(shape)") }
    }
}
