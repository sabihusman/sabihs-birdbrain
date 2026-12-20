import Foundation
import SwiftData

/// What the iPhone app keeps, in SwiftData (DECISIONS.md #152). The fields follow the web app's IndexedDB rows
/// (`src/storage/types.ts`: `DetectionRecord`, `SightingRecord`, `RecordingRecord`) so its CSV/GeoJSON exports can be
/// imported later field for field. Times are `Date`s here, epoch milliseconds there.

/// One 3 s window that identified one species.
@Model
final class DetectionRecord {
    @Attribute(.unique) var id: String
    /// Start of the analysed window.
    var time: Date
    var scientific: String
    var common: String
    var confidence: Double
    var latitude: Double?
    var longitude: Double?
    /// Metres, as the phone reported it.
    var accuracy: Double?
    /// When the phone produced the fix (DECISIONS.md #58).
    var fixTime: Date?
    /// The auto-saved recording holding this window, if any.
    var recordingId: String?
    /// Window start inside that recording, seconds.
    var offsetSec: Double?
    /// "live" (listening), "recording" or "import", as the web app's `DetectionSource`.
    var source: String
    var sessionId: String
    var sightingId: String?
    /// Kept although the location model does not expect the bird here (DECISIONS.md #93).
    var soundOnly: Bool
    /// "v3.0" or "v2.4": which model named it (the web app marks V3.0 the same way, #133).
    var model: String

    init(id: String = UUID().uuidString, time: Date, scientific: String, common: String, confidence: Double,
         position: Position?, recordingId: String?, offsetSec: Double?, source: String = "live", sessionId: String,
         soundOnly: Bool = false, model: String) {
        self.id = id
        self.time = time
        self.scientific = scientific
        self.common = common
        self.confidence = confidence
        latitude = position?.latitude
        longitude = position?.longitude
        accuracy = position?.accuracy
        fixTime = position?.fixTime
        self.recordingId = recordingId
        self.offsetSec = offsetSec
        self.source = source
        self.sessionId = sessionId
        self.soundOnly = soundOnly
        self.model = model
    }
}

/// Consecutive detections of one species merged into one event: the web app's `SightingRecord`. Position, recording
/// and offset are those of the most confident window.
@Model
final class SightingRecord {
    @Attribute(.unique) var id: String
    var scientific: String
    var common: String
    var firstTime: Date
    var lastTime: Date
    var peakConfidence: Double
    /// Number of windows merged into it.
    var hits: Int
    var latitude: Double?
    var longitude: Double?
    var accuracy: Double?
    var fixTime: Date?
    var recordingId: String?
    var offsetSec: Double?
    var source: String
    var sessionId: String
    var peakDetectionId: String
    /// At least one window was kept against the location filter: verified by sound only.
    var soundOnly: Bool

    /// A new sighting from its first detection (`sightingFromDetection`).
    init(from d: DetectionRecord) {
        id = UUID().uuidString
        scientific = d.scientific
        common = d.common
        firstTime = d.time
        lastTime = d.time
        peakConfidence = d.confidence
        hits = 1
        latitude = d.latitude
        longitude = d.longitude
        accuracy = d.accuracy
        fixTime = d.fixTime
        recordingId = d.recordingId
        offsetSec = d.offsetSec
        source = d.source
        sessionId = d.sessionId
        peakDetectionId = d.id
        soundOnly = d.soundOnly
    }

    /// A sighting from the web app's export (#158): its own id, no windows or sound on this phone.
    init(imported s: WebImport.Sighting) {
        id = s.id
        scientific = s.scientific
        common = s.common
        firstTime = s.firstTime
        lastTime = s.lastTime
        peakConfidence = s.peakConfidence
        hits = s.hits
        latitude = s.latitude
        longitude = s.longitude
        accuracy = s.accuracy
        fixTime = nil
        recordingId = nil // the sound stayed in the browser
        offsetSec = nil
        source = s.source
        sessionId = SightingStore.webImportSession
        peakDetectionId = ""
        soundOnly = s.soundOnly
    }

    var hasPosition: Bool { latitude != nil && longitude != nil }
    /// Brought over from the web app's export.
    var fromWebApp: Bool { sessionId == SightingStore.webImportSession }

    /// Starts again from the first of `windows` (time order) and folds in the rest, keeping its id: what is left of a
    /// sighting after some of its windows were deleted.
    func rebuild(from windows: [DetectionRecord]) {
        guard let d = windows.first else { return }
        firstTime = d.time; lastTime = d.time; peakConfidence = d.confidence; hits = 1
        latitude = d.latitude; longitude = d.longitude; accuracy = d.accuracy; fixTime = d.fixTime
        recordingId = d.recordingId; offsetSec = d.offsetSec; peakDetectionId = d.id; soundOnly = d.soundOnly
        for w in windows.dropFirst() { SightingRules.apply(w, to: self) }
    }
}

/// A saved sound: for now the auto-saved 3 s windows ("Detection window: <bird>"), raw (no low-cut), 16-bit WAV at
/// 48 kHz, in Application Support/Recordings/<id>.wav.
@Model
final class RecordingRecord {
    @Attribute(.unique) var id: String
    var createdAt: Date
    var name: String
    var durationSec: Double
    var sampleRate: Int
    var bytes: Int
    /// "autoclip", "mic" or "import", as the web app's `RecordingSource`.
    var source: String
    var latitude: Double?
    var longitude: Double?
    var accuracy: Double?
    var fixTime: Date?
    /// When its windows went through BirdNET (imports at once; a "● Record" recording when first opened, as the web
    /// app's `analyzedAt`). Nil: not analysed yet, so "no bird" is not a result.
    var analyzedAt: Date?

    init(id: String = UUID().uuidString, createdAt: Date, name: String, durationSec: Double, sampleRate: Int, bytes: Int,
         source: String, position: Position?) {
        self.id = id
        self.createdAt = createdAt
        self.name = name
        self.durationSec = durationSec
        self.sampleRate = sampleRate
        self.bytes = bytes
        self.source = source
        latitude = position?.latitude
        longitude = position?.longitude
        accuracy = position?.accuracy
        fixTime = position?.fixTime
    }

    /// A "● Record" recording nobody has analysed yet: its empty bird list is not a result.
    var notAnalysed: Bool { source == "mic" && analyzedAt == nil }

    var fileURL: URL { Self.folder.appendingPathComponent("\(id).wav") }

    static var folder: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Recordings", isDirectory: true)
    }
}

/// Where the phone was when a window was heard (the web app's `PositionStamp`).
nonisolated struct Position: Sendable, Equatable {
    let latitude: Double
    let longitude: Double
    let accuracy: Double?
    let fixTime: Date
}
