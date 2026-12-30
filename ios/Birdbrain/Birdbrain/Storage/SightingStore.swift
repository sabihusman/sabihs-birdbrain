import Foundation
import SwiftData

/// Saves what Listen hears: each window's birds as detections, merged into sightings, with an auto-saved clip when
/// the web app's rule says so (DECISIONS.md #152). Everything stays on the phone.
final class SightingStore {
    let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    /// The app's store on disk.
    static let container: ModelContainer = {
        #if DEBUG
        if ShotDemo.wanted { return ShotDemo.container }
        #endif
        do {
            return try ModelContainer(for: DetectionRecord.self, SightingRecord.self, RecordingRecord.self, SpeciesClipRecord.self)
        } catch {
            fatalError("The sightings store could not be opened: \(error)")
        }
    }()

    /// A store in memory, for tests and previews.
    static func inMemory() throws -> SightingStore {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: DetectionRecord.self, SightingRecord.self, RecordingRecord.self, SpeciesClipRecord.self,
                                           configurations: config)
        return SightingStore(context: ModelContext(container))
    }

    /// One heard bird to save.
    struct Heard {
        let species: Species
        let confidence: Double
        var soundOnly = false
    }

    /// Saves one window's birds heard while listening (`persistDetections` / `keepNotUsual` in the web app's
    /// controller). `clip` is the window's raw audio when it is to be kept; a clip that cannot be written never costs
    /// the sighting. Returns the detections saved.
    @discardableResult
    func saveLive(_ birds: [Heard], time: Date, position: Position?, sessionId: String, model: String,
                  clip: (samples: [Float], name: String)? = nil) throws -> [DetectionRecord] {
        guard !birds.isEmpty else { return [] }
        var recordingId: String?
        if let clip {
            recordingId = try? saveRecording(clip.samples, name: clip.name, time: time, position: position).id
        }
        return try saveDetections(birds, time: time, position: position, sessionId: sessionId, model: model,
                                  source: "live", recordingId: recordingId, offsetSec: recordingId == nil ? nil : 0)
    }

    /// Saves one window's birds as detections and folds them into sightings: the common part of listening and of
    /// analysing a recording (source "import": the recording is its own stream, `sessionId` is its id).
    @discardableResult
    func saveDetections(_ birds: [Heard], time: Date, position: Position?, sessionId: String, model: String,
                        source: String, recordingId: String?, offsetSec: Double?) throws -> [DetectionRecord] {
        guard !birds.isEmpty else { return [] }
        let saved = birds.map { heard in
            let bird = BirdNames.v3(heard.species) // Saved under V3.0's name whichever model heard it (#193).
            return DetectionRecord(time: time, scientific: bird.scientific, common: bird.common,
                            confidence: heard.confidence, position: position, recordingId: recordingId,
                            offsetSec: offsetSec, source: source, sessionId: sessionId, soundOnly: heard.soundOnly,
                            model: model)
        }
        for d in saved {
            context.insert(d)
            let sighting = try openSighting(for: d) ?? {
                let s = SightingRecord(from: d)
                context.insert(s)
                return s
            }()
            if sighting.peakDetectionId != d.id { SightingRules.apply(d, to: sighting) }
            d.sightingId = sighting.id
        }
        try context.save()
        return saved
    }

    /// The sighting a new live detection joins, if any: same species, within 30 s (`canMerge`).
    private func openSighting(for d: DetectionRecord) throws -> SightingRecord? {
        let scientific = d.scientific, source = d.source
        let earliest = d.time.addingTimeInterval(-SightingRules.gapSeconds)
        var fetch = FetchDescriptor<SightingRecord>(
            predicate: #Predicate { $0.scientific == scientific && $0.source == source && $0.lastTime >= earliest },
            sortBy: [SortDescriptor(\.lastTime, order: .reverse)])
        fetch.fetchLimit = 5
        return try context.fetch(fetch).first { SightingRules.canMerge($0, d) }
    }

    /// Writes a raw window as a 16-bit WAV and records it.
    func saveRecording(_ samples: [Float], name: String, time: Date, position: Position?,
                       source: String = "autoclip") throws -> RecordingRecord {
        let data = WAV.encode(mono: samples, sampleRate: BirdNETAudio.sampleRate)
        let record = RecordingRecord(createdAt: time, name: name,
                                     durationSec: Double(samples.count) / Double(BirdNETAudio.sampleRate),
                                     sampleRate: BirdNETAudio.sampleRate, bytes: data.count, source: source,
                                     position: position)
        try FileManager.default.createDirectory(at: RecordingRecord.folder, withIntermediateDirectories: true)
        try data.write(to: record.fileURL, options: .completeFileProtectionUntilFirstUserAuthentication)
        context.insert(record)
        return record
    }

    func recording(id: String?) -> RecordingRecord? {
        guard let id else { return nil }
        return try? context.fetch(FetchDescriptor<RecordingRecord>(predicate: #Predicate { $0.id == id })).first
    }

    func detections(of sighting: SightingRecord) throws -> [DetectionRecord] {
        let id: String? = sighting.id
        return try context.fetch(FetchDescriptor<DetectionRecord>(
            predicate: #Predicate { $0.sightingId == id }, sortBy: [SortDescriptor(\.time)]))
    }

    func detections(of recording: RecordingRecord) throws -> [DetectionRecord] {
        let id: String? = recording.id
        return try context.fetch(FetchDescriptor<DetectionRecord>(
            predicate: #Predicate { $0.recordingId == id }, sortBy: [SortDescriptor(\.time)]))
    }

    /// Deletes a recording's sound. `keepBirds`: its windows stay as sightings, only without sound; otherwise they go
    /// too, and a sighting with windows left is rebuilt from them, never left pointing at nothing (the web app's
    /// recording Delete sheet, #138).
    func delete(_ recording: RecordingRecord, keepBirds: Bool) throws {
        let windows = try detections(of: recording)
        let rid: String? = recording.id
        let touched = try context.fetch(FetchDescriptor<SightingRecord>(predicate: #Predicate { $0.recordingId == rid }))
        if keepBirds {
            for d in windows { d.recordingId = nil; d.offsetSec = nil }
            for s in touched { s.recordingId = nil; s.offsetSec = nil }
        } else {
            try clearBirds(of: recording)
        }
        try? FileManager.default.removeItem(at: recording.fileURL)
        context.delete(recording)
        try context.save()
    }

    /// Takes a recording's birds away and keeps the recording (before it is analysed again, #197; the web app's
    /// `deleteDetectionsForRecording`): a sighting with windows left is rebuilt from them, one with none goes.
    func clearBirds(of recording: RecordingRecord) throws {
        let windows = try detections(of: recording)
        let sightingIds = Set(windows.compactMap(\.sightingId))
        windows.forEach(context.delete)
        try context.save()
        for sid in sightingIds {
            let id: String? = sid
            guard let s = try context.fetch(FetchDescriptor<SightingRecord>(predicate: #Predicate { $0.id == sid })).first else { continue }
            let left = try context.fetch(FetchDescriptor<DetectionRecord>(predicate: #Predicate { $0.sightingId == id },
                                                                          sortBy: [SortDescriptor(\.time)]))
            if left.isEmpty { context.delete(s) } else { s.rebuild(from: left) }
        }
        try context.save()
    }

    static let webImportSession = "web-import"

    /// Adds sightings from the web app's export under V3.0's names, skipping any already here (same id), so the
    /// same file can be imported twice. Returns how many were added and skipped.
    @discardableResult
    func importWebSightings(_ sightings: [WebImport.Sighting], names: WebImport.Names?) throws -> (added: Int, skipped: Int) {
        let existing = Set(try context.fetch(FetchDescriptor<SightingRecord>()).map(\.id))
        var added = 0, skipped = 0
        var seen = existing
        for s in sightings {
            guard seen.insert(s.id).inserted else { skipped += 1; continue }
            context.insert(SightingRecord(imported: names?.renamed(s) ?? s))
            added += 1
        }
        try context.save()
        return (added, skipped)
    }

    /// Deletes a sighting with its windows, and any recording no other window still uses (its file too).
    func delete(_ sighting: SightingRecord) throws {
        let windows = try detections(of: sighting)
        let recordingIds = Set(windows.compactMap(\.recordingId))
        windows.forEach(context.delete)
        context.delete(sighting)
        try context.save()
        for rid in recordingIds {
            let used: String? = rid
            let stillUsed = try context.fetchCount(FetchDescriptor<DetectionRecord>(predicate: #Predicate { $0.recordingId == used }))
            if stillUsed == 0, let rec = recording(id: rid) {
                try? FileManager.default.removeItem(at: rec.fileURL)
                context.delete(rec)
            }
        }
        try context.save()
    }

    // MARK: One bird (#179)

    /// What "Remove from my birds" takes away, counted first so the question can say so (the web app's `RemovalPlan`).
    struct RemovalPlan: Equatable {
        /// Per-window detections.
        var detections = 0
        /// Sightings (with their windows, or brought over from the web app without any).
        var sightings = 0
        /// Auto-saved 3 s windows left with no bird in them, removed with their sound. Recordings made with "● Record"
        /// or imported stay, whatever is left in them.
        var autoClips = 0
        /// A member's species sound clip goes too (#187).
        var speciesClip = false
    }

    /// Species page › "Remove from my birds" (the web app's `removeSpecies`, #138): every window and sighting of the
    /// bird on this phone, and each auto-saved clip left with no bird. `dryRun` counts and changes nothing.
    @discardableResult
    func removeSpecies(_ scientific: String, dryRun: Bool = false) throws -> RemovalPlan {
        let all = try context.fetch(FetchDescriptor<DetectionRecord>())
        let gone = all.filter { $0.scientific == scientific }
        let goneIds = Set(gone.map(\.id))
        let sightings = try context.fetch(FetchDescriptor<SightingRecord>(predicate: #Predicate { $0.scientific == scientific }))
        // A sighting holds one bird, so none of its windows stay; a window of this bird in another bird's sighting
        // (never made by this app) would leave that sighting to be rebuilt.
        let others = Set(gone.compactMap(\.sightingId)).subtracting(sightings.map(\.id))
        let stillUsed = Set(all.filter { !goneIds.contains($0.id) }.compactMap(\.recordingId))
        let autoClips = Set(gone.compactMap(\.recordingId)).subtracting(stillUsed)
            .compactMap { recording(id: $0) }
            .filter { $0.source == "autoclip" }
        let plan = RemovalPlan(detections: gone.count, sightings: sightings.count, autoClips: autoClips.count,
                               speciesClip: clip(for: scientific) != nil)
        if dryRun { return plan }
        deleteClip(for: scientific)

        gone.forEach(context.delete)
        sightings.forEach(context.delete)
        for rec in autoClips {
            try? FileManager.default.removeItem(at: rec.fileURL)
            context.delete(rec)
        }
        let left = all.filter { !goneIds.contains($0.id) }
        for sid in others {
            guard let s = try context.fetch(FetchDescriptor<SightingRecord>(predicate: #Predicate { $0.id == sid })).first else { continue }
            let rest = left.filter { $0.sightingId == sid }.sorted { $0.time < $1.time }
            if rest.isEmpty { context.delete(s) } else { s.rebuild(from: rest) }
        }
        try context.save()
        return plan
    }

    // MARK: The rest of a listen (#195)

    /// The same birds heard elsewhere in the live listen a recording came from (the web app's `removeListenBirds`,
    /// #138): their other windows, sightings left with none, auto-saved clips left with no bird, and a member's sound
    /// clip cut from this listen. The recording itself is left to `delete(_:keepBirds:)`. `birds`: those with other
    /// windows, most heard first, by common name.
    @discardableResult
    func removeListenBirds(_ recording: RecordingRecord, dryRun: Bool = false) throws -> (plan: RemovalPlan, birds: [String]) {
        let rid = recording.id
        let live = try detections(of: recording).filter { $0.source == "live" }
        let sessions = Set(live.map(\.sessionId)), names = Set(live.map(\.scientific))
        guard !sessions.isEmpty else { return (RemovalPlan(), []) }
        let all = try context.fetch(FetchDescriptor<DetectionRecord>())
        let gone = all.filter { $0.recordingId != rid && $0.source == "live" && sessions.contains($0.sessionId) && names.contains($0.scientific) }
        let goneIds = Set(gone.map(\.id))
        let left = all.filter { !goneIds.contains($0.id) }

        let touched = Set(gone.compactMap(\.sightingId))
        let leftSightings = Set(left.compactMap(\.sightingId))
        let emptied = touched.subtracting(leftSightings)
        var emptiedFiles = Set(gone.compactMap(\.recordingId))
        emptiedFiles.subtract(left.compactMap(\.recordingId))
        emptiedFiles.remove(rid)
        let autoClips: [RecordingRecord] = emptiedFiles.compactMap { self.recording(id: $0) }.filter { $0.source == "autoclip" }
        // The species clip goes when it was cut from this listen: its window is one of these windows.
        func key(_ scientific: String, _ time: Date) -> String { scientific + "|" + String(time.timeIntervalSince1970) }
        let times = Set((gone + live).map { key($0.scientific, $0.time) })
        let clips: [SpeciesClipRecord] = names.compactMap { clip(for: $0) }.filter { times.contains(key($0.scientific, $0.time)) }

        var counts: [String: Int] = [:]
        for d in gone { counts[d.common, default: 0] += 1 }
        let birds: [String] = counts.sorted { a, b in a.value != b.value ? a.value > b.value : a.key < b.key }.map(\.key)
        let plan = RemovalPlan(detections: gone.count, sightings: emptied.count, autoClips: autoClips.count, speciesClip: !clips.isEmpty)
        if dryRun || gone.isEmpty { return (plan, birds) }

        clips.forEach { deleteClip(for: $0.scientific) }
        gone.forEach(context.delete)
        for rec in autoClips {
            try? FileManager.default.removeItem(at: rec.fileURL)
            context.delete(rec)
        }
        for sid in touched {
            guard let s = try context.fetch(FetchDescriptor<SightingRecord>(predicate: #Predicate { $0.id == sid })).first else { continue }
            let rest = left.filter { $0.sightingId == sid }.sorted { $0.time < $1.time }
            if rest.isEmpty { context.delete(s) } else { s.rebuild(from: rest) }
        }
        try context.save()
        return (plan, birds)
    }

    // MARK: Everything (#177)

    /// What "Delete all data" removes: every sighting, window and recording (with its sound file).
    struct Totals: Equatable {
        var sightings = 0, windows = 0, recordings = 0
        var bytes = 0
    }

    func totals() throws -> Totals {
        let recordings = try context.fetch(FetchDescriptor<RecordingRecord>())
        return Totals(sightings: try context.fetchCount(FetchDescriptor<SightingRecord>()),
                      windows: try context.fetchCount(FetchDescriptor<DetectionRecord>()),
                      recordings: recordings.count, bytes: recordings.reduce(0) { $0 + $1.bytes })
    }

    /// Settings › Data › "Delete all recordings and detections" (the web app's `clearAllData`); no undo.
    func deleteAll() throws {
        // Each recording's own file, never the whole folder: only what this store lists goes.
        for rec in try context.fetch(FetchDescriptor<RecordingRecord>()) { try? FileManager.default.removeItem(at: rec.fileURL) }
        for clip in try context.fetch(FetchDescriptor<SpeciesClipRecord>()) { try? FileManager.default.removeItem(at: clip.fileURL) }
        try context.delete(model: SpeciesClipRecord.self)
        try context.delete(model: DetectionRecord.self)
        try context.delete(model: SightingRecord.self)
        try context.delete(model: RecordingRecord.self)
        try context.save()
    }

    // MARK: A whole day (#168)

    /// What a day holds, as the lists show it: sightings by their last time, recordings by when they were made.
    struct DayContents: Equatable {
        var sightings = 0
        var recordings = 0
        var isEmpty: Bool { sightings == 0 && recordings == 0 }
    }

    static func dayRange(_ day: Date, calendar: Calendar = .current) -> Range<Date> {
        let start = calendar.startOfDay(for: day)
        return start..<(calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400))
    }

    func contents(of day: Date, calendar: Calendar = .current) throws -> DayContents {
        let r = Self.dayRange(day, calendar: calendar)
        let (a, b) = (r.lowerBound, r.upperBound)
        return DayContents(
            sightings: try context.fetchCount(FetchDescriptor<SightingRecord>(predicate: #Predicate { $0.lastTime >= a && $0.lastTime < b })),
            recordings: try context.fetchCount(FetchDescriptor<RecordingRecord>(predicate: #Predicate { $0.createdAt >= a && $0.createdAt < b })))
    }

    /// Deletes everything from one day: its sightings with their windows, its recordings with their sound and windows,
    /// and any other window heard that day. A sighting from another day that lost windows is rebuilt from the rest
    /// (or goes, if none are left); a recording from another day whose windows all went goes too, as when deleting
    /// one sighting. Returns what was deleted.
    @discardableResult
    func deleteDay(_ day: Date, calendar: Calendar = .current) throws -> DayContents {
        let r = Self.dayRange(day, calendar: calendar)
        let (a, b) = (r.lowerBound, r.upperBound)
        let sightings = try context.fetch(FetchDescriptor<SightingRecord>(predicate: #Predicate { $0.lastTime >= a && $0.lastTime < b }))
        let recordings = try context.fetch(FetchDescriptor<RecordingRecord>(predicate: #Predicate { $0.createdAt >= a && $0.createdAt < b }))
        let sightingIds = Set(sightings.map(\.id)), recordingIds = Set(recordings.map(\.id))

        let all = try context.fetch(FetchDescriptor<DetectionRecord>())
        let going = all.filter { d in
            r.contains(d.time) || d.sightingId.map(sightingIds.contains) == true || d.recordingId.map(recordingIds.contains) == true
        }
        let goingIds = Set(going.map(\.id))
        let otherSightings = Set(going.compactMap(\.sightingId)).subtracting(sightingIds)
        let otherRecordings = Set(going.compactMap(\.recordingId)).subtracting(recordingIds)

        going.forEach(context.delete)
        sightings.forEach(context.delete)
        for rec in recordings {
            try? FileManager.default.removeItem(at: rec.fileURL)
            context.delete(rec)
        }
        let left = all.filter { !goingIds.contains($0.id) }
        for sid in otherSightings {
            guard let s = try context.fetch(FetchDescriptor<SightingRecord>(predicate: #Predicate { $0.id == sid })).first else { continue }
            let rest = left.filter { $0.sightingId == sid }.sorted { $0.time < $1.time }
            if rest.isEmpty { context.delete(s) } else { s.rebuild(from: rest) }
        }
        for rid in otherRecordings where !left.contains(where: { $0.recordingId == rid }) {
            if let rec = recording(id: rid) {
                try? FileManager.default.removeItem(at: rec.fileURL)
                context.delete(rec)
            }
        }
        try context.save()
        return DayContents(sightings: sightings.count, recordings: recordings.count)
    }
}

extension SightingStore {
    /// The sighting that a recording's bird belongs to (#226). By time: a clip is one window of a sighting, whose own
    /// `recordingId` is its best window's.
    func sighting(of scientific: String, in recordingId: String) -> SightingRecord? {
        var found = FetchDescriptor<DetectionRecord>(predicate: #Predicate { $0.recordingId == recordingId && $0.scientific == scientific })
        found.fetchLimit = 1
        guard let time = (try? context.fetch(found))?.first?.time else { return nil }
        var d = FetchDescriptor<SightingRecord>(predicate: #Predicate { $0.scientific == scientific && $0.firstTime <= time && $0.lastTime >= time })
        d.fetchLimit = 1
        return (try? context.fetch(d))?.first
    }
}
