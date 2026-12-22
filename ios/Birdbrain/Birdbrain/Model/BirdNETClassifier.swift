import Foundation
import LiteRT

/// BirdNET V2.4 on the iPhone (DECISIONS.md #149): the official TFLite models from BirdNET-Analyzer v1.5.1, run by
/// Google's LiteRT on the CPU.
///
/// - Audio model: one 3 s window, 144,000 samples at 48 kHz → 6,522 raw scores, turned into confidences with
///   BirdNET-Analyzer's `flat_sigmoid` (sigmoid, scores clipped to ±15). The model makes its own spectrograms.
///   The web app's TF.js model has the sigmoid inside; `BirdNETClassifierTests` checks the two agree.
/// - Location model: latitude, longitude, BirdNET week (or -1 for the whole year) → 6,522 confidences.
///
/// Not thread-safe: call it from one queue (`ListenModel` does).
nonisolated final class BirdNETClassifier: BirdClassifier, @unchecked Sendable {
    static let audioModelName = "BirdNET_GLOBAL_6K_V2.4_Model_FP32"
    static let locationModelName = "BirdNET_GLOBAL_6K_V2.4_MData_Model_V2_FP16"
    static let classCount = 6_522

    enum LoadError: LocalizedError {
        case missing(String)
        var errorDescription: String? {
            switch self {
            case .missing(let name):
                "The bird model is not in the app (\(name)). Run ios/scripts/fetch-models.sh, then build again."
            }
        }
    }

    let name = "BirdNET V2.4"
    let species: [Species]
    private let environment: Environment
    private let audioModel: CompiledModel
    private let locationModel: CompiledModel

    init(bundle: Bundle = .main, threads: Int = 2) throws {
        func path(_ name: String, _ type: String) throws -> String {
            guard let p = bundle.path(forResource: name, ofType: type) else { throw LoadError.missing("\(name).\(type)") }
            return p
        }
        species = try Species.list(labelsJSON: Data(contentsOf: URL(fileURLWithPath: path("labels", "json"))))
        let environment = try Environment()
        self.environment = environment
        func compile(_ file: String) throws -> CompiledModel {
            let options = try Options()
            try options.setHardwareAccelerators([.cpu])
            let cpu = try CpuOptions()
            try cpu.setNumThreads(threads)
            try options.addConcreteOptions(cpu)
            return try CompiledModel(filePath: file, environment: environment, options: options)
        }
        audioModel = try compile(path(Self.audioModelName, "tflite"))
        locationModel = try compile(path(Self.locationModelName, "tflite"))
    }

    /// Confidences (0–1) for one window of 144,000 samples at 48 kHz, in `species` order.
    func confidences(for window: [Float]) throws -> [Float] {
        precondition(window.count == BirdNETAudio.windowSamples, "a BirdNET window is 144,000 samples")
        let inputs = try audioModel.createInputBuffers()
        let outputs = try audioModel.createOutputBuffers()
        try inputs[0].write(window)
        try audioModel.run(inputs: inputs, outputs: outputs)
        let scores: [Float] = try outputs[0].read()
        return scores.map(Self.sigmoid)
    }

    /// The location model's confidences (0–1) that each species is found at a place in a BirdNET week
    /// (`BirdNETWeek.none` for the whole year).
    func locationConfidences(latitude: Double, longitude: Double, week: Int) throws -> [Float] {
        let inputs = try locationModel.createInputBuffers()
        let outputs = try locationModel.createOutputBuffers()
        try inputs[0].write([Float(latitude), Float(longitude), Float(week)])
        try locationModel.run(inputs: inputs, outputs: outputs)
        return try outputs[0].read()
    }

    /// BirdNET-Analyzer's `flat_sigmoid` at the default sensitivity: `1 / (1 + exp(-clip(x, -15, 15)))`.
    static func sigmoid(_ x: Float) -> Float {
        1 / (1 + exp(-min(15, max(-15, x))))
    }
}
