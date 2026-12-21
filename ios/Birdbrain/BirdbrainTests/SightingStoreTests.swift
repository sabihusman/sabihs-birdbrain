import Foundation
import SwiftData
import Testing
@testable import Birdbrain

/// Saving as the web app does (src/species/sightings.ts, src/app/autoclip.ts, src/audio/wav.ts; DECISIONS.md #152).
@MainActor
struct SightingStoreTests {
    private let robin = Species(index: 1, scientific: "Erithacus rubecula", common: "European Robin")
    private let wren = Species(index: 2, scientific: "Nannus troglodytes", common: "Eurasian Wren")
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let here = Position(latitude: 52.5, longitude: 13.4, accuracy: 900, fixTime: Date(timeIntervalSince1970: 1_799_999_990))

    private func allSightings(_ store: SightingStore) throws -> [SightingRecord] {
        try store.context.fetch(FetchDescriptor<SightingRecord>(sortBy: [SortDescriptor(\.firstTime)]))
    }

    @Test func windowsWithin30sMergeIntoOneSighting() throws {
        let store = try SightingStore.inMemory()
        for (dt, c) in [(0.0, 0.7), (1.5, 0.9), (20, 0.65)] {
            try store.saveLive([.init(species: robin, confidence: c)], time: t0 + dt, position: here, sessionId: "a", model: "v3.0")
        }
        let s = try allSightings(store)
        #expect(s.count == 1)
        #expect(s[0].hits == 3)
        #expect(s[0].peakConfidence == 0.9)
        #expect(s[0].firstTime == t0 && s[0].lastTime == t0 + 20)
        #expect(try store.detections(of: s[0]).count == 3)
    }

    @Test func aGapOver30sStartsANewSighting() throws {
        let store = try SightingStore.inMemory()
        try store.saveLive([.init(species: robin, confidence: 0.7)], time: t0, position: nil, sessionId: "a", model: "v3.0")
        try store.saveLive([.init(species: robin, confidence: 0.7)], time: t0 + 31, position: nil, sessionId: "a", model: "v3.0")
        #expect(try allSightings(store).count == 2)
    }

    @Test func liveListeningIsOneStreamAcrossSessions() throws {
        let store = try SightingStore.inMemory()
        try store.saveLive([.init(species: robin, confidence: 0.7)], time: t0, position: nil, sessionId: "a", model: "v3.0")
        try store.saveLive([.init(species: robin, confidence: 0.8)], time: t0 + 10, position: nil, sessionId: "b", model: "v3.0")
        #expect(try allSightings(store).count == 1)
    }

    @Test func eachSpeciesHasItsOwnSighting() throws {
        let store = try SightingStore.inMemory()
        try store.saveLive([.init(species: robin, confidence: 0.7), .init(species: wren, confidence: 0.8)],
                           time: t0, position: here, sessionId: "a", model: "v3.0")
        #expect(try allSightings(store).map(\.common).sorted() == ["Eurasian Wren", "European Robin"])
    }

    @Test func thePeakWindowGivesPositionAndRecording() throws {
        let store = try SightingStore.inMemory()
        try store.saveLive([.init(species: robin, confidence: 0.7)], time: t0, position: nil, sessionId: "a", model: "v3.0")
        var s = try allSightings(store)[0]
        #expect(!s.hasPosition)
        // A weaker window with a position fills the missing position, not the peak.
        try store.saveLive([.init(species: robin, confidence: 0.65)], time: t0 + 2, position: here, sessionId: "a", model: "v3.0")
        s = try allSightings(store)[0]
        #expect(s.latitude == 52.5 && s.peakConfidence == 0.7 && s.fixTime == here.fixTime)
        // A stronger window with a clip becomes the peak and brings its recording.
        try store.saveLive([.init(species: robin, confidence: 0.95)], time: t0 + 4, position: here, sessionId: "a", model: "v3.0",
                           clip: ([Float](repeating: 0.1, count: 48_000), "Detection window: European Robin"))
        s = try allSightings(store)[0]
        #expect(s.peakConfidence == 0.95 && s.recordingId != nil && s.offsetSec == 0)
        let rec = try #require(store.recording(id: s.recordingId))
        #expect(rec.name == "Detection window: European Robin" && rec.durationSec == 1 && rec.source == "autoclip")
        #expect(FileManager.default.fileExists(atPath: rec.fileURL.path))
        try? FileManager.default.removeItem(at: rec.fileURL)
    }

    @Test func soundOnlyMarksTheWholeSighting() throws {
        let store = try SightingStore.inMemory()
        try store.saveLive([.init(species: robin, confidence: 0.7)], time: t0, position: here, sessionId: "a", model: "v3.0")
        try store.saveLive([.init(species: robin, confidence: 0.7, soundOnly: true)], time: t0 + 3, position: here, sessionId: "a", model: "v3.0")
        #expect(try allSightings(store)[0].soundOnly)
    }

    @Test func deletingASightingRemovesItsWindowsAndSound() throws {
        let store = try SightingStore.inMemory()
        try store.saveLive([.init(species: robin, confidence: 0.9)], time: t0, position: here, sessionId: "a", model: "v3.0",
                           clip: ([Float](repeating: 0, count: 4_800), "Detection window: European Robin"))
        let s = try allSightings(store)[0]
        let file = try #require(store.recording(id: s.recordingId)).fileURL
        try store.delete(s)
        #expect(try allSightings(store).isEmpty)
        #expect(try store.context.fetchCount(FetchDescriptor<DetectionRecord>()) == 0)
        #expect(try store.context.fetchCount(FetchDescriptor<RecordingRecord>()) == 0)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// Deleting a day (#168): that day's sightings, recordings and windows go; other days stay, and a sighting that ran
    /// past midnight keeps its later windows.
    /// Settings › "Delete all recordings and detections" (#177): everything goes, sound files too.
    @Test func deletingEverything() throws {
        let store = try SightingStore.inMemory()
        let clip = ([Float](repeating: 0, count: 4_800), "Detection window: European Robin")
        try store.saveLive([.init(species: robin, confidence: 0.9)], time: t0, position: here, sessionId: "a", model: "v3.0", clip: clip)
        try store.saveLive([.init(species: wren, confidence: 0.7)], time: t0 + 100, position: nil, sessionId: "a", model: "v3.0")
        let file = try #require(try store.context.fetch(FetchDescriptor<RecordingRecord>()).first).fileURL
        let before = try store.totals()
        #expect(before.sightings == 2 && before.windows == 2 && before.recordings == 1 && before.bytes > 0)
        try store.deleteAll()
        #expect(try store.totals() == .init())
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// "Remove from my birds" (#179): every window and sighting of the bird, its auto-saved clips with no other bird;
    /// a clip shared with another bird, a "● Record" recording and the other bird stay.
    @Test func removingOneBird() throws {
        let store = try SightingStore.inMemory()
        let clip = ([Float](repeating: 0, count: 4_800), "Detection window: European Robin")
        // A robin alone with its clip, then robin and wren in one window with a clip, then a robin later in a recording.
        try store.saveLive([.init(species: robin, confidence: 0.9)], time: t0, position: here, sessionId: "a", model: "v3.0", clip: clip)
        try store.saveLive([.init(species: robin, confidence: 0.8), .init(species: wren, confidence: 0.7)], time: t0 + 10,
                           position: here, sessionId: "a", model: "v3.0", clip: clip)
        let rec = try store.saveRecording([Float](repeating: 0, count: 4_800), name: "Mine", time: t0 + 600, position: nil, source: "mic")
        try store.saveDetections([.init(species: robin, confidence: 0.85)], time: t0 + 600, position: nil, sessionId: rec.id,
                                 model: "v3.0", source: "mic", recordingId: rec.id, offsetSec: 0)
        let files = try store.context.fetch(FetchDescriptor<RecordingRecord>())
        let alone = try #require(files.first { $0.createdAt == t0 }), shared = try #require(files.first { $0.createdAt == t0 + 10 })

        let plan = try store.removeSpecies(robin.scientific, dryRun: true)
        #expect(plan == .init(detections: 3, sightings: 2, autoClips: 1))
        #expect(try store.totals().windows == 4) // A count changes nothing.
        #expect(RemoveBirds.title("European Robin") == "Remove the European Robin from your birds?")
        #expect(RemoveBirds.lines(plan)[0] == "Takes away 2 sightings and 1 auto-saved clip on this phone, for example after a bird video played nearby.")
        #expect(RemoveBirds.lines(.init(detections: 1, sightings: 1))[0] == "Takes away 1 sighting on this phone, for example after a bird video played nearby.")

        #expect(try store.removeSpecies(robin.scientific) == plan)
        let sightings = try store.context.fetch(FetchDescriptor<SightingRecord>())
        #expect(sightings.map(\.scientific) == [wren.scientific])
        #expect(try store.context.fetch(FetchDescriptor<DetectionRecord>()).allSatisfy { $0.scientific == wren.scientific })
        let left = Set(try store.context.fetch(FetchDescriptor<RecordingRecord>()).map(\.id))
        #expect(left == [shared.id, rec.id])
        #expect(!FileManager.default.fileExists(atPath: alone.fileURL.path))
        #expect(FileManager.default.fileExists(atPath: shared.fileURL.path))
        #expect(try store.removeSpecies(robin.scientific, dryRun: true) == .init())
        #expect(RemoveBirds.done(plan) == "Removed 2 sightings and 1 auto-saved clip.")
        #expect(RemoveBirds.listNames(["a", "b", "c"]) == "a, b and c")
    }

    /// Deleting a recording with "the rest of that listen's birds" (#195): the same birds' other windows in that listen
    /// go, with auto-saved clips left empty; another bird's clip, another listen and a "● Record" recording stay.
    @Test func deletingTheRestOfAListen() throws {
        let store = try SightingStore.inMemory()
        let clip = ([Float](repeating: 0, count: 4_800), "Detection window: European Robin")
        try store.saveLive([.init(species: robin, confidence: 0.9)], time: t0, position: here, sessionId: "a", model: "v3.0", clip: clip)
        try store.saveLive([.init(species: robin, confidence: 0.8), .init(species: wren, confidence: 0.7)], time: t0 + 10,
                           position: here, sessionId: "a", model: "v3.0", clip: clip)
        try store.saveLive([.init(species: robin, confidence: 0.6)], time: t0 + 20, position: here, sessionId: "a", model: "v3.0", clip: clip)
        try store.saveLive([.init(species: robin, confidence: 0.9)], time: t0 + 5_000, position: here, sessionId: "b", model: "v3.0")
        let mine = try store.saveRecording([Float](repeating: 0, count: 4_800), name: "Mine", time: t0 + 600, position: nil, source: "mic")
        try store.saveDetections([.init(species: robin, confidence: 0.85)], time: t0 + 600, position: nil, sessionId: mine.id,
                                 model: "v3.0", source: "mic", recordingId: mine.id, offsetSec: 0)
        let files = try store.context.fetch(FetchDescriptor<RecordingRecord>())
        let first = try #require(files.first { $0.createdAt == t0 }), shared = try #require(files.first { $0.createdAt == t0 + 10 })
        let last = try #require(files.first { $0.createdAt == t0 + 20 })

        // A recording made with "● Record" has no listen behind it.
        #expect(try store.removeListenBirds(mine, dryRun: true).plan == .init())
        let (plan, birds) = try store.removeListenBirds(first, dryRun: true)
        #expect(plan == .init(detections: 2, sightings: 0, autoClips: 1))
        #expect(birds == ["European Robin"])
        #expect(try store.totals().windows == 6) // A count changes nothing.
        #expect(RemoveBirds.listenLines(plan, birds: birds) == [
            "The same listen heard the European Robin 2 more times, with 1 auto-saved clip.",
            "If they were not real birds (a video or a recording playing nearby), remove them too.",
        ])
        #expect(RemoveBirds.listenBoth(["European Robin", "Wren"]) == "Delete it and the rest of that listen’s European Robin and Wren")

        try store.removeListenBirds(first)
        try store.delete(first, keepBirds: false)
        let robins = try store.context.fetch(FetchDescriptor<DetectionRecord>()).filter { $0.scientific == robin.scientific }
        #expect(Set(robins.map(\.sessionId)) == ["b", mine.id])
        #expect(try allSightings(store).filter { $0.scientific == wren.scientific }.count == 1)
        #expect(Set(try store.context.fetch(FetchDescriptor<RecordingRecord>()).map(\.id)) == [shared.id, mine.id])
        #expect(!FileManager.default.fileExists(atPath: last.fileURL.path))
        #expect(try store.removeListenBirds(shared, dryRun: true).plan == .init())
    }

    /// The web app's words for the listen choice (src/ui/remove-birds-text.ts).
    @Test func listenWordsMatchTheWebApp() throws {
        let web = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../src/ui/remove-birds-text.ts").standardized, encoding: .utf8)
        for s in ["more time", "If they were not real birds (a video or a recording playing nearby), remove them too.",
                  "Delete it and the rest of that listen’s ", "'a sound clip'", "The same listen heard the "] {
            #expect(web.contains(s), "\(s)")
        }
    }

    @Test func deletingADayLeavesOtherDays() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let midnight = utc.startOfDay(for: t0).addingTimeInterval(86_400)
        let store = try SightingStore.inMemory()
        let clip = ([Float](repeating: 0, count: 4_800), "Detection window: European Robin")
        try store.saveLive([.init(species: robin, confidence: 0.9)], time: t0, position: here, sessionId: "a", model: "v3.0", clip: clip)
        try store.saveLive([.init(species: wren, confidence: 0.7)], time: t0 + 100, position: here, sessionId: "a", model: "v3.0")
        // A wren sighting across midnight: one window before, one after.
        try store.saveLive([.init(species: wren, confidence: 0.6)], time: midnight - 10, position: nil, sessionId: "b", model: "v3.0")
        try store.saveLive([.init(species: wren, confidence: 0.8)], time: midnight + 5, position: nil, sessionId: "b", model: "v3.0")
        try store.saveLive([.init(species: robin, confidence: 0.9)], time: midnight + 3_600, position: here, sessionId: "c", model: "v3.0", clip: clip)
        let file = try #require(try store.context.fetch(FetchDescriptor<RecordingRecord>()).first { utc.isDate($0.createdAt, inSameDayAs: t0) }).fileURL

        #expect(try store.contents(of: t0, calendar: utc) == .init(sightings: 2, recordings: 1))
        #expect(try store.deleteDay(t0, calendar: utc) == .init(sightings: 2, recordings: 1))

        #expect(try store.contents(of: t0, calendar: utc).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let left = try allSightings(store)
        #expect(left.count == 2)
        let wrenLeft = try #require(left.first { $0.scientific == wren.scientific })
        #expect(wrenLeft.firstTime == midnight + 5 && wrenLeft.hits == 1 && wrenLeft.peakConfidence == 0.8)
        #expect(try store.context.fetchCount(FetchDescriptor<DetectionRecord>()) == 2)
        #expect(try store.context.fetchCount(FetchDescriptor<RecordingRecord>()) == 1)
    }

    @Test func detectionsCarryTheModelAndPosition() throws {
        let store = try SightingStore.inMemory()
        let saved = try store.saveLive([.init(species: robin, confidence: 0.7)], time: t0, position: here, sessionId: "a", model: "v3.0")
        #expect(saved[0].model == "v3.0" && saved[0].source == "live" && saved[0].accuracy == 900)
        #expect(saved[0].sightingId != nil)
    }
}

/// `shouldAutoSaveClip` (src/app/autoclip.ts).
struct AutoClipTests {
    private let t = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func rules() {
        #expect(!SightingRules.shouldAutoSaveClip(last: nil, confidence: 0.5, minConfidence: 0.6, now: t))
        #expect(SightingRules.shouldAutoSaveClip(last: nil, confidence: 0.6, minConfidence: 0.6, now: t))
        // Better, but within 30 s of the last clip: overlapping windows of one call.
        #expect(!SightingRules.shouldAutoSaveClip(last: (t, 0.7), confidence: 0.9, minConfidence: 0.6, now: t + 29))
        #expect(SightingRules.shouldAutoSaveClip(last: (t, 0.7), confidence: 0.9, minConfidence: 0.6, now: t + 30))
        // Not better than the last clip: never.
        #expect(!SightingRules.shouldAutoSaveClip(last: (t, 0.9), confidence: 0.9, minConfidence: 0.6, now: t + 600))
        #expect(SightingRules.autoClipName("European Robin") == "Detection window: European Robin")
    }
}

/// `encodeWav` (src/audio/wav.ts): 16-bit PCM, the same bytes.
struct WAVTests {
    @Test func headerAndSamples() {
        let d = WAV.encode(mono: [0, 1, -1, 0.5, -0.5, 2], sampleRate: 48_000)
        #expect(d.count == 44 + 12)
        #expect(String(decoding: d[0..<4], as: UTF8.self) == "RIFF" && String(decoding: d[8..<16], as: UTF8.self) == "WAVEfmt ")
        let u32 = { (o: Int) in d[o..<o + 4].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) } }
        #expect(u32(4) == 36 + 12 && u32(24) == 48_000 && u32(28) == 96_000 && u32(40) == 12)
        let samples = stride(from: 44, to: d.count, by: 2).map { Int16(bitPattern: UInt16(d[$0]) | UInt16(d[$0 + 1]) << 8) }
        // 0.5 × 32767 = 16383.5 rounds up, as Math.round does; -0.5 × 32768 = -16384; 2 is clamped to 1.
        #expect(samples == [0, 32767, -32768, 16384, -16384, 32767])
    }
}
