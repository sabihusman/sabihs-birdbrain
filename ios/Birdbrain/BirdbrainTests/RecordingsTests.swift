import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import Birdbrain

/// Importing and deleting recordings (DECISIONS.md #157), with the web app's planWindows cases
/// (tests/resample-windowing.test.ts).
@MainActor
@Suite(.serialized)
struct RecordingsTests {
    @Test func planWindowsAsTheWebApp() {
        let plan = FileImport.planWindows(total: 100, window: 30, hop: 15, minSamples: 10)
        #expect(plan.map(\.offsetSamples) == [0, 15, 30, 45, 60, 75])
        #expect(plan.last?.padded == true)
        #expect(FileImport.planWindows(total: 65, window: 30, hop: 30, minSamples: 10).map(\.offsetSamples) == [0, 30])
        #expect(FileImport.planWindows(total: 20, window: 30, hop: 30, minSamples: 10) == [.init(offsetSamples: 0, padded: true)])
        let w = FileImport.extractWindow([Float](repeating: 1, count: 20), offset: 0, window: 30)
        #expect(w.count == 30 && w[19] == 1 && w[20] == 0)
        // The real sizes: 3 s exactly is one window; 10 s gives windows every 1.5 s and a padded tail of 1 s or more.
        #expect(FileImport.planWindows(total: 144_000).count == 1)
        // (the web app's own planWindows gives the same: 0, 72 000, … 288 000, then 360 000 padded)
        #expect(FileImport.planWindows(total: 480_000).map(\.offsetSamples) == [0, 72_000, 144_000, 216_000, 288_000, 360_000])
    }

    /// A tone file at `rate` with `channels`, `seconds` long.
    private func toneFile(seconds: Double, rate: Double = 44_100, channels: AVAudioChannelCount = 2) throws -> URL {
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let n = AVAudioFrameCount(seconds * rate)
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
        buf.frameLength = n
        for c in 0..<Int(channels) {
            for i in 0..<Int(n) { buf.floatChannelData![c][i] = Float(sin(2 * .pi * 2000 * Double(i) / rate) * 0.3) }
        }
        try file.write(from: buf)
        return url
    }

    @Test func decodeMakesMono48kAndCutsAt60s() throws {
        let short = try toneFile(seconds: 5)
        let a = try FileImport.decode(short)
        #expect(abs(a.samples.count - 240_000) < 300 && !a.capped)
        let long = try toneFile(seconds: 70, rate: 48_000, channels: 1)
        let b = try FileImport.decode(long)
        #expect(b.samples.count == 60 * 48_000 && b.capped && abs(b.originalSeconds - 70) < 0.01)
        for u in [short, long] { try? FileManager.default.removeItem(at: u) }
    }

    @Test func importingTheSampleClipFindsTheRedpoll() async throws {
        BirdModelHost.shared.use(.v3) // the names below are V3.0's, whatever Settings holds on this simulator
        let store = try SightingStore.inMemory()
        let sample = try #require(Bundle(for: Fixture.Token.self).url(forResource: "birdnet-sample", withExtension: "wav"))
        let importer = Importer()
        await importer.importFile(sample, store: store, location: nil)
        guard case .finished(let name, let birds, let capped) = importer.state else {
            Issue.record("import ended in \(importer.state)")
            return
        }
        #expect(name == "birdnet-sample" && birds >= 1 && !capped)
        let rec = try #require(try store.context.fetch(FetchDescriptor<RecordingRecord>()).first)
        #expect(rec.source == "import" && abs(rec.durationSec - 3) < 0.01)
        let found = try store.detections(of: rec)
        #expect(found.first?.common == "Redpoll" && (found.first?.confidence ?? 0) > 0.8)
        #expect(found.allSatisfy { $0.source == "import" && $0.sessionId == rec.id && $0.offsetSec == 0 })
        try? FileManager.default.removeItem(at: rec.fileURL)
    }

    /// "● Record" (#173): saved unanalysed, then analysed when opened, with its own time and source.
    @Test func aRecordedSoundIsAnalysedWhenOpened() async throws {
        BirdModelHost.shared.use(.v3) // the names below are V3.0's, whatever Settings holds on this simulator
        let store = try SightingStore.inMemory()
        let sample = try #require(Bundle(for: Fixture.Token.self).url(forResource: "birdnet-sample", withExtension: "wav"))
        let samples = try FileImport.decode(sample).samples
        let when = Date(timeIntervalSince1970: 1_766_000_000)
        let rec = try store.saveRecording(samples, name: ListenModel.recordingName(when), time: when, position: nil, source: "mic")
        #expect(rec.notAnalysed)
        #expect(try store.detections(of: rec).isEmpty)

        let importer = Importer()
        await importer.analyseRecording(rec, store: store, location: nil)
        guard case .finished(_, let birds, _) = importer.state else {
            Issue.record("analysis ended in \(importer.state)")
            return
        }
        #expect(birds >= 1 && !rec.notAnalysed)
        let found = try store.detections(of: rec)
        #expect(found.first?.common == "Redpoll")
        #expect(found.allSatisfy { $0.source == "mic" && $0.time == when && $0.recordingId == rec.id })
        try? FileManager.default.removeItem(at: rec.fileURL)
    }

    /// Re-analyse (#197): the birds are replaced, never added twice; a kept-while-listening clip becomes its own
    /// stream ("recording") and leaves the live sighting; a higher minimum can leave no bird.
    @Test func reanalysingReplacesTheBirds() async throws {
        BirdModelHost.shared.use(.v3) // the names below are V3.0's, whatever Settings holds on this simulator
        let store = try SightingStore.inMemory()
        let sample = try #require(Bundle(for: Fixture.Token.self).url(forResource: "birdnet-sample", withExtension: "wav"))
        let samples = try FileImport.decode(sample).samples
        let when = Date(timeIntervalSince1970: 1_766_000_000)
        let redpoll = Species(index: 0, scientific: "Acanthis flammea", common: "Redpoll")
        try store.saveLive([.init(species: redpoll, confidence: 0.8)], time: when, position: nil, sessionId: "listen", model: "v3.0",
                           clip: (samples, "Detection window: Redpoll"))
        let rec = try #require(try store.context.fetch(FetchDescriptor<RecordingRecord>()).first)
        #expect(rec.source == "autoclip")
        let importer = Importer()

        await importer.analyseRecording(rec, store: store, location: nil)
        let first = try store.detections(of: rec)
        #expect(!first.isEmpty && first.allSatisfy { $0.source == "recording" && $0.sessionId == rec.id })
        #expect(try store.context.fetch(FetchDescriptor<DetectionRecord>()).allSatisfy { $0.source != "live" })
        let sightings = try store.context.fetch(FetchDescriptor<SightingRecord>())
        #expect(sightings.count == Set(first.map(\.scientific)).count)

        await importer.analyseRecording(rec, store: store, location: nil, threshold: 0.999)
        #expect(try store.detections(of: rec).isEmpty)
        #expect(try store.context.fetchCount(FetchDescriptor<SightingRecord>()) == 0)
        #expect(!rec.notAnalysed)

        await importer.analyseRecording(rec, store: store, location: nil)
        let again = try store.detections(of: rec)
        #expect(again.map(\.scientific) == first.map(\.scientific))
        #expect(try store.context.fetchCount(FetchDescriptor<DetectionRecord>()) == first.count)
        #expect(RecordingText.reanalysed(model: "BirdNET+ V3.0", threshold: 0.6) == "Analysed again with BirdNET+ V3.0 at your minimum of 60%.")
        try? FileManager.default.removeItem(at: rec.fileURL)
    }

    @Test func recordingNamesAndTimesReadAsTheWebApps() {
        #expect(ListenModel.recordingName(.now).hasPrefix("Recording "))
        #expect(ListenModel.duration(12.9) == "0:12")
        #expect(ListenModel.duration(3605) == "1:00:05")
        #expect(ListenModel.maxRecordingSeconds == 600)
    }

    @Test func recordingNeedsListening() throws {
        let model = ListenModel(store: try SightingStore.inMemory())
        model.toggleRecording() // not listening: nothing starts
        #expect(!model.isRecording && model.recordingNote == nil)
    }

    @Test func deletingTheSoundKeepsOrRemovesTheBirds() throws {
        let robin = Species(index: 1, scientific: "Erithacus rubecula", common: "European Robin")
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        for keep in [true, false] {
            let store = try SightingStore.inMemory()
            // One sighting of three windows; the clip belongs to the strongest (middle) one.
            try store.saveLive([.init(species: robin, confidence: 0.7)], time: t0, position: nil, sessionId: "a", model: "v3.0")
            try store.saveLive([.init(species: robin, confidence: 0.9)], time: t0 + 2, position: nil, sessionId: "a", model: "v3.0",
                               clip: ([Float](repeating: 0, count: 4_800), "Detection window: European Robin"))
            try store.saveLive([.init(species: robin, confidence: 0.8)], time: t0 + 4, position: nil, sessionId: "a", model: "v3.0")
            let rec = try #require(try store.context.fetch(FetchDescriptor<RecordingRecord>()).first)
            try store.delete(rec, keepBirds: keep)
            let sightings = try store.context.fetch(FetchDescriptor<SightingRecord>())
            #expect(try store.context.fetchCount(FetchDescriptor<RecordingRecord>()) == 0)
            #expect(!FileManager.default.fileExists(atPath: rec.fileURL.path))
            #expect(sightings.count == 1 && sightings[0].recordingId == nil)
            if keep {
                #expect(sightings[0].hits == 3 && sightings[0].peakConfidence == 0.9)
            } else {
                // Rebuilt from the two windows left: never pointing at the deleted one.
                #expect(sightings[0].hits == 2 && sightings[0].peakConfidence == 0.8)
                #expect(try store.detections(of: sightings[0]).map(\.confidence) == [0.7, 0.8])
            }
        }
    }
}
