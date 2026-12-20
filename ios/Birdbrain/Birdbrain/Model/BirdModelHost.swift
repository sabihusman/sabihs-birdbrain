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

    /// "v3.0" or "v2.4", as detections record it.
    var tag: String { name == "BirdNET V2.4" ? "v2.4" : "v3.0" }

    /// Loads BirdNET+ V3.0 once, off the main thread (compiling the models takes a moment).
    @discardableResult
    func load() async throws -> any BirdClassifier {
        if let classifier { return classifier }
        let loaded: any BirdClassifier = try await withCheckedThrowingContinuation { done in
            queue.async { done.resume(with: Result { try BirdNETV3Classifier() as any BirdClassifier }) }
        }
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
