import Foundation

/// 48 kHz → 32 kHz for BirdNET+ V3.0: a port of the web app's `resample48to32` (`src/audio/resample-32k.ts`,
/// DECISIONS.md #133, #151), the same two windowed-sinc kernels (64 taps, Blackman window, low-pass at 15.2 kHz) and
/// the same arithmetic: taps rounded to float32 as a `Float32Array` stores them, sums in doubles, samples out in
/// float32. `Resample32kTests` compares it with the TypeScript's output.
nonisolated enum Resample32k {
    static let halfTaps = 32
    static let cutoffHz = 15_200.0
    static let inputRate = 48_000.0

    static let kernels: [[Float]] = [kernel(phase: 0), kernel(phase: 0.5)]

    private static func kernel(phase: Double) -> [Float] {
        let fc = cutoffHz / inputRate // cycles per input sample
        var taps = [Float](repeating: 0, count: 2 * halfTaps)
        var sum = 0.0
        for j in taps.indices {
            let d = Double(j - halfTaps + 1) - phase
            let sinc = d == 0 ? 2 * fc : sin(2 * Double.pi * fc * d) / (Double.pi * d)
            let w = 0.42 + 0.5 * cos(Double.pi * d / Double(halfTaps)) + 0.08 * cos(2 * Double.pi * d / Double(halfTaps))
            taps[j] = Float(sinc * max(0, w))
            sum += Double(taps[j])
        }
        for j in taps.indices { taps[j] = Float(Double(taps[j]) / sum) } // unity gain at 0 Hz
        return taps
    }

    /// 48 kHz in, 32 kHz out (two thirds of the length, rounded down). Samples outside the input count as silence.
    static func resample(_ input: [Float]) -> [Float] {
        let count = input.count * 2 / 3
        var out = [Float](repeating: 0, count: count)
        input.withUnsafeBufferPointer { x in
            for k in 0..<2 {
                kernels[k].withUnsafeBufferPointer { taps in
                    // Even outputs sit on input sample 3n/2, odd ones halfway between two.
                    for n in stride(from: k, to: count, by: 2) {
                        let start = n * 3 / 2 - halfTaps + 1
                        let from = max(0, -start)
                        let to = min(taps.count, x.count - start)
                        var acc = 0.0
                        if from < to {
                            for j in from..<to { acc += Double(taps[j]) * Double(x[start + j]) }
                        }
                        out[n] = Float(acc)
                    }
                }
            }
        }
        return out
    }
}
