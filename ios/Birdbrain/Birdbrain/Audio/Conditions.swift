import Accelerate
import Foundation

/// The listening-conditions indicator (DECISIONS.md #26, #185), as the web app's `src/audio/conditions.ts`: once per
/// second of raw (unfiltered) sound, "Too quiet" below -50 dBFS, otherwise "Windy" when at least 60 % of the energy
/// up to 15 kHz sits below 150 Hz (Hann-windowed 2048-point FFTs), otherwise "Good". Guidance only: it never stops
/// listening. `ConditionsTests` checks it against the web app's own output.
nonisolated enum Conditions {
    static let quietDBFS = -50.0
    static let windyLowRatio = 0.6
    static let lowBandHz = 150.0
    static let analysisBandHz = 15_000.0
    static let fftSize = 2048

    enum Label: String, Sendable { case tooQuiet = "too-quiet", windy, good }

    struct Assessment: Equatable, Sendable {
        let rmsDb: Double
        /// Share of the energy up to 15 kHz that sits below 150 Hz.
        let lowFreqRatio: Double
        let label: Label
        let title: String
        let advice: String
    }

    static func assess(rmsDb: Double, lowFreqRatio: Double) -> Assessment {
        if rmsDb < quietDBFS {
            return Assessment(rmsDb: rmsDb, lowFreqRatio: lowFreqRatio, label: .tooQuiet, title: "Too quiet",
                              advice: "Very quiet. Check the mic isn’t covered, or move closer.")
        }
        if lowFreqRatio >= windyLowRatio {
            return Assessment(rmsDb: rmsDb, lowFreqRatio: lowFreqRatio, label: .windy, title: "Windy",
                              advice: "Rumble from wind, handling or traffic. Shield the mic or turn from the wind.")
        }
        return Assessment(rmsDb: rmsDb, lowFreqRatio: lowFreqRatio, label: .good, title: "Good", advice: "Sound looks good.")
    }

    /// The level and the low-band share of one block of raw samples (`measureConditions`).
    static func measure(_ samples: [Float], sampleRate: Double = 48_000) -> (rmsDb: Double, lowFreqRatio: Double) {
        let sum = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
        let rmsDb = 20 * log10((sum / Double(max(1, samples.count))).squareRoot() + 1e-9)

        let n = fftSize
        let hzPerBin = sampleRate / Double(n)
        let lowBins = max(1, Int((lowBandHz / hzPerBin + 0.5).rounded(.down)))
        let topBin = min(n / 2, Int((analysisBandHz / hzPerBin + 0.5).rounded(.down)))
        let window = VizMath.hann(n)
        guard let setup = vDSP_DFT_zop_CreateSetupD(nil, vDSP_Length(n), .FORWARD) else { return (rmsDb, 0) }
        defer { vDSP_DFT_DestroySetupD(setup) }
        var re = [Double](repeating: 0, count: n), im = re, outRe = re, outIm = re
        var low = 0.0, total = 0.0, frames = 0
        var start = 0
        while start + n <= samples.count {
            for i in 0..<n { re[i] = Double(samples[start + i]) * window[i]; im[i] = 0 }
            vDSP_DFT_ExecuteD(setup, re, im, &outRe, &outIm)
            for k in 1..<topBin {
                let p = outRe[k] * outRe[k] + outIm[k] * outIm[k]
                total += p
                if k < lowBins { low += p }
            }
            frames += 1
            start += n
        }
        return (rmsDb, frames == 0 || total <= 0 ? 0 : low / total)
    }

    /// Collects raw sound and gives an assessment for each full second (`ConditionsMeter`).
    struct Meter {
        let sampleRate: Double
        private var buffer: [Float] = []
        private(set) var current: Assessment?

        init(sampleRate: Double = 48_000) { self.sampleRate = sampleRate }

        /// The assessments of the seconds this chunk completed, oldest first.
        @discardableResult
        mutating func push(_ chunk: [Float]) -> [Assessment] {
            let size = Int(sampleRate.rounded())
            var made: [Assessment] = []
            var i = 0
            while i < chunk.count {
                let take = min(chunk.count - i, size - buffer.count)
                buffer.append(contentsOf: chunk[i..<(i + take)])
                i += take
                if buffer.count == size {
                    let m = Conditions.measure(buffer, sampleRate: sampleRate)
                    let a = Conditions.assess(rmsDb: m.rmsDb, lowFreqRatio: m.lowFreqRatio)
                    current = a
                    made.append(a)
                    buffer.removeAll(keepingCapacity: true)
                }
            }
            return made
        }

        mutating func reset() {
            buffer.removeAll(keepingCapacity: true)
            current = nil
        }
    }
}
