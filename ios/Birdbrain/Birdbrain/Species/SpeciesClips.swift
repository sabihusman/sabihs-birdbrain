import Foundation
import SwiftData

/// Members' species clips (DECISIONS.md #27, #28, #42, #187), as the web app's `src/species/clips.ts` and
/// `clip-layout.ts`: one raw clip per species, at most 10 s, centred on the window(s) that identified it, replaced
/// only by a strictly more confident one, with the identifying windows remembered. `ClipsTests` checks the rules
/// against the web app's own output.
nonisolated enum Clips {
    static let maxSeconds = 10.0
    static let windowSeconds = 3.0
    /// What an outlined window means, wherever they are shown.
    static let windowMeaning = "Other birds may be audible too: BirdNET can’t tell overlapping sounds apart."

    struct Span: Equatable, Sendable { var start: Double; var end: Double }

    /// A window that identified the bird, as an offset from the clip's start (it may start a little before it).
    struct Window: Codable, Equatable, Sendable { let offsetSec: Double; let confidence: Double }

    /// A strictly higher confidence replaces; an equal one keeps the older clip (`shouldReplaceClip`).
    static func shouldReplace(existing: Double?, candidate: Double) -> Bool {
        guard let existing else { return true }
        return candidate > existing
    }

    /// The clip's range: centred on `focus`, at most `maxSec`, shifted at the edges to stay inside `available`
    /// (`clipRange`).
    static func range(focus: Span, available: Span, maxSec: Double = maxSeconds) -> Span {
        let len = min(maxSec, max(0, available.end - available.start))
        guard len > 0 else { return Span(start: available.start, end: available.start) }
        var start = (focus.start + focus.end) / 2 - len / 2
        if start < available.start { start = available.start }
        if start + len > available.end { start = available.end - len }
        return Span(start: start, end: start + len)
    }

    /// For a recording: the span of the bird's windows when it fits in the cap, else its best window (`clipFocus`).
    static func focus(_ windows: [(offsetSec: Double, confidence: Double)], maxSec: Double = maxSeconds) -> Span? {
        guard let firstW = windows.first else { return nil }
        let first = windows.map(\.offsetSec).min()!, last = windows.map(\.offsetSec).max()! + windowSeconds
        if last - first <= maxSec { return Span(start: first, end: last) }
        let best = windows.reduce(firstW) { $1.confidence > $0.confidence ? $1 : $0 }
        return Span(start: best.offsetSec, end: best.offsetSec + windowSeconds)
    }

    /// The windows inside a clip, as offsets from its start: one per start (the most confident), a window cut at an
    /// edge kept with its true offset, those wholly outside dropped (`windowsInClip`).
    static func windowsInClip(_ windows: [(startSec: Double, confidence: Double)], range: Span) -> [Window] {
        var byStart: [Double: Window] = [:]
        for w in windows {
            guard w.startSec + windowSeconds > range.start, w.startSec < range.end else { continue }
            let offset = ((w.startSec - range.start) * 1000 + 0.5).rounded(.down) / 1000 + 0
            if let prev = byStart[offset], prev.confidence >= w.confidence { continue }
            byStart[offset] = Window(offsetSec: offset, confidence: w.confidence)
        }
        return byStart.values.sorted { $0.offsetSec < $1.offsetSec }
    }

    /// Where "Why this ID" runs: the most confident window, or the clip's middle when the windows are unknown.
    static func whyWindow(windows: [Window]?, durationSec: Double, confidence: Double) -> (offsetSec: Double, confidence: Double, known: Bool) {
        if let windows, let best = windows.reduce(nil as Window?, { $0 == nil || $1.confidence > $0!.confidence ? $1 : $0 }) {
            return (max(0, min(best.offsetSec, max(0, durationSec - windowSeconds))), best.confidence, true)
        }
        return (max(0, (durationSec - windowSeconds) / 2), confidence, false)
    }

    /// The spans outlined on the clip's spectrogram, clamped to the clip (`outlineSpans`).
    static func outlines(windows: [Window]?, durationSec: Double) -> [(start: Double, end: Double, label: String)]? {
        guard let windows else { return nil }
        return windows.compactMap { w in
            let s = max(0, w.offsetSec), e = min(durationSec, w.offsetSec + windowSeconds)
            return e > s ? (s, e, "\(Int((w.confidence * 100 + 0.5).rounded(.down)))%") : nil
        }
    }

    private static func mmss(_ sec: Double) -> String {
        let s = Int((max(0, sec) + 0.5).rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "Identified in 2 windows of 3 s: 0:04–0:07 (81%), …" (`describeWindows`).
    static func describe(_ windows: [Window]?) -> String {
        guard let windows else { return "Saved by an older version: matching windows unknown." }
        guard !windows.isEmpty else { return "No identifying window was recorded for this clip." }
        let parts = windows.map { w in
            "\(mmss(max(0, w.offsetSec)))–\(mmss(max(0, w.offsetSec) + windowSeconds)) (\(Int((w.confidence * 100 + 0.5).rounded(.down)))%)"
        }
        return "Identified in \(windows.count) window\(windows.count == 1 ? "" : "s") of 3 s: \(parts.joined(separator: ", "))."
    }

    /// A clip on offer: what it is, and its raw sound already cut to its range.
    struct Candidate {
        let species: Species
        let confidence: Double
        let time: Date
        let position: Position?
        let source: String
        let recordingId: String?
        let windows: [Window]
        let samples: [Float]
    }

    /// Who collects clips: approved members (the web app collects only for them, #27); in debug builds also
    /// `-birdbrain.debugMember YES`, for the simulator.
    @MainActor static var collecting: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "birdbrain.debugMember") { return true }
        #endif
        return Account.shared.isApproved
    }
}

/// One species' clip: raw 16-bit WAV at 48 kHz in Application Support/Clips, and what it came from.
@Model
final class SpeciesClipRecord {
    @Attribute(.unique) var scientific: String
    var common: String
    var confidence: Double
    /// When the identifying window started.
    var time: Date
    var savedAt: Date
    var durationSec: Double
    var latitude: Double?
    var longitude: Double?
    var accuracy: Double?
    var fixTime: Date?
    var source: String
    var recordingId: String?
    /// The identifying windows as JSON (`[Clips.Window]`).
    var windowsData: Data
    var fileName: String

    init(_ c: Clips.Candidate, fileName: String) {
        let bird = BirdNames.v3(c.species) // Under V3.0's name (#193).
        scientific = bird.scientific
        common = bird.common
        confidence = c.confidence
        time = c.time
        savedAt = .now
        durationSec = Double(c.samples.count) / Double(BirdNETAudio.sampleRate)
        latitude = c.position?.latitude
        longitude = c.position?.longitude
        accuracy = c.position?.accuracy
        fixTime = c.position?.fixTime
        source = c.source
        recordingId = c.recordingId
        windowsData = (try? JSONEncoder().encode(c.windows)) ?? Data("[]".utf8)
        self.fileName = fileName
    }

    var windows: [Clips.Window] { (try? JSONDecoder().decode([Clips.Window].self, from: windowsData)) ?? [] }

    static var folder: URL { URL.applicationSupportDirectory.appendingPathComponent("Clips", isDirectory: true) }
    var fileURL: URL { Self.folder.appendingPathComponent(fileName) }
}

extension SightingStore {
    func clip(for scientific: String) -> SpeciesClipRecord? {
        try? context.fetch(FetchDescriptor<SpeciesClipRecord>(predicate: #Predicate { $0.scientific == scientific })).first
    }

    /// Keeps `c` as its species' clip when it is more confident than the one kept (`saveClipIfBetter`). Returns
    /// whether it was kept. The old clip's file goes with it.
    @discardableResult
    func offerClip(_ c: Clips.Candidate) throws -> Bool {
        guard !c.samples.isEmpty else { return false }
        let existing = clip(for: BirdNames.v3(c.species).scientific)
        guard Clips.shouldReplace(existing: existing?.confidence, candidate: c.confidence) else { return false }
        let fileName = "\(UUID().uuidString).wav"
        try FileManager.default.createDirectory(at: SpeciesClipRecord.folder, withIntermediateDirectories: true)
        try WAV.encode(mono: c.samples, sampleRate: BirdNETAudio.sampleRate)
            .write(to: SpeciesClipRecord.folder.appendingPathComponent(fileName), options: .completeFileProtectionUntilFirstUserAuthentication)
        if let existing {
            try? FileManager.default.removeItem(at: existing.fileURL)
            context.delete(existing)
        }
        context.insert(SpeciesClipRecord(c, fileName: fileName))
        try context.save()
        return true
    }

    /// Removes a species' clip and its file (with "Remove from my birds", #179).
    func deleteClip(for scientific: String) {
        guard let c = clip(for: scientific) else { return }
        try? FileManager.default.removeItem(at: c.fileURL)
        context.delete(c)
        try? context.save()
    }
}
