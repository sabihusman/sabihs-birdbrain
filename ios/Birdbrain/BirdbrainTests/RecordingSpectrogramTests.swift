import AVFoundation
import Foundation
import Testing
@testable import Birdbrain

/// The recording page's Spectrogram card (#188) against the web app's own output (`recording-spectrogram.json` from
/// scripts/export-ios-fixtures.mts; src/ui/confidence-text.ts, src/species/clip-layout.ts).
struct RecordingSpectrogramTests {
    struct Web: Decodable {
        struct Line: Decodable { let best: Double; let threshold: Double; let text: String }
        struct W: Decodable { let offsetSec: Double; let confidence: Double }
        struct Set: Decodable { let duration: Double; let windows: [W]; let lines: [String] }
        struct Seek: Decodable { let x: Double; let width: Double; let d: Double; let sec: Double }
        let lines: [Line]
        let windowSets: [Set]
        let seeks: [Seek]
    }

    @Test func wordsAndSeekingMatchTheWebApp() throws {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "recording-spectrogram", withExtension: "json"))
        let web = try JSONDecoder().decode(Web.self, from: Data(contentsOf: url))
        for l in web.lines { #expect(RecordingText.confidenceLine(best: l.best, threshold: l.threshold) == l.text) }
        for s in web.windowSets {
            #expect(RecordingText.windowLines(s.windows.map { ($0.offsetSec, $0.confidence) }, durationSec: s.duration) == s.lines)
        }
        for s in web.seeks { #expect(RecordingText.seekSec(x: s.x, width: s.width, durationSec: s.d) == s.sec, "\(s.x) of \(s.width)") }
    }
}

/// The recording page's "About this bird" with no bird to look up uses the web app's words (#194).
struct RecordingAboutTests {
    @Test func emptyWordsAreTheWebApps() throws {
        let web = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("src/ui/views/recordings.ts"), encoding: .utf8)
        #expect(web.contains("'\(RecordingText.analyseToLookUp)'"))
        #expect(web.contains("'\(RecordingText.noBirdToLookUp)'"))
    }
}

/// "Export WAV" (#196): the web app's file name and a copy under it.
struct RecordingExportTests {
    @Test func fileNamesAsTheWebApp() throws {
        #expect(RecordingExport.fileName("Detection window: Common Redpoll") == "Detection_window_Common_Redpoll.wav")
        #expect(RecordingExport.fileName("birdnet-sample.wav") == "birdnet-sample.wav.wav")
        #expect(RecordingExport.fileName("Rotkehlchen über’m Teich") == "Rotkehlchen_ber_m_Teich.wav")
        let web = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../src/ui/views/recordings.ts").standardized, encoding: .utf8)
        #expect(web.contains("'Export WAV'"))
        #expect(web.contains("rec.name.replace(/[^\\w.-]+/g, '_')}.wav"))
    }

    @Test func theCopyHasTheNameAndTheSound() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let source = tmp.appendingPathComponent("1234-ABCD.wav")
        try Data("RIFF....WAVE".utf8).write(to: source)
        let copy = try RecordingExport.copy(source, named: "Detection window: Common Redpoll", to: tmp)
        #expect(copy.lastPathComponent == "Detection_window_Common_Redpoll.wav")
        #expect(try Data(contentsOf: copy) == Data(contentsOf: source))
        // Twice is fine: each copy gets its own folder.
        #expect(try RecordingExport.copy(source, named: "Detection window: Common Redpoll", to: tmp) != copy)
    }
}

/// A member's clip on Listen's cards (#198): the web app's words and formats.
struct ListenClipTests {
    @Test func wordsAsTheWebApp() throws {
        #expect(ClipText.duration(10.4) == "0:10" && ClipText.duration(62) == "1:02" && ClipText.duration(3723) == "1:02:03")
        #expect(ClipText.source("live") == "live listening" && ClipText.source("import") == "imported file"
                && ClipText.source("mic") == "recording")
        let meta = ClipText.meta(durationSec: 10, time: .now, confidence: 0.954, source: "live")
        #expect(meta.hasPrefix("0:10 · ") && meta.hasSuffix(" · 95% confidence · live listening"))
        let web = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../src/ui/components/clip-player.ts").standardized, encoding: .utf8)
        for s in ["'▶ Play clip'", "'■ Stop'", "'Raw, unfiltered audio'", "confidence · ", "'live listening'", "'imported file'"] {
            #expect(web.contains(s), "\(s)")
        }
    }
}

/// "Why this ID" on the whole recording (#200).
struct WhyOnRecordingTests {
    @Test func closeUpOnlyWhenTheWindowWouldBeASliver() {
        #expect(!WhyOverlay.closeUp(durationSec: 3))
        #expect(!WhyOverlay.closeUp(durationSec: 6))
        #expect(WhyOverlay.closeUp(durationSec: 16))
    }

    @Test func theWebAppDrawsItOnTheRecordingsSpectrogram() throws {
        let web = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../src/ui/views/recordings.ts").standardized, encoding: .utf8)
        #expect(web.contains("spectrogram.setHeatmap({"))
        #expect(web.contains("startSec: offsetSec, endSec: offsetSec + WINDOW_SECONDS"))
        #expect(web.contains("specBox.scrollIntoView("))
    }
}

/// "Why this ID" on a member's species clip (#201): the web app's one line under the clip card.
struct WhyOnClipTests {
    @Test func theClipCardsLine() throws {
        let r = Occlusion.Result(grid: .medium, baseline: 0.954, map: [0.01, 0.04, 0.02], edges: [])
        #expect(Occlusion.clipLine(result: r, offsetSec: 3) == "95% on 0:03–0:06. Muting the outlined part drops it by 4%. 8×6 grid.")
        let web = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../src/ui/components/clip-card.ts").standardized, encoding: .utf8)
        #expect(web.contains("Muting the outlined part drops it by ${pct(maxDrop)}. ${res.timeSteps}×${res.freqBands} grid."))
        #expect(web.contains("spectrogram.setHeatmap({"))
    }
}

/// Tapping a sound's picture plays from there (#188, and a species clip's, #206).
@MainActor
@Suite(.serialized) struct JumpInSoundTests {
    /// Listening leaves the sound session in measurement mode, which plays very quietly; Play leaves it (#238).
    /// The session is never switched on here, so the microphone stays off.
    @Test func playsAtNormalVolumeAfterListening() throws {
        let session = AVAudioSession.sharedInstance()
        defer { try? session.setCategory(.soloAmbient, mode: .default) }
        try session.setCategory(.record, mode: .measurement, options: [])
        try session.setCategory(.playback)
        #expect(session.mode == .measurement, "iOS now drops the mode by itself")
        try session.setCategory(.record, mode: .measurement, options: [])
        try ClipPlayer.prepare(session)
        #expect(session.category == .playback && session.mode == .default)
    }

    @Test func jumpsWhileStoppedAndWhilePlaying() throws {
        let sound = try #require(Bundle(for: Fixture.Token.self).url(forResource: "birdnet-sample", withExtension: "wav")) // 3 s
        let player = ClipPlayer()
        defer { player.stop() }
        // Halfway across a 300-point picture, from stopped: starts there.
        player.play(sound, from: RecordingText.seekSec(x: 150, width: 300, durationSec: 3))
        #expect(player.playing == sound && player.message == nil)
        #expect(player.currentTime >= 1.45 && player.currentTime < 2.5)
        // Back again while it plays: the same sound goes on from there.
        player.play(sound, from: RecordingText.seekSec(x: 0, width: 300, durationSec: 3))
        #expect(player.playing == sound && player.currentTime < 1)
        player.stop()
        #expect(player.playing == nil && player.currentTime == 0)
    }
}
