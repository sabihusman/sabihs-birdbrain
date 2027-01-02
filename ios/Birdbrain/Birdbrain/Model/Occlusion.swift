import Accelerate
import Foundation

/// "Why this ID" (DECISIONS.md #178), ported from the web app's occlusion analysis (`src/model/occlusion.ts`, the
/// worker's `handleOcclusion`, `src/ui/viz/why-overlay.ts`, `why-text.ts`, `why-plan.ts`; #11, #62, #85, #89).
///
/// The 3 s window is cut into a grid of time steps × mel-spaced pitch bands. Each part in turn is silenced in a
/// 1024/256 STFT, the sound is rebuilt, and the model runs again: how far the bird's confidence falls says how much
/// the ID relied on that part. `OcclusionTests` checks every step against the web app's own output.
nonisolated enum Occlusion {
    static let frameLength = 1024
    static let hop = 256
    /// The grid's bands run from 0 to 15 kHz, as the spectrogram does.
    static let maxHz = 15_000.0

    /// How finely the window is cut (Settings › Identification; the web app's "Why this ID" resolution).
    enum Grid: String, CaseIterable, Identifiable, Sendable {
        case coarse, medium, fine
        var id: String { rawValue }
        var timeSteps: Int { switch self { case .coarse: 6; case .medium: 8; case .fine: 12 } }
        var freqBands: Int { switch self { case .coarse: 4; case .medium: 6; case .fine: 8 } }
        /// One pass for the whole window, then one per part.
        var passes: Int { timeSteps * freqBands + 1 }
        var name: String { switch self { case .coarse: "Coarse"; case .medium: "Medium"; case .fine: "Fine" } }
        /// "Medium (8×6 grid, 49 passes)".
        var label: String { "\(name) (\(timeSteps)×\(freqBands) grid, \(passes) passes)" }
    }

    static func hzToMel(_ hz: Double) -> Double { 2595 * log10(1 + hz / 700) }
    static func melToHz(_ mel: Double) -> Double { 700 * (pow(10, mel / 2595) - 1) }

    /// Band edges in Hz on a mel scale from `fmin` to `fmax`, rounded (`bands` + 1 edges).
    static func bandEdges(_ bands: Int, fmax: Double = maxHz, fmin: Double = 0) -> [Double] {
        let lo = hzToMel(fmin), hi = hzToMel(fmax)
        // JavaScript's Math.round: halves go up.
        return (0...bands).map { (melToHz(lo + (hi - lo) * Double($0) / Double(bands)) + 0.5).rounded(.down) }
    }

    /// STFT frames and bins one grid part covers.
    struct Region: Equatable, Sendable {
        var frameLo: Int, frameHi: Int, binLo: Int, binHi: Int
    }

    /// The short-time spectrum of one window (periodic Hann, 1024 samples, hop 256, no end padding), kept as
    /// Float like the web app's, so silencing a part and rebuilding the sound gives the same samples.
    final class Spectrum: @unchecked Sendable {
        let frames: Int
        let bins = frameLength / 2 + 1
        let length: Int
        private(set) var re: [Float]
        private(set) var im: [Float]
        private let fft: FFT

        init(_ audio: [Float]) {
            length = audio.count
            frames = audio.count < frameLength ? 0 : 1 + (audio.count - frameLength) / hop
            fft = FFT()
            re = [Float](repeating: 0, count: frames * bins)
            im = re
            var xr = [Double](repeating: 0, count: frameLength), xi = xr
            for f in 0..<frames {
                for i in 0..<frameLength { xr[i] = Double(audio[f * hop + i]) * fft.window[i] }
                fft.forward(&xr, &xi)
                for k in 0..<bins {
                    re[f * bins + k] = Float(xr[k])
                    im[f * bins + k] = Float(xi[k])
                }
            }
        }

        /// The part of the grid at time step `t` and band `f` (`regionFor`).
        func region(t: Int, timeSteps: Int, f: Int, edges: [Double], sampleRate: Int = 48_000) -> Region {
            let hzPerBin = Double(sampleRate) / Double(frameLength)
            return Region(frameLo: frames * t / timeSteps, frameHi: frames * (t + 1) / timeSteps,
                          binLo: Int((edges[f] / hzPerBin).rounded(.down)),
                          binHi: min(bins, Int((edges[f + 1] / hzPerBin).rounded(.up))))
        }

        /// The window with one part silenced (`occludeAudio`): weighted overlap-add with window-square
        /// normalisation; samples no frame covers (the very first and the last 128) come back as 0, as on the web.
        func occluded(_ r: Region) -> [Float] {
            var out = [Double](repeating: 0, count: length), norm = out
            var xr = [Double](repeating: 0, count: frameLength), xi = xr, yr = xr, yi = xr
            let w = fft.window, n = frameLength, bins = bins
            re.withUnsafeBufferPointer { re in
                im.withUnsafeBufferPointer { im in
                    out.withUnsafeMutableBufferPointer { out in
                        norm.withUnsafeMutableBufferPointer { norm in
                            for f in 0..<frames {
                                let o = f * bins
                                let masked = f >= r.frameLo && f < r.frameHi
                                for k in 0..<bins {
                                    let hidden = masked && k >= r.binLo && k < r.binHi
                                    xr[k] = hidden ? 0 : Double(re[o + k])
                                    xi[k] = hidden ? 0 : Double(im[o + k])
                                }
                                for k in bins..<n {
                                    xr[k] = xr[n - k]
                                    xi[k] = -xi[n - k]
                                }
                                fft.inverse(xr, xi, into: &yr, &yi)
                                let start = f * hop
                                for i in 0..<min(n, length - start) {
                                    out[start + i] += yr[i] * w[i]
                                    norm[start + i] += w[i] * w[i]
                                }
                            }
                        }
                    }
                }
            }
            var result = [Float](repeating: 0, count: length)
            for i in 0..<length where norm[i] > 1e-8 { result[i] = Float(out[i] / norm[i]) }
            return result
        }
    }

    /// A complex FFT of `frameLength` points with vDSP, scaled as the web app's (`inverse(forward(x)) == x`).
    final class FFT {
        let window: [Double] = VizMath.hann(frameLength)
        private let setup: vDSP_DFT_SetupD
        private let back: vDSP_DFT_SetupD

        init() {
            setup = vDSP_DFT_zop_CreateSetupD(nil, vDSP_Length(frameLength), .FORWARD)!
            back = vDSP_DFT_zop_CreateSetupD(nil, vDSP_Length(frameLength), .INVERSE)!
        }

        deinit {
            vDSP_DFT_DestroySetupD(setup)
            vDSP_DFT_DestroySetupD(back)
        }

        func forward(_ re: inout [Double], _ im: inout [Double]) {
            for i in im.indices { im[i] = 0 }
            run(setup, &re, &im)
        }

        /// The inverse into `outRe`/`outIm`, scaled by 1/N.
        func inverse(_ re: [Double], _ im: [Double], into outRe: inout [Double], _ outIm: inout [Double]) {
            vDSP_DFT_ExecuteD(back, re, im, &outRe, &outIm)
            let n = 1 / Double(frameLength)
            vDSP.multiply(n, outRe, result: &outRe)
        }

        private func run(_ s: vDSP_DFT_SetupD, _ re: inout [Double], _ im: inout [Double]) {
            var outR = [Double](repeating: 0, count: frameLength), outI = outR
            vDSP_DFT_ExecuteD(s, re, im, &outR, &outI)
            re = outR
            im = outI
        }
    }

    /// What a run found: the bird's confidence on the whole window, and its drop with each part silenced
    /// (`map[t * freqBands + f]`).
    struct Result: Equatable, Sendable {
        let grid: Grid
        let baseline: Float
        let map: [Float]
        let edges: [Double]
        var maxDrop: Float { map.max() ?? 0 }
    }

    /// Runs the whole analysis with `confidence` as the model (window → the bird's confidence); `progress` gets
    /// (done, total) after each pass and returns false to stop. Nil when stopped.
    static func analyse(_ window: [Float], grid: Grid, confidence: ([Float]) throws -> Float,
                        progress: (Int, Int) -> Bool = { _, _ in true }) rethrows -> Result? {
        let total = grid.passes
        let baseline = try confidence(window)
        guard progress(1, total) else { return nil }
        let s = Spectrum(window)
        let edges = bandEdges(grid.freqBands)
        var map = [Float](repeating: 0, count: grid.timeSteps * grid.freqBands)
        var done = 1
        for t in 0..<grid.timeSteps {
            for f in 0..<grid.freqBands {
                let r = s.region(t: t, timeSteps: grid.timeSteps, f: f, edges: edges)
                map[t * grid.freqBands + f] = baseline - (try confidence(s.occluded(r)))
                done += 1
                guard progress(done, total) else { return nil }
            }
        }
        return Result(grid: grid, baseline: baseline, map: map, edges: edges)
    }

    // MARK: Drawing (why-overlay.ts, DECISIONS.md #89)

    /// Darkening of a part that did not matter at all.
    static let veilMax: Float = 0.65
    /// Parts at or above this share of the biggest drop are outlined.
    static let outlineShare: Float = 0.5

    /// Each part's drop as a share (0…1) of the biggest drop; all zero when nothing dropped.
    static func shares(_ map: [Float]) -> [Float] {
        let top = map.reduce(0, max)
        guard top > 0 else { return map.map { _ in 0 } }
        return map.map { max(0, min(1, $0 / top)) }
    }

    /// The near-black veil over a part: none on the most important part, `veilMax` where nothing changed.
    static func veilAlpha(_ share: Float) -> Float { veilMax * (1 - max(0, min(1, share))) }

    /// One side of a part, in grid units: t along time, f along bands (low to high).
    struct Edge: Equatable, Sendable { let t0: Int, f0: Int, t1: Int, f1: Int }

    /// The outline around the outlined parts: only the sides that face a part that is not outlined, so touching
    /// parts share one outline.
    static func outlineEdges(_ shares: [Float], timeSteps: Int, freqBands: Int, threshold: Float = outlineShare) -> [Edge] {
        func strong(_ t: Int, _ f: Int) -> Bool {
            t >= 0 && t < timeSteps && f >= 0 && f < freqBands && shares[t * freqBands + f] >= threshold && shares[t * freqBands + f] > 0
        }
        var edges: [Edge] = []
        for t in 0..<timeSteps {
            for f in 0..<freqBands where strong(t, f) {
                if !strong(t - 1, f) { edges.append(Edge(t0: t, f0: f, t1: t, f1: f + 1)) }
                if !strong(t + 1, f) { edges.append(Edge(t0: t + 1, f0: f, t1: t + 1, f1: f + 1)) }
                if !strong(t, f - 1) { edges.append(Edge(t0: t, f0: f, t1: t + 1, f1: f)) }
                if !strong(t, f + 1) { edges.append(Edge(t0: t, f0: f + 1, t1: t + 1, f1: f + 1)) }
            }
        }
        return edges
    }

    // MARK: Words (why-text.ts, why-plan.ts)

    /// "m:ss", or "h:mm:ss" from an hour (`fmtDuration`).
    static func clock(_ sec: Double) -> String {
        let s = Int(max(0, sec).rounded(.down)), h = s / 3600, m = s % 3600 / 60, r = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%d:%02d", m, r)
    }

    static func percent(_ p: Float) -> String { "\(Int((Double(p) * 100).rounded()))%" }

    /// The three lines under a result: what was found, how to read it, which grid.
    /// The species clip card's one line (the web app's `clip-card.ts`, #201): "95% on 0:03–0:06. Muting the outlined
    /// part drops it by 4%. 8×6 grid."
    static func clipLine(result r: Result, offsetSec: Double) -> String {
        "\(percent(r.baseline)) on \(clock(offsetSec))–\(clock(offsetSec + 3)). Muting the outlined part drops it by "
            + "\(percent(r.maxDrop)). \(r.grid.timeSteps)×\(r.grid.freqBands) grid."
    }

    static func explanation(common: String, result r: Result, offsetSec: Double, settingsPlace: String = "Settings › Identification") -> [String] {
        let span = "\(clock(offsetSec))–\(clock(offsetSec + 3))"
        return [
            "\(common): \(percent(r.baseline)) on \(span). Muting the key part drops it by \(percent(r.maxDrop)).",
            "Outlined: what the ID relied on most. Darker: mattered less. Time runs left to right, pitch low to high.",
            "\(r.grid.timeSteps)×\(r.grid.freqBands) grid · \(settingsPlace) to change.",
        ]
    }

    /// "about 40 s" / "about 2 min"; empty when nothing was measured yet (`estimateText`).
    static func estimate(passes: Int, perPassMs: Double?) -> String {
        guard let ms = perPassMs, ms > 0 else { return "" }
        let sec = Double(passes) * ms / 1000
        if sec < 10 { return "a few seconds" }
        if sec < 90 { return "about \(Int((sec / 5 + 0.5).rounded(.down)) * 5) s" }
        return "about \(Int((sec / 60 + 0.5).rounded(.down))) min"
    }

    /// The line above the buttons: "Medium detail, 49 model passes, about 10 s."
    static func planNote(_ grid: Grid, perPassMs: Double?) -> String {
        let est = estimate(passes: grid.passes, perPassMs: perPassMs)
        return "\(grid.name) detail, \(grid.passes) model passes\(est.isEmpty ? "" : ", \(est)")."
    }
}
