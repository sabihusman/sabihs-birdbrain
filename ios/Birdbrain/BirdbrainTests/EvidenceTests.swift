import Foundation
import SwiftData
import Testing
@testable import Birdbrain

/// "How sure is it?" (DECISIONS.md #220): the witnesses, the verdict in words and the doubts.
struct EvidenceTests {
    private let hawk = "Buteo lineatus", jay = "Cyanocitta cristata", robin = "Turdus migratorius"
    private let clear = Evidence.Sound(best: 0.93, windows: 6, times: 3), faint = Evidence.Sound(best: 0.82, windows: 1, times: 1)
    private func reports(_ places: Int, listed: Bool = true, more: Bool = false) -> Evidence.Reports {
        .init(listed: listed, places: places, more: more, latest: places > 0 ? "2026-12-20" : nil, days: 30, km: 50, url: "https://ebird.org")
    }
    private func evidence(_ s: Evidence.Sound, _ chance: Float?, _ r: Evidence.Reports? = nil, _ d: [Evidence.Doubt] = []) -> Evidence {
        .init(sound: s, chance: chance, reports: r, doubts: d)
    }
    private func at(_ s: TimeInterval, _ length: TimeInterval = 3) -> ClosedRange<Date> {
        let t = Date(timeIntervalSince1970: 1_798_000_000 + s)
        return t...t.addingTimeInterval(length)
    }
    private func doubts(_ bird: String, heard: [String: [ClosedRange<Date>]] = [:], rivals: [String: Float] = [:], here: Bool = true) -> [Evidence.Doubt] {
        Evidence.doubts(for: bird, calls: [at(100), at(400)], heard: heard, rivals: rivals, name: { $0 }, here: { _ in here })
    }

    @Test func theVerdictInWords() {
        #expect(evidence(clear, 0.6, reports(4)).headline == "Three witnesses agree")
        #expect(evidence(clear, 0.6).headline == "Two witnesses agree")
        #expect(evidence(clear, nil).headline == "Only the sound to go on")
        #expect(evidence(clear, 0.1).headline == "The sound fits, and it could be here")
        #expect(evidence(clear, 0.01, reports(3)).headline == "The sound fits, the place doesn’t")
        #expect(evidence(clear, 0.6, reports(0)).headline == "The sound fits, but nobody reported it")
        #expect(evidence(clear, 0.6, reports(0, listed: false)).headline == "Two witnesses agree") // not known is not "none"
        #expect(evidence(faint, 0.9, reports(9)).headline == "Heard once so far") // the place alone never makes a bird sure
        #expect(evidence(.init(best: 0.62, windows: 3, times: 2), 0.9).headline == "Not clear yet")
        let doubt = Evidence.Doubt(kind: .copied, scientific: jay, text: "")
        #expect(evidence(clear, 0.6, nil, [doubt]).headline == "Two witnesses agree, with one doubt")
        #expect(evidence(clear, nil, nil, [doubt]).headline == "The sound fits, with a doubt")
        #expect(evidence(clear, 0.6, nil, [.init(kind: .tip, scientific: jay, text: "")]).headline == "Two witnesses agree")
    }

    @Test func whatEachWitnessSays() {
        #expect(evidence(clear, 0.6).soundLine == "Heard 3 separate times. A clear match.")
        #expect(evidence(faint, 0.6).soundLine == "Heard once. Not yet a clear match.")
        #expect(evidence(clear, 0.6).placeLine(when: "this week") == "Expected here this week.")
        #expect(evidence(clear, 0.1).place == .weak && evidence(clear, 0.02).place == .no && evidence(clear, nil).place == .unknown)
        #expect(Evidence.percent(0.998) == "99%" && Evidence.percent(0.914) == "91%")
        #expect(Evidence.reportsLine(reports(4), day: { $0 }) == "Reported from 4 places within 50 km, last on 2026-12-20.")
        #expect(Evidence.reportsLine(reports(15, more: true), day: { $0 }).hasPrefix("Reported from 15 or more places"))
        #expect(Evidence.reportsLine(reports(0)) == "No reports within 50 km in the last 30 days.")
        #expect(Evidence.reportsLine(reports(0, listed: false)).hasPrefix("eBird knows this bird by another name"))
    }

    @Test func aCopycatNearbyIsADoubt() throws {
        let near = doubts(hawk, heard: [jay: [at(60)]])
        #expect(near.count == 1 && near[0].kind == .copied)
        #expect(near[0].text == "Blue Jays copy this bird’s call, and one was heard within 1 min of it.")
        #expect(doubts(hawk, heard: [jay: [at(101)]])[0].text.hasSuffix("heard at the same time."))
        #expect(doubts(hawk, heard: [jay: [at(400 + 1300)]])[0].kind == .tip) // twenty minutes later
        #expect(doubts(hawk, here: false).isEmpty)
        #expect(doubts("Passer montanus", heard: [jay: [at(60)]]).isEmpty)
    }

    @Test func aLookAlikeInTheSameSoundIsADoubt() {
        let house = "Haemorhous mexicanus", purple = "Haemorhous purpureus"
        let d = doubts(purple, rivals: [house: 0.31])
        #expect(d.count == 1 && d[0].kind == .rival && d[0].text.contains("(31%)"))
        #expect(doubts(purple, rivals: [house: 0.05])[0].kind == .tip)
        #expect(doubts(robin).count == 2) // never a wall of tips
    }

    @Test func theTableUsesNamesBirdNETKnows() throws {
        let url = try #require(Bundle.main.url(forResource: "birdnet-v3.0-labels", withExtension: "json"))
        let known = Set(try Species.v3List(labelsJSON: Data(contentsOf: url)).species.filter(\.isBird).map(\.scientific))
        for m in SoundAlikes.mimics { #expect(known.isSuperset(of: m.copies.union([m.scientific])) && !m.copies.contains(m.scientific)) }
        for p in SoundAlikes.pairs { #expect(known.isSuperset(of: p.birds) && p.birds.count == 2, "\(p.birds)") }
        #expect(Set(SoundAlikes.pairs.map(\.birds)).count == SoundAlikes.pairs.count)
    }

    @Test func readsTheServersAnswer() throws {
        let json = #"{"listed":true,"places":3,"more":false,"latest":"2026-12-20","days":30,"km":50,"url":"https://ebird.org/species/reshaw"}"#
        let r = try JSONDecoder().decode(Evidence.Reports.self, from: Data(json.utf8))
        #expect(r.places == 3 && r.stand == .yes && Evidence.day("nonsense") == "nonsense")
    }
}

/// "How sure?" on a recording's bird (#226) opens the sighting its window belongs to, not the bird's other ones.
@MainActor struct HowSureFromARecordingTests {
    @Test func findsTheSightingOfThatWindow() throws {
        let store = try SightingStore.inMemory(), t0 = Date(timeIntervalSince1970: 1_798_000_000)
        func record(_ after: TimeInterval, recording: String?, session: String) -> DetectionRecord {
            let d = DetectionRecord(time: t0 + after, scientific: "A a", common: "Alpha", confidence: 0.8, position: nil,
                                    recordingId: recording, offsetSec: nil, sessionId: session, model: "v3.0")
            store.context.insert(d)
            return d
        }
        let first = SightingRecord(from: record(0, recording: "best", session: "a"))
        _ = record(3, recording: "clip", session: "a")
        first.lastTime = t0 + 3
        let later = SightingRecord(from: record(7200, recording: "other", session: "b"))
        store.context.insert(first)
        store.context.insert(later)
        try store.context.save()
        #expect(store.sighting(of: "A a", in: "clip")?.id == first.id) // not the sighting's own best clip
        #expect(store.sighting(of: "A a", in: "other")?.id == later.id)
        #expect(store.sighting(of: "B b", in: "clip") == nil && store.sighting(of: "A a", in: "none") == nil)
    }
}
