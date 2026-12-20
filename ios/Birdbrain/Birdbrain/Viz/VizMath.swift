import Accelerate
import Foundation

/// The live visuals' maths, ported from the web app (`src/ui/viz/colormap.ts`, `autoscale.ts`,
/// `static-spectrogram.ts`; DECISIONS.md #164). `VizTests` checks them against the TypeScript's own output.
nonisolated enum VizMath {
    static let fftSize = 1024 // SPEC_FFT
    static let maxHz = 15_000.0 // SPEC_MAX_HZ
    /// A full-scale sine through a Hann window peaks at N/4, so 4/N reads 0 dBFS.
    static let magScale = 4.0 / Double(fftSize)
    static let maxBin = Int(maxHz / Double(BirdNETAudio.sampleRate) * Double(fftSize)) // 320

    /// The Inferno-like colour map as 256 RGB entries (`INFERNO`); the web app stores it in a Uint8ClampedArray,
    /// which rounds halves to even.
    static let inferno: [UInt8] = {
        let anchors: [(Double, [Double])] = [
            (0.0, [0, 0, 4]), (0.13, [27, 12, 65]), (0.25, [74, 12, 107]), (0.38, [120, 28, 109]), (0.5, [165, 44, 96]),
            (0.63, [207, 68, 70]), (0.75, [237, 105, 37]), (0.88, [251, 155, 6]), (1.0, [252, 255, 164]),
        ]
        var table = [UInt8](repeating: 0, count: 256 * 3)
        for i in 0..<256 {
            let t = Double(i) / 255
            var k = 0
            while k < anchors.count - 2 && t > anchors[k + 1].0 { k += 1 }
            let (t0, c0) = anchors[k], (t1, c1) = anchors[k + 1]
            let f = (t - t0) / (t1 - t0)
            for c in 0..<3 {
                table[i * 3 + c] = UInt8(max(0, min(255, (c0[c] + (c1[c] - c0[c]) * f).rounded(.toNearestOrEven))))
            }
        }
        return table
    }()

    /// Periodic Hann window (`hannWindow`).
    static func hann(_ n: Int) -> [Double] { (0..<n).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n)) } }

    static func magToDb(_ mag: Double) -> Double { 20 * log10(mag + 1e-9) }

    /// One column in dB per row, row 0 the highest frequency, linear between FFT bins (`columnDb`). `mags` are the
    /// FFT magnitudes |X[k]| for k = 0…maxBin.
    static func columnDb(mags: [Double], rows: Int, maxBin: Int = maxBin, scale: Double = magScale) -> [Float] {
        (0..<rows).map { y in
            let binF = Double(rows - 1 - y) / Double(rows - 1) * Double(maxBin)
            let b0 = Int(binF.rounded(.down)), b1 = min(maxBin, b0 + 1), f = binF - Double(b0)
            return Float(magToDb(mags[b0] * scale * (1 - f) + mags[b1] * scale * f))
        }
    }

    /// Peak follower: jumps up at once, decays by `release` per update (`PeakFollower`).
    struct PeakFollower {
        let release: Double
        let floor: Double
        private(set) var value = 0.0
        init(release: Double = 0.9, floor: Double = 1e-4) { self.release = release; self.floor = floor }
        mutating func update(_ instant: Double) -> Double {
            value = max(instant, value * release, floor)
            return value
        }
        mutating func reset() { value = 0 }
    }

    static let maxWaveformGain = 100.0

    /// The gain that brings `peak` to full scale, rounded to a readable "×N" (`gainForPeak`).
    static func gain(forPeak peak: Double, maxGain: Double = maxWaveformGain) -> Double {
        guard peak > 0 else { return maxGain }
        let g = min(maxGain, 1 / peak)
        if g < 1.5 { return 1 }
        if g < 10 { return (g + 0.5).rounded(.down) }
        return ((g / 5 + 0.5).rounded(.down)) * 5
    }

    /// The spectrogram's colour window: the top follows the loudest bin of recent columns, the bottom 60 dB under
    /// it (`AdaptiveDbRange`).
    struct AdaptiveDbRange {
        let spanDb = 60.0
        let releaseDbPerColumn = 0.25
        let minTopDb = -70.0
        private(set) var topDb = -70.0
        var bottomDb: Double { topDb - spanDb }

        mutating func update(_ columnMaxDb: Double) -> Double {
            topDb = max(columnMaxDb, topDb - releaseDbPerColumn, minTopDb)
            return topDb
        }

        func index(_ db: Double) -> Int {
            Int((max(0, min(1, (db - bottomDb) / spanDb)) * 255 + 0.5).rounded(.down))
        }

        mutating func reset() { topDb = minTopDb }
    }

    /// FFT magnitudes |X[k]|, k = 0…maxBin, of `frame` (fftSize samples) after the Hann window, with vDSP.
    final class Spectrum {
        private let setup: FFTSetupD
        private let window: [Double]
        private let log2n = vDSP_Length(log2(Double(VizMath.fftSize)))

        init() {
            setup = vDSP_create_fftsetupD(log2n, FFTRadix(kFFTRadix2))!
            window = VizMath.hann(VizMath.fftSize)
        }

        deinit { vDSP_destroy_fftsetupD(setup) }

        func magnitudes(_ frame: ArraySlice<Float>) -> [Double] {
            let n = VizMath.fftSize
            let x = vDSP.multiply(frame.map(Double.init), window)
            var real = [Double](repeating: 0, count: n / 2), imag = [Double](repeating: 0, count: n / 2)
            var mags = [Double](repeating: 0, count: VizMath.maxBin + 1)
            real.withUnsafeMutableBufferPointer { rp in
                imag.withUnsafeMutableBufferPointer { ip in
                    var split = DSPDoubleSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    x.withUnsafeBytes { raw in
                        vDSP_ctozD(raw.bindMemory(to: DSPDoubleComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(n / 2))
                    }
                    vDSP_fft_zripD(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    // vDSP's packed real FFT is twice the usual scale; bin 0 holds DC in realp (Nyquist in imagp).
                    for k in 0...VizMath.maxBin {
                        let re = rp[k], im = k == 0 ? 0 : ip[k]
                        mags[k] = (re * re + im * im).squareRoot() / 2
                    }
                }
            }
            return mags
        }
    }
}
