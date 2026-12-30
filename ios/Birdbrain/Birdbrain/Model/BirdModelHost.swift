import Foundation
import Observation

/// The one BirdNET model of the app, loaded once and run on one serial queue, so Listen and file imports never run
/// it at the same time (a classifier is used from one thread at a time; DECISIONS.md #157).
@Observable
final class BirdModelHost {
    static let shared = BirdModelHost()

    /// Every model call goes through here, in order.
    @ObservationIgnored let queue = DispatchQueue(label: "Birdbrain.BirdNET", qos: .userInitiated)
    @ObservationIgnored private(set) nonisolated(unsafe) var classifier: (any BirdClassifier)?
    /// "BirdNET+ V3.0" once loaded.
    private(set) var name: String?

    /// The model, as detections record it. The app carries only BirdNET+ V3.0 (DECISIONS.md #231); older sightings can say "v2.4".
    let tag = "v3.0"

    /// The load under way: a second caller waits for it instead of loading the model twice (#216).
    @ObservationIgnored private var loading: Task<any BirdClassifier, Error>?

    /// Loads the model once, off the main thread (compiling it takes a moment).
    @discardableResult
    func load() async throws -> any BirdClassifier {
        if let classifier { return classifier }
        let task = loading ?? Task { [queue] in
            try await withCheckedThrowingContinuation { done in
                queue.async { done.resume(with: Result { try BirdNETV3Classifier() as any BirdClassifier }) }
            }
        }
        loading = task
        defer { loading = nil }
        let loaded = try await task.value
        if let classifier { return classifier }
        classifier = loaded
        name = loaded.name
        return loaded
    }

    /// Runs `work` with the model on its queue, loading it first if needed.
    func run<T: Sendable>(_ work: @escaping @Sendable (any BirdClassifier) throws -> T) async throws -> T {
        let classifier = try await load()
        return try await withCheckedThrowingContinuation { done in
            queue.async { done.resume(with: Result { try work(classifier) }) }
        }
    }
}
