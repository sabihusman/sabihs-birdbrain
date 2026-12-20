import AVFoundation
import Observation
import UIKit

/// The Listen screen's state: microphone permission, start/stop, the live level, and BirdNET+ V3.0's verdict on each
/// 3 s window (DECISIONS.md #148, #149), filtered by the location model for where the phone is this week (#150).
@Observable
final class ListenModel {
    enum State: Equatable {
        case idle
        case starting
        case listening
        /// A call, Siri or an alarm has the microphone.
        case interrupted
        /// Microphone permission was refused; only Settings can change that.
        case denied
        case failed(String)
    }

    /// A bird heard since Start, with its best confidence.
    struct HeardBird: Identifiable {
        let species: Species
        var best: Float
        var windows: Int
        var lastHeard: Date
        var id: Int { species.index }
    }

    private(set) var state: State = .idle
    /// 0–1, for the meter: the level on a -60…0 dBFS scale, smoothed.
    private(set) var meter: Double = 0
    private(set) var windowCount = 0
    /// Windows that arrived while the model was still busy with the one before (the web app skips them too, #6).
    private(set) var skipped = 0
    private(set) var inputRate: Double?
    private(set) var startedAt: Date?
    /// Birds at or above the threshold in the newest window.
    private(set) var current: [Detection] = []
    /// The newest window's most confident bird, whatever its confidence (shown small, as a hint).
    private(set) var bestGuess: Detection?
    /// Birds heard since Start, most recent first.
    private(set) var heard: [HeardBird] = []
    /// Birds matched at or above the threshold that the location model does not expect here this week: held back
    /// from the lists above, but counted and shown on request, never dropped in silence (the web app's #93).
    private(set) var notUsual: [HeardBird] = []
    /// The location model's confidences for the phone's position and this week; `nil` = no location, no filter.
    private(set) var locationConfidences: [Float]?
    /// The BirdNET week the filter was worked out for (the position itself is not kept).
    private(set) var filterWeek: Int?
    let location = LocationService()
    /// Seconds the model took for the newest window.
    private(set) var lastInferenceSeconds: Double?
    private(set) var modelError: String?

    let threshold = Detections.defaultThreshold

    private let capture = MicrophoneCapture()
    private let modelQueue = DispatchQueue(label: "Birdbrain.BirdNET", qos: .userInitiated)
    @ObservationIgnored private nonisolated(unsafe) var classifier: (any BirdClassifier)?
    /// The model's name once loaded ("BirdNET+ V3.0", as the web app for accounts; DECISIONS.md #151).
    private(set) var modelName: String?
    private var busy = false

    init() {
        capture.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in self?.handle(event) }
        }
    }

    var isActive: Bool { [.starting, .listening, .interrupted].contains(state) }

    func toggle() async {
        if isActive { stop() } else { await start() }
    }

    func start() async {
        state = .starting
        guard await AVAudioApplication.requestRecordPermission() else {
            state = .denied
            return
        }
        do {
            try await loadModel()
            windowCount = 0
            skipped = 0
            current = []
            bestGuess = nil
            heard = []
            notUsual = []
            try capture.start()
            startedAt = .now
            state = .listening
            Task { await updateLocationFilter() }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop() {
        capture.stop()
        state = .idle
        meter = 0
        startedAt = nil
    }

    func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    /// Loads BirdNET once, off the main thread (compiling the models takes a moment).
    private func loadModel() async throws {
        if classifier != nil { return }
        let loaded: any BirdClassifier = try await withCheckedThrowingContinuation { done in
            modelQueue.async { done.resume(with: Result { try BirdNETV3Classifier() as any BirdClassifier }) }
        }
        classifier = loaded
        modelName = loaded.name
    }

    /// Finds the phone's position and runs the location model for this BirdNET week. Listening does not wait for it:
    /// until it is ready (or if location is refused) every species can show, as the banner says.
    func updateLocationFilter() async {
        guard let classifier, let here = await location.currentLocation() else { return }
        let lat = here.coordinate.latitude, lon = here.coordinate.longitude
        let week = BirdNETWeek.of(.now)
        let result: Result<[Float], Error> = await withCheckedContinuation { done in
            modelQueue.async { done.resume(returning: Result { try classifier.locationConfidences(latitude: lat, longitude: lon, week: week) }) }
        }
        if case .success(let confidences) = result {
            locationConfidences = confidences
            filterWeek = week
        }
    }

    func banner(open: Bool) -> LocationBanner {
        LocationBanner(hasLocation: locationConfidences != nil, locating: location.status == .locating,
                       heldBack: notUsual.count, open: open)
    }

    private func analyse(_ window: Windower.Window) {
        guard let classifier else { return }
        if busy {
            skipped += 1
            return
        }
        busy = true
        modelQueue.async { [weak self] in
            let start = Date()
            let result = Result { try classifier.confidences(for: window.samples) }
            let seconds = Date().timeIntervalSince(start)
            Task { @MainActor [weak self] in self?.finish(result, seconds: seconds, species: classifier.species) }
        }
    }

    private func finish(_ result: Result<[Float], Error>, seconds: Double, species: [Species]) {
        busy = false
        lastInferenceSeconds = seconds
        guard isActive else { return }
        switch result {
        case .success(let confidences):
            modelError = nil
            let ranked = Detections.ranked(confidences, species: species, location: locationConfidences)
            current = Detections.selected(ranked, threshold: threshold)
            bestGuess = ranked.first { $0.species.isBird && $0.inRange }
            let held = Detections.selected(ranked, threshold: threshold, applyLocation: false).filter { !$0.inRange }
            let now = Date.now
            for d in current { Self.add(d, at: now, to: &heard) }
            for d in held { Self.add(d, at: now, to: &notUsual) }
        case .failure(let error):
            modelError = error.localizedDescription
        }
    }

    /// Counts a detection into a list of birds, moving the bird to the top.
    private static func add(_ d: Detection, at time: Date, to list: inout [HeardBird]) {
        if let i = list.firstIndex(where: { $0.species == d.species }) {
            var bird = list.remove(at: i)
            bird.best = max(bird.best, d.confidence)
            bird.windows += 1
            bird.lastHeard = time
            list.insert(bird, at: 0)
        } else {
            list.insert(HeardBird(species: d.species, best: d.confidence, windows: 1, lastHeard: time), at: 0)
        }
    }

    private func handle(_ event: MicrophoneCapture.Event) {
        switch event {
        case .level(let rms):
            guard state == .listening else { return }
            let db = 20 * log10(max(Double(rms), 1e-6))
            let target = min(1, max(0, (db + 60) / 60))
            // Rise fast, fall slowly, like a level meter.
            meter = target > meter ? target : meter * 0.85 + target * 0.15
        case .window(let window):
            windowCount += 1
            analyse(window)
        case .inputRate(let rate):
            inputRate = rate
        case .interrupted:
            state = .interrupted
            meter = 0
        case .resumed:
            if state == .interrupted { state = .listening }
        case .failed(let message):
            state = .failed(message)
            meter = 0
            startedAt = nil
        }
    }
}
