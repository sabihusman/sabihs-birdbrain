import Foundation
import SwiftData
import Testing
@testable import Birdbrain

/// Members' species clips (#187): the rules against the web app's own output (`clips.json` from
/// scripts/export-ios-fixtures.mts; src/species/clips.ts, clip-layout.ts), the raw ring, and the store's
/// replace-if-higher rule with the files it keeps.
struct ClipsTests {
    struct Web: Decodable {
        struct S: Decodable { let start: Double; let end: Double }
        struct W: Decodable { let offsetSec: Double; let confidence: Double }
        struct T: Decodable { let startSec: Double; let confidence: Double }
        struct Range: Decodable { let focus: S; let available: S; let range: S }
        struct Focus: Decodable { let windows: [W]; let focus: S }
        struct InClip: Decodable { let windows: [T]; let range: S; let out: [W] }
        struct Why: Decodable { let offsetSec: Double; let confidence: Double; let known: Bool }
        struct Span: Decodable { let startSec: Double; let endSec: Double; let label: String }
        struct Clip: Decodable { let windows: [W]?; let durationSec: Double; let confidence: Double; let why: Why; let spans: [Span]?; let describe: String }
        struct Replace: Decodable { let existing: Double?; let candidate: Double; let replace: Bool }
        let meaning: String
        let ranges: [Range]
        let focuses: [Focus]
        let inClip: [InClip]
        let clips: [Clip]
        let replace: [Replace]
    }

    static func web() throws -> Web {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "clips", withExtension: "json"))
        return try JSONDecoder().decode(Web.self, from: Data(contentsOf: url))
    }

    @Test func rulesMatchTheWebApp() throws {
        let web = try Self.web()
        #expect(Clips.windowMeaning == web.meaning)
        for r in web.ranges {
            let ours = Clips.range(focus: .init(start: r.focus.start, end: r.focus.end), available: .init(start: r.available.start, end: r.available.end))
            #expect(ours == .init(start: r.range.start, end: r.range.end), "\(r.focus) in \(r.available)")
        }
        for f in web.focuses {
            #expect(Clips.focus(f.windows.map { ($0.offsetSec, $0.confidence) }) == .init(start: f.focus.start, end: f.focus.end))
        }
        #expect(Clips.focus([]) == nil)
        for c in web.inClip {
            let ours = Clips.windowsInClip(c.windows.map { ($0.startSec, $0.confidence) }, range: .init(start: c.range.start, end: c.range.end))
            #expect(ours == c.out.map { Clips.Window(offsetSec: $0.offsetSec, confidence: $0.confidence) })
        }
        for c in web.clips {
            let windows = c.windows?.map { Clips.Window(offsetSec: $0.offsetSec, confidence: $0.confidence) }
            let why = Clips.whyWindow(windows: windows, durationSec: c.durationSec, confidence: c.confidence)
            #expect(why.offsetSec == c.why.offsetSec && why.confidence == c.why.confidence && why.known == c.why.known)
            let spans = Clips.outlines(windows: windows, durationSec: c.durationSec)
            #expect(spans?.map(\.start) == c.spans?.map(\.startSec) && spans?.map(\.end) == c.spans?.map(\.endSec)
                    && spans?.map(\.label) == c.spans?.map(\.label))
            #expect(Clips.describe(windows) == c.describe)
        }
        for r in web.replace { #expect(Clips.shouldReplace(existing: r.existing, candidate: r.candidate) == r.replace) }
    }

    @Test func theRingKeepsTheLastSeconds() {
        var ring = LiveRing(seconds: 1, sampleRate: 10)
        ring.push((0..<7).map(Float.init))
        #expect(ring.start == 0 && ring.end == 7)
        #expect(ring.slice(from: 2, count: 3) == [2, 3, 4])
        ring.push((7..<15).map(Float.init))
        #expect(ring.start == 5 && ring.end == 15)
        #expect(ring.slice(from: 4, count: 2) == nil) // Gone.
        #expect(ring.slice(from: 13, count: 3) == nil) // Not yet.
        #expect(ring.slice(from: 5, count: 10) == (5..<15).map(Float.init))
        ring.push((15..<40).map(Float.init)) // Longer than the ring: still counted.
        #expect(ring.end == 40 && ring.slice(from: 30, count: 10) == (30..<40).map(Float.init))
        ring.reset()
        #expect(ring.end == 0)
    }

    @Test func oneClipPerBirdReplacedOnlyByABetterOne() throws {
        let store = try SightingStore.inMemory()
        let robin = Species(index: 1, scientific: "Erithacus rubecula", common: "European Robin")
        func offer(_ confidence: Double, seconds: Int = 10) throws -> Bool {
            try store.offerClip(.init(species: robin, confidence: confidence, time: .now, position: nil, source: "live", recordingId: nil,
                                      windows: [.init(offsetSec: 3.5, confidence: confidence)],
                                      samples: [Float](repeating: 0.1, count: seconds * BirdNETAudio.sampleRate)))
        }
        #expect(try offer(0.7))
        let first = try #require(store.clip(for: robin.scientific))
        let firstFile = first.fileURL
        #expect(FileManager.default.fileExists(atPath: firstFile.path) && first.durationSec == 10)
        #expect(try !offer(0.7)) // Equal keeps the older one.
        #expect(try !offer(0.6))
        #expect(try offer(0.8, seconds: 8))
        let second = try #require(store.clip(for: robin.scientific))
        #expect(second.confidence == 0.8 && second.durationSec == 8 && second.windows == [.init(offsetSec: 3.5, confidence: 0.8)])
        #expect(!FileManager.default.fileExists(atPath: firstFile.path)) // The old file went with it.
        #expect(try store.context.fetchCount(FetchDescriptor<SpeciesClipRecord>()) == 1)

        // "Remove from my birds" takes it too, and says so.
        try store.saveLive([.init(species: robin, confidence: 0.8)], time: .now, position: nil, sessionId: "a", model: "v3.0")
        let plan = try store.removeSpecies(robin.scientific, dryRun: true)
        #expect(plan.speciesClip)
        #expect(RemoveBirds.lines(plan)[0] == "Takes away 1 sighting and its sound clip on this phone, for example after a bird video played nearby.")
        try store.removeSpecies(robin.scientific)
        #expect(store.clip(for: robin.scientific) == nil && !FileManager.default.fileExists(atPath: second.fileURL.path))
    }
}
