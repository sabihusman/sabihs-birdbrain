import Foundation
import onnxruntime

/// An ONNX model loaded with ONNX Runtime's C API: one float32 input in, float32 outputs out.
/// Not thread-safe: use one session from one queue at a time.
public final class OnnxSession: @unchecked Sendable {
    public struct Error: LocalizedError {
        public let message: String
        public var errorDescription: String? { "ONNX Runtime: \(message)" }
    }

    /// Where the model runs. `.coreML` lets ONNX Runtime hand the parts Core ML supports to Apple's chips
    /// (GPU, Neural Engine); the rest stays on the CPU.
    public enum Device: Sendable { case cpu, coreML }

    private let session: OpaquePointer
    private let memoryInfo: OpaquePointer

    public init(modelPath: String, threads: Int = 2, device: Device = .cpu) throws {
        let env = try Self.environment()
        var options: OpaquePointer?
        try check(api.CreateSessionOptions!(&options))
        defer { api.ReleaseSessionOptions!(options) }
        try check(api.SetIntraOpNumThreads!(options, Int32(threads)))
        try check(api.SetSessionGraphOptimizationLevel!(options, ORT_ENABLE_ALL))
        if device == .coreML {
            try check(OrtSessionOptionsAppendExecutionProvider_CoreML(options, UInt32(COREML_FLAG_CREATE_MLPROGRAM.rawValue)))
        }
        var session: OpaquePointer?
        try check(modelPath.withCString { api.CreateSession!(env, $0, options, &session) })
        var memoryInfo: OpaquePointer?
        do {
            try check(api.CreateCpuMemoryInfo!(OrtArenaAllocator, OrtMemTypeDefault, &memoryInfo))
        } catch {
            api.ReleaseSession!(session)
            throw error
        }
        self.session = session!
        self.memoryInfo = memoryInfo!
    }

    deinit {
        api.ReleaseMemoryInfo!(memoryInfo)
        api.ReleaseSession!(session)
    }

    /// Runs the model on one float32 tensor named `input` with `shape`, and returns the float32 output `output`
    /// (only that output is computed).
    public func run(input: String, data: [Float], shape: [Int64], output: String) throws -> [Float] {
        var data = data
        var shape = shape
        var inputValue: OpaquePointer?
        try data.withUnsafeMutableBufferPointer { buffer in
            try check(api.CreateTensorWithDataAsOrtValue!(
                memoryInfo, buffer.baseAddress, buffer.count * MemoryLayout<Float>.stride,
                &shape, shape.count, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &inputValue))
        }
        defer { api.ReleaseValue!(inputValue) }

        var outputValue: OpaquePointer?
        try data.withUnsafeMutableBufferPointer { _ in // keeps `data` alive and in place while the model reads it
            try input.withCString { inputName in
                try output.withCString { outputName in
                    var inputNames: [UnsafePointer<CChar>?] = [inputName]
                    var outputNames: [UnsafePointer<CChar>?] = [outputName]
                    var inputs: [OpaquePointer?] = [inputValue]
                    try check(api.Run!(session, nil, &inputNames, &inputs, 1, &outputNames, 1, &outputValue))
                }
            }
        }
        defer { api.ReleaseValue!(outputValue) }

        var info: OpaquePointer?
        try check(api.GetTensorTypeAndShape!(outputValue, &info))
        defer { api.ReleaseTensorTypeAndShapeInfo!(info) }
        var count = 0
        try check(api.GetTensorShapeElementCount!(info, &count))
        var raw: UnsafeMutableRawPointer?
        try check(api.GetTensorMutableData!(outputValue, &raw))
        guard let raw else { throw Error(message: "the output \(output) has no data") }
        return Array(UnsafeBufferPointer(start: raw.assumingMemoryBound(to: Float.self), count: count))
    }

    // MARK: - The C API

    /// One ONNX Runtime environment for the whole app.
    private static let sharedEnvironment: Result<OpaquePointer, Swift.Error> = Result {
        var env: OpaquePointer?
        try check(api.CreateEnv!(ORT_LOGGING_LEVEL_WARNING, "Birdbrain", &env))
        return env!
    }

    private static func environment() throws -> OpaquePointer { try sharedEnvironment.get() }
}

/// ONNX Runtime's table of C functions, for the API version these headers describe.
private let api: OrtApi = OrtGetApiBase()!.pointee.GetApi!(UInt32(ORT_API_VERSION))!.pointee

/// Throws ONNX Runtime's message when a call returns a status (nil means success).
private func check(_ status: OpaquePointer?) throws {
    guard let status else { return }
    let message = api.GetErrorMessage!(status).map { String(cString: $0) } ?? "unknown error"
    api.ReleaseStatus!(status)
    throw OnnxSession.Error(message: message)
}
