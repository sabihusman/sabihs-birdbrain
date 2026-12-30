import CoreGraphics
import Foundation
import QuartzCore
import Observation

/// The live visuals' state (DECISIONS.md #164), as the web app's `WaveformView`, `SpectrogramView` and
/// `TimelineView` keep it: fed the raw 48 kHz sound as it arrives and each window's result, drawn by `LiveVisualsView`.
/// Also the data a custom visualization can read later (the spectrum columns, the level, the confidences).
@Observable
final class LiveVisuals {
    // MARK: Waveform (last 3 s, 100 columns a second, auto-scaled)

    static let waveColumnsPerSecond = 100
    static let waveSeconds = 3
    @ObservationIgnored private(set) var waveMins = [Float](repeating: 0, count: waveColumnsPerSecond * waveSeconds)
    @ObservationIgnored private(set) var waveMaxs = [Float](repeating: 0, count: waveColumnsPerSecond * waveSeconds)
    @ObservationIgnored private var waveHead = 0
    @ObservationIgnored private var acc: (min: Float, max: Float, n: Int) = (1, -1, 0)
    @ObservationIgnored private var peak = VizMath.PeakFollower(release: 0.92)
    private(set) var waveGain = 1.0

    // MARK: Spectrogram (last 10 s, 50 columns a second, 0–15 kHz, 256 rows)

    static let specHop = 960
    static let specRows = 256
    static let specSeconds = 10
    static let specWidth = specSeconds * BirdNETAudio.sampleRate / specHop // 500
    @ObservationIgnored private var pending: [Float] = []
    @ObservationIgnored private let spectrum = VizMath.Spectrum()
    @ObservationIgnored private var range = VizMath.AdaptiveDbRange()
    /// RGBA, column-major ring: column c at bytes [c * rows * 4, …).
    @ObservationIgnored private var columns = [UInt8](repeating: 0, count: specWidth * specRows * 4)
    @ObservationIgnored private var specHead = 0
    /// The newest column's dB per row (row 0 the highest frequency), for other visualizations.
    @ObservationIgnored private(set) var latestColumnDb: [Float] = []

    /// The spectrogram's colour window top (dBFS), for other views of the same spectrum.
    var spectrumTopDb: Double { range.topDb }

    /// Stream time at the right edge, seconds.
    private(set) var nowSec = 0.0
    /// Bumped for every change worth redrawing.
    private(set) var version = 0
    /// When the last sound arrived (`CACurrentMediaTime`) and how far apart deliveries are, smoothed: the strip
    /// glides between deliveries instead of jumping by each one (about ten a second; #191).
    @ObservationIgnored private(set) var lastPushAt: CFTimeInterval = 0
    @ObservationIgnored private(set) var pushInterval: Double = 0.1
    @ObservationIgnored private var cachedImage: (version: Int, image: CGImage?)?

    // MARK: Windows and confidences

    struct Mark: Identifiable {
        let startSec: Double
        let colors: [SpeciesColor]
        var id: Double { startSec }
    }

    struct Point: Identifiable {
        let sec: Double
        let probs: [Species: Float]
        var id: Double { sec }
    }

    /// Windows that found birds, for the coloured bars on the spectrogram.
    private(set) var marks: [Mark] = []
    /// The window being analysed now (the dashed box).
    private(set) var liveWindowStart: Double?
    /// Per-window confidences, last 60 windows (the web app's timeline).
    private(set) var points: [Point] = []

    init() {
        clearSpectrogram()
    }

    func reset() {
        waveMins = .init(repeating: 0, count: waveMins.count)
        waveMaxs = .init(repeating: 0, count: waveMaxs.count)
        waveHead = 0; acc = (1, -1, 0); peak.reset(); waveGain = 1
        pending = []; range.reset(); specHead = 0; nowSec = 0; latestColumnDb = []; display = nil
        clearSpectrogram()
        marks = []; points = []; liveWindowStart = nil
        version += 1
    }

    private func clearSpectrogram() {
        // #000004, the colour map's floor, in both themes.
        for i in stride(from: 0, to: columns.count, by: 4) {
            columns[i] = 0; columns[i + 1] = 0; columns[i + 2] = 4; columns[i + 3] = 255
        }
    }

    /// Raw sound as it arrives (mono 48 kHz).
    func push(_ samples: [Float]) {
        skipping = false
        let perColumn = BirdNETAudio.sampleRate / Self.waveColumnsPerSecond
        for v in samples {
            acc.min = min(acc.min, v); acc.max = max(acc.max, v); acc.n += 1
            if acc.n >= perColumn {
                waveMins[waveHead] = acc.min; waveMaxs[waveHead] = acc.max
                waveHead = (waveHead + 1) % waveMins.count
                acc = (1, -1, 0)
            }
        }
        let ringPeak = zip(waveMins, waveMaxs).reduce(Float(0)) { max($0, abs($1.0), abs($1.1)) }
        waveGain = VizMath.gain(forPeak: peak.update(Double(ringPeak)))

        let now = CACurrentMediaTime()
        if lastPushAt > 0 {
            let gap = now - lastPushAt
            if gap < 1 { pushInterval = min(0.3, max(0.01, pushInterval * 0.9 + gap * 0.1)) }
        }
        lastPushAt = now

        pending += samples
        var offset = 0
        while offset + VizMath.fftSize <= pending.count {
            let db = VizMath.columnDb(mags: spectrum.magnitudes(pending[offset..<(offset + VizMath.fftSize)]), rows: Self.specRows)
            _ = range.update(Double(db.max() ?? -200))
            let base = specHead * Self.specRows * 4
            for y in 0..<Self.specRows {
                let idx = range.index(Double(db[y])) * 3
                columns[base + y * 4] = VizMath.inferno[idx]
                columns[base + y * 4 + 1] = VizMath.inferno[idx + 1]
                columns[base + y * 4 + 2] = VizMath.inferno[idx + 2]
            }
            specHead = (specHead + 1) % Self.specWidth
            latestColumnDb = db
            offset += Self.specHop
            nowSec += Double(Self.specHop) / Double(BirdNETAudio.sampleRate)
        }
        pending.removeFirst(offset)
        marks.removeAll { $0.startSec + 3 < nowSec - Double(Self.specSeconds) - 3 }
        version += 1
    }

    /// Sound that nobody watches (the screen is off, #219): the clock goes on, the pictures start afresh when it is back.
    func skip(_ samples: Int) {
        if !skipping {
            skipping = true
            pending = []; specHead = 0; latestColumnDb = []; display = nil; lastPushAt = 0
            clearSpectrogram()
        }
        if !marks.isEmpty { marks = [] }
        nowSec += Double(samples) / Double(BirdNETAudio.sampleRate)
    }

    @ObservationIgnored private var skipping = false

    /// A window's result: its start in the stream, the birds found (for the marks) and its confidences.
    func addResult(startSec: Double, ranked: [Detection], found: [Detection]) {
        points.append(Point(sec: startSec, probs: Dictionary(ranked.prefix(20).map { ($0.species, $0.confidence) }, uniquingKeysWith: max)))
        if points.count > 60 { points.removeFirst(points.count - 60) }
        if !found.isEmpty { marks.append(Mark(startSec: startSec, colors: found.map(\.species.color))) }
        liveWindowStart = startSec
        version += 1
    }

    /// The spectrogram as an image, oldest column on the left; made once per change, not once per frame.
    func spectrogramImage() -> CGImage? {
        if let c = cachedImage, c.version == version { return c.image }
        let image = makeSpectrogramImage()
        cachedImage = (version, image)
        return image
    }

    @ObservationIgnored private var display: (sec: Double, at: CFTimeInterval)?

    /// Stream time the strip shows at its right edge at `time`. Its own clock runs at real speed and is nudged gently
    /// toward two deliveries behind the newest sound, so uneven deliveries never make it stall or jump; it never
    /// passes the newest sound (#191). Called once per screen refresh.
    func displayNow(at time: CFTimeInterval) -> Double {
        let target = nowSec - 2 * pushInterval
        guard let d = display, time > d.at, time - d.at < 0.5, abs(target - d.sec) < 1 else {
            display = (target, time)
            return target
        }
        var sec = d.sec + (time - d.at)
        sec += (target - sec) * 0.08
        sec = min(sec, nowSec)
        display = (sec, time)
        return sec
    }

    private func makeSpectrogramImage() -> CGImage? {
        let w = Self.specWidth, h = Self.specRows
        var rowMajor = [UInt8](repeating: 0, count: w * h * 4)
        for x in 0..<w {
            let c = (specHead + x) % w
            for y in 0..<h {
                let src = (c * h + y) * 4, dst = (y * w + x) * 4
                rowMajor[dst] = columns[src]; rowMajor[dst + 1] = columns[src + 1]
                rowMajor[dst + 2] = columns[src + 2]; rowMajor[dst + 3] = 255
            }
        }
        guard let provider = CGDataProvider(data: Data(rowMajor) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// The waveform's columns, oldest first.
    func waveColumns() -> [(min: Float, max: Float)] {
        (0..<waveMins.count).map { i in let c = (waveHead + i) % waveMins.count; return (waveMins[c], waveMaxs[c]) }
    }

    /// The birds worth a line on the timeline: highest peak, at most 6, above min(threshold, 0.1) (`tracked`).
    func tracked(threshold: Float) -> [Species] {
        var peaks: [Species: Float] = [:]
        for p in points { for (s, v) in p.probs { peaks[s] = max(peaks[s] ?? 0, v) } }
        return peaks.filter { $0.value >= min(threshold, 0.1) }.sorted { $0.value > $1.value }.prefix(6).map(\.key)
    }
}
