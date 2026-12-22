import Foundation

/// The web app's 150 Hz low-cut on the analysis path (`src/audio/highpass.ts`, DECISIONS.md #25, #149): a biquad
/// high-pass with Q 1 dB, coefficients as the Web Audio API specifies them, so wind and traffic rumble below
/// birdsong do not reach the model. Streaming: the filter state carries over from one chunk to the next.
nonisolated struct LowCutFilter {
    static let cutoffHz = 150.0
    static let qDecibels = 1.0

    let b0, b1, b2, a1, a2: Double
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    init(cutoffHz: Double = cutoffHz, sampleRate: Double = Double(BirdNETAudio.sampleRate), qDecibels: Double = qDecibels) {
        let w0 = 2 * Double.pi * cutoffHz / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / (2 * pow(10, qDecibels / 20))
        let a0 = 1 + alpha
        b0 = (1 + cosW) / 2 / a0
        b1 = -(1 + cosW) / a0
        b2 = (1 + cosW) / 2 / a0
        a1 = -2 * cosW / a0
        a2 = (1 - alpha) / a0
    }

    /// Filters a chunk (direct form I, state in doubles as JavaScript's numbers are).
    mutating func process(_ samples: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: samples.count)
        for i in samples.indices {
            let x0 = Double(samples[i])
            let y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            out[i] = Float(y0)
            x2 = x1; x1 = x0
            y2 = y1; y1 = y0
        }
        return out
    }

    mutating func reset() {
        x1 = 0; x2 = 0; y1 = 0; y2 = 0
    }
}
