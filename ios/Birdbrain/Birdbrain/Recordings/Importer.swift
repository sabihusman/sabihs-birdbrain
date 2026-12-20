import Foundation
import Observation
import SwiftData

/// Imports a sound file and names the birds in it (DECISIONS.md #157), as the web app's "Import audio file": the
/// sound is saved as a recording (raw, mono 48 kHz WAV, at most 60 s), then every 3 s window, a new one every 1.5 s,
/// goes through the 150 Hz low-cut and BirdNET, with the location filter Listen worked out when there is one. Birds at
/// or above the threshold are saved as detections of that recording; the recording is its own stream of sightings.
@Observable
final class Importer {
    enum State: Equatable {
        case idle
        case reading(String)
        case analysing(name: String, done: Int, total: Int)
        case finished(name: String, birds: Int, capped: Bool)
        case failed(String)
    }

    private(set) var state: State = .idle
    @ObservationIgnored private let host = BirdModelHost.shared

    var busy: Bool {
        switch state {
        case .reading, .analysing: true
        default: false
        }
    }

    /// `location`: the location model's confidences for where the phone is (from Listen), or nil for no filter.
    func importFile(_ url: URL, store: SightingStore, location: [Float]?, threshold: Float? = nil) async {
        let name = url.deletingPathExtension().lastPathComponent
        state = .reading(name)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            // Copy first: a file from another app may be gone once the picker closes.
            let copy = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
            try FileManager.default.copyItem(at: url, to: copy)
            defer { try? FileManager.default.removeItem(at: copy) }
            let decoded = try await Task.detached { try FileImport.decode(copy) }.value
            let now = Date.now
            let recording = try store.saveRecording(decoded.samples, name: name, time: now, position: nil, source: "import")
            try store.context.save()

            let birds = try await analyse(recording, samples: decoded.samples, store: store, location: location,
                                          threshold: threshold ?? AppSettings.shared.threshold, source: "import")
            state = .finished(name: name, birds: birds, capped: decoded.capped)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// A recording saved with "● Record" (#173), analysed when it is opened, as the web app does: its whole length
    /// (up to the 10 minute limit), the detections stamped with when and where it was recorded.
    func analyseRecording(_ recording: RecordingRecord, store: SightingStore, location: [Float]?,
                          threshold: Float? = nil) async {
        guard !busy else { return }
        state = .reading(recording.name)
        do {
            let url = recording.fileURL
            let decoded = try await Task.detached { try FileImport.decode(url, maxSeconds: ListenModel.maxRecordingSeconds) }.value
            let birds = try await analyse(recording, samples: decoded.samples, store: store, location: location,
                                          threshold: threshold ?? AppSettings.shared.threshold, source: recording.source)
            state = .finished(name: recording.name, birds: birds, capped: false)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Every 3 s window, a new one every 1.5 s, through the low-cut and BirdNET; the birds saved as the recording's.
    private func analyse(_ recording: RecordingRecord, samples: [Float], store: SightingStore, location: [Float]?,
                         threshold: Float, source: String) async throws -> Int {
        var lowCut = LowCutFilter()
        let analysis = AppSettings.shared.lowCut ? lowCut.process(samples) : samples
        let plan = FileImport.planWindows(total: analysis.count)
        let position = recording.latitude.flatMap { lat in
            recording.longitude.map { Position(latitude: lat, longitude: $0, accuracy: recording.accuracy,
                                               fixTime: recording.fixTime ?? recording.createdAt) }
        }
        var birds = 0
        for (i, w) in plan.enumerated() {
            state = .analysing(name: recording.name, done: i, total: plan.count)
            let window = FileImport.extractWindow(analysis, offset: w.offsetSamples)
            let (confidences, species) = try await host.run { c in (try c.confidences(for: window), c.species) }
            let ranked = Detections.ranked(confidences, species: species, location: location)
            let found = Detections.selected(ranked, threshold: threshold, includeNonBird: AppSettings.shared.includeNonBird)
            let offset = Double(w.offsetSamples) / Double(BirdNETAudio.sampleRate)
            birds += try store.saveDetections(found.map { SightingStore.Heard(species: $0.species, confidence: Double($0.confidence)) },
                                              time: recording.createdAt.addingTimeInterval(offset), position: position,
                                              sessionId: recording.id, model: host.tag, source: source,
                                              recordingId: recording.id, offsetSec: offset).count
        }
        recording.analyzedAt = .now
        try store.context.save()
        return birds
    }
}
