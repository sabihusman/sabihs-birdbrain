import Foundation
import ONNXSession

/// What Listen needs from a bird model: its species list, confidences for one 3 s window at 48 kHz, and the location
/// model's confidences in the same species order.
nonisolated protocol BirdClassifier: AnyObject, Sendable {
    var name: String { get }
    var species: [Species] { get }
    func confidences(for window: [Float]) throws -> [Float]
    func locationConfidences(latitude: Double, longitude: Double, week: Int) throws -> [Float]
}

/// A model file is not in the app: the build was made without them.
nonisolated enum ModelLoadError: LocalizedError {
    case missing(String)
    var errorDescription: String? {
        switch self {
        case .missing(let name): "The bird model is not in the app (\(name)). Run ios/scripts/fetch-models.sh, then build again."
        }
    }
}

/// BirdNET+ V3.0 on the iPhone (DECISIONS.md #151): the web app's model files (Zenodo record 24362980, version
/// 3.0.1) through Microsoft's ONNX Runtime 1.31.1, as the web app's `V3Runner` (`src/model/v3-runner.ts`) runs them.
///
/// - Audio: each 48 kHz window becomes 96,000 samples at 32 kHz (`Resample32k`), → `predictions`, 11,725 confidences
///   (the sigmoid is part of the model).
/// - Location: latitude, longitude, BirdNET week → `probabilities`, 14,057 classes in the location model's own order,
///   rearranged into the audio model's (`geoToAudioOrder`): a sound class is never held back (1), a species the
///   location model does not know counts as not expected anywhere (0).
///
/// Not thread-safe: call it from one queue.
nonisolated final class BirdNETV3Classifier: BirdClassifier, @unchecked Sendable {
    static let audioModelName = "birdnet-v3.0-audio"
    static let locationModelName = "birdnet-v3.0-geo"
    static let labelsName = "birdnet-v3.0-labels"
    static let sampleRate = 32_000
    static let windowSamples = sampleRate * 3 // 96,000
    static let classCount = 11_725

    let name = "BirdNET+ V3.0"
    let species: [Species]
    /// The location model's output row for each audio class, -1 when it has none.
    let geoIndex: [Int]
    private let soundClass: [Bool]
    private let audio: OnnxSession
    private let location: OnnxSession

    init(bundle: Bundle = .main, threads: Int = 2, device: OnnxSession.Device = .cpu) throws {
        func path(_ name: String, _ type: String) throws -> String {
            guard let p = bundle.path(forResource: name, ofType: type) else {
                throw ModelLoadError.missing("\(name).\(type)")
            }
            return p
        }
        let list = try Species.v3List(labelsJSON: Data(contentsOf: URL(fileURLWithPath: path(Self.labelsName, "json"))))
        species = list.species
        geoIndex = list.geoIndex
        soundClass = list.species.map { Species.v3SoundGroups.contains($0.group ?? "") }
        audio = try OnnxSession(modelPath: path(Self.audioModelName, "onnx"), threads: threads, device: device)
        location = try OnnxSession(modelPath: path(Self.locationModelName, "onnx"), threads: threads, device: .cpu)
    }

    func confidences(for window: [Float]) throws -> [Float] {
        precondition(window.count == BirdNETAudio.windowSamples, "a window is 144,000 samples at 48 kHz")
        var x = Resample32k.resample(window)
        if x.count != Self.windowSamples { x = Array((x + [Float](repeating: 0, count: Self.windowSamples)).prefix(Self.windowSamples)) }
        return try audio.run(input: "input", data: x, shape: [1, Int64(Self.windowSamples)], output: "predictions")
    }

    func locationConfidences(latitude: Double, longitude: Double, week: Int) throws -> [Float] {
        let row = try location.run(input: "input", data: [Float(latitude), Float(longitude), Float(week)], shape: [1, 3],
                                   output: "probabilities")
        return Self.geoToAudioOrder(row, geoIndex: geoIndex, soundClass: soundClass)
    }

    /// The web app's `geoToAudioOrder` (`src/model/v3.ts`).
    static func geoToAudioOrder(_ geoRow: [Float], geoIndex: [Int], soundClass: [Bool]) -> [Float] {
        geoIndex.indices.map { i in
            let g = geoIndex[i]
            return g >= 0 ? geoRow[g] : (soundClass[i] ? 1 : 0)
        }
    }
}
