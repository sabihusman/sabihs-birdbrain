import Foundation

/// The web app's rules for turning detections into sightings and keeping clips (`src/species/sightings.ts`,
/// `src/app/autoclip.ts`, DECISIONS.md #96, #152).
enum SightingRules {
    /// Seconds without a species after which its next detection starts a new sighting (`LUMP_GAP_SECONDS`).
    static let gapSeconds: TimeInterval = 30

    /// Sightings merge only within one stream of audio: live listening is one stream across sessions, each
    /// recording or import its own (`sightingStreamKey`).
    static func streamKey(scientific: String, source: String, sessionId: String) -> String {
        "\(scientific)\u{0}\(source == "live" ? "live" : sessionId)"
    }

    /// Could this detection extend the sighting: same species and stream, within the gap (`canMerge`)?
    static func canMerge(_ s: SightingRecord, _ d: DetectionRecord, gap: TimeInterval = gapSeconds) -> Bool {
        streamKey(scientific: s.scientific, source: s.source, sessionId: s.sessionId)
            == streamKey(scientific: d.scientific, source: d.source, sessionId: d.sessionId)
            && d.time <= s.lastTime.addingTimeInterval(gap) && d.time >= s.firstTime.addingTimeInterval(-gap)
    }

    /// Folds a detection into a sighting (`applyDetection`): the most confident window gives the recording and, when
    /// it has one, the position; a sighting without a position takes the first one that comes.
    static func apply(_ d: DetectionRecord, to s: SightingRecord) {
        s.firstTime = min(s.firstTime, d.time)
        s.lastTime = max(s.lastTime, d.time)
        s.hits += 1
        if d.soundOnly { s.soundOnly = true }
        let located = d.latitude != nil && d.longitude != nil
        if d.confidence > s.peakConfidence {
            s.peakConfidence = d.confidence
            s.peakDetectionId = d.id
            s.recordingId = d.recordingId
            s.offsetSec = d.offsetSec
            if located || s.latitude == nil { copyPosition(from: d, to: s) }
        } else if s.latitude == nil && located {
            copyPosition(from: d, to: s)
        }
    }

    private static func copyPosition(from d: DetectionRecord, to s: SightingRecord) {
        s.latitude = d.latitude
        s.longitude = d.longitude
        s.accuracy = d.accuracy
        s.fixTime = d.fixTime
    }

    /// A bird that keeps calling gets a new clip only when it is more confident than its last clip this session,
    /// and not within 30 s of it (`shouldAutoSaveClip`).
    static let autoClipMinGap: TimeInterval = 30

    static func shouldAutoSaveClip(last: (time: Date, confidence: Double)?, confidence: Double, minConfidence: Double,
                                   now: Date) -> Bool {
        guard confidence >= minConfidence else { return false }
        guard let last else { return true }
        return confidence > last.confidence && now.timeIntervalSince(last.time) >= autoClipMinGap
    }

    /// The web app's name for an auto-saved window (`AUTO_SAVE_RECORDING_PREFIX`).
    static func autoClipName(_ common: String) -> String { "Detection window: \(common)" }
}
