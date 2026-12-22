import CoreGraphics
import Foundation
import Observation
import SwiftUI

/// Runs "Why this ID" on a recording (DECISIONS.md #178): the bird's most confident window, through the low-cut as it
/// was analysed, silenced one part at a time (`Occlusion`), with progress, Cancel and the time per pass remembered for
/// the next estimate.
@Observable
final class WhyRunner {
    /// What one run found, ready to draw.
    struct Shot {
        let id = UUID()
        let scientific: String
        let common: String
        let color: Color
        let offsetSec: Double
        let result: Occlusion.Result
        let picture: CGImage?
    }

    /// The bird being explained, while it runs.
    private(set) var running: String?
    private(set) var done = 0
    private(set) var total = 0
    private(set) var shot: Shot?
    private(set) var message: String?
    @ObservationIgnored private var stop: StopFlag?

    /// Milliseconds per model pass measured on this phone (the web app's `perPassMs`), kept for the estimate.
    static var perPassMs: Double? {
        get { UserDefaults.standard.object(forKey: perPassKey) as? Double }
        set { UserDefaults.standard.set(newValue, forKey: perPassKey) }
    }
    private static var perPassKey: String { "birdbrain.why.perPassMs.\(BirdModelHost.shared.choice.rawValue)" }

    final class StopFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var stopped: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    func cancel() { stop?.set() }

    func run(_ recording: RecordingRecord, bird: RecordingBird, grid: Occlusion.Grid) async {
        guard let offset = bird.bestOffset else { return }
        await run(url: recording.fileURL, offsetSec: offset, species: bird.species, grid: grid)
    }

    /// "Why this ID" on the 3 s from `offsetSec` of a saved sound (a recording, or a species clip, #187).
    func run(url: URL, offsetSec offset: Double, species: Species, grid: Occlusion.Grid) async {
        guard running == nil else { return }
        let sci = species.scientific, common = species.common
        running = sci
        done = 0
        total = grid.passes
        message = nil
        let flag = StopFlag()
        stop = flag
        defer { running = nil; stop = nil }
        let lowCut = AppSettings.shared.lowCut
        do {
            let (window, picture) = try await Task.detached {
                let samples = try FileImport.decode(url, maxSeconds: ListenModel.maxRecordingSeconds).samples
                let start = Int((offset * Double(BirdNETAudio.sampleRate)).rounded())
                var filter = LowCutFilter()
                let analysed = lowCut ? filter.process(samples) : samples
                let raw = FileImport.extractWindow(samples, offset: start)
                return (FileImport.extractWindow(analysed, offset: start), WhyPicture.image(raw))
            }.value
            let began = Date()
            let found: (Occlusion.Result?, String)? = try await BirdModelHost.shared.run { c in
                guard let target = c.species.firstIndex(where: { $0.scientific == sci }) else { return nil }
                let r = try Occlusion.analyse(window, grid: grid, confidence: { try c.confidences(for: $0)[target] },
                                              progress: { d, _ in
                                                  Task { @MainActor [weak self] in self?.done = d }
                                                  return !flag.stopped
                                              })
                return (r, c.name)
            }
            guard let found else {
                message = "\(common) is not in \(BirdModelHost.shared.name ?? "this model")'s list. Switch the bird model in Settings › Detection to explain it."
                return
            }
            guard let result = found.0 else { return } // Cancelled.
            Self.perPassMs = Date().timeIntervalSince(began) * 1000 / Double(grid.passes)
            shot = Shot(scientific: sci, common: common, color: species.color.color, offsetSec: offset, result: result, picture: picture)
        } catch {
            message = "Why this ID failed: \(error.localizedDescription)"
        }
    }
}

/// The window's spectrogram as the web app draws it (`computeStaticSpectrogram`): about 300 columns, 0–15 kHz
/// linear, one colour window from the loudest bin down 60 dB, Inferno colours.
nonisolated enum WhyPicture {
    static func image(_ audio: [Float], columns: Int = 300, rows: Int = 160) -> CGImage? {
        let hop = max(256, audio.count / max(1, columns))
        let frames = audio.count < VizMath.fftSize ? 0 : 1 + (audio.count - VizMath.fftSize) / hop
        guard frames > 0 else { return nil }
        let spectrum = VizMath.Spectrum()
        var db = [Float](), peak = -Float.infinity
        db.reserveCapacity(frames * rows)
        for f in 0..<frames {
            let col = VizMath.columnDb(mags: spectrum.magnitudes(audio[f * hop ..< f * hop + VizMath.fftSize]), rows: rows)
            peak = max(peak, col.max() ?? peak)
            db += col
        }
        let top = Double(max(peak, -70)), bottom = top - 60
        var pixels = [UInt8](repeating: 255, count: frames * rows * 4)
        for f in 0..<frames {
            for y in 0..<rows {
                let i = Int((max(0, min(1, (Double(db[f * rows + y]) - bottom) / 60)) * 255 + 0.5).rounded(.down))
                let p = (y * frames + f) * 4
                pixels[p] = VizMath.inferno[i * 3]
                pixels[p + 1] = VizMath.inferno[i * 3 + 1]
                pixels[p + 2] = VizMath.inferno[i * 3 + 2]
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: frames, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: frames * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// y of a frequency on the 0…15 kHz axis, 0 at the top (`hzToY`).
    static func y(_ hz: Double, height: CGFloat) -> CGFloat {
        height - CGFloat(min(VizMath.maxHz, max(0, hz)) / VizMath.maxHz) * height
    }
}

/// The result drawn as the web app draws it (#89): each part darkened by how little it mattered, the parts the ID
/// relied on most outlined in the bird's colour on a dark edge.
struct WhySpectrogram: View {
    let shot: WhyRunner.Shot
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                if let picture = shot.picture {
                    Image(decorative: picture, scale: 1).resizable().interpolation(.medium)
                } else {
                    Color.black
                }
                Canvas { ctx, size in draw(&ctx, size) }
            }
            .frame(height: 180)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement()
            .accessibilityLabel("Spectrogram of the window with the parts \(shot.common) was identified from outlined")
            HStack {
                Text(Occlusion.clock(shot.offsetSec))
                Spacer()
                Text("0–15 kHz, low to high")
                Spacer()
                Text(Occlusion.clock(shot.offsetSec + 3))
            }
            .font(.caption2).monospacedDigit().foregroundStyle(palette.muted)
        }
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        WhyOverlay.draw(&ctx, shot, x0: 0, x1: size.width, height: size.height)
    }
}

/// The overlay alone (`why-overlay.ts` as the web app's Spectrogram draws it), between `x0` and `x1`: the whole width
/// of the window's own picture, or the window's place on the whole recording (#200).
enum WhyOverlay {
    /// The window's own picture as well, once the recording is longer than two windows.
    nonisolated static func closeUp(durationSec: Double) -> Bool { durationSec > 2 * Clips.windowSeconds }

    static func draw(_ ctx: inout GraphicsContext, _ shot: WhyRunner.Shot, x0: CGFloat, x1: CGFloat, height: CGFloat) {
        let r = shot.result, g = r.grid
        let shares = Occlusion.shares(r.map)
        func x(_ t: Int) -> CGFloat { x0 + CGFloat(t) / CGFloat(g.timeSteps) * (x1 - x0) }
        func y(_ f: Int) -> CGFloat { WhyPicture.y(r.edges[f], height: height) }
        for t in 0..<g.timeSteps {
            for f in 0..<g.freqBands {
                let rect = CGRect(x: x(t), y: y(f + 1), width: x(t + 1) - x(t), height: y(f) - y(f + 1))
                ctx.fill(Path(rect), with: .color(Color(red: 0.02, green: 0.02, blue: 0.05).opacity(Double(Occlusion.veilAlpha(shares[t * g.freqBands + f])))))
            }
        }
        var outline = Path()
        for e in Occlusion.outlineEdges(shares, timeSteps: g.timeSteps, freqBands: g.freqBands) {
            outline.move(to: CGPoint(x: x(e.t0), y: y(e.f0)))
            outline.addLine(to: CGPoint(x: x(e.t1), y: y(e.f1)))
        }
        ctx.stroke(outline, with: .color(Color(red: 0.02, green: 0.02, blue: 0.05).opacity(0.85)), style: StrokeStyle(lineWidth: 5, lineCap: .square))
        ctx.stroke(outline, with: .color(shot.color), style: StrokeStyle(lineWidth: 2.5, lineCap: .square))
    }
}

/// The recording page's "Why this ID" card (the web app's, in its Spectrogram card; #62, #85, #178).
struct WhyThisIDSection: View {
    let recording: RecordingRecord
    let birds: [RecordingBird]
    let analysing: Bool
    let listening: Bool
    /// The page's: its result is drawn on the whole recording's spectrogram too (#200).
    let runner: WhyRunner
    @Environment(\.palette) private var palette
    private var settings: AppSettings { .shared }

    var body: some View {
        Section("Why this ID") {
            Text("Mutes one part of the sound at a time and re-runs the model to show what the ID depends on.")
                .font(.subheadline).foregroundStyle(palette.muted)
            if let shot = runner.shot {
                // On the whole recording above; a long one also gets the window close up (3 s would be a sliver).
                if WhyOverlay.closeUp(durationSec: recording.durationSec) { WhySpectrogram(shot: shot) }
                let lines = Occlusion.explanation(common: shot.common, result: shot.result, offsetSec: shot.offsetSec)
                VStack(alignment: .leading, spacing: 4) {
                    Text(lines[0]).font(.subheadline)
                    ForEach(lines.dropFirst(), id: \.self) { Text($0).font(.footnote).foregroundStyle(palette.muted) }
                }
            }
            if recording.notAnalysed || analysing {
                Text("Analyse the recording first.").foregroundStyle(palette.muted)
            } else if birds.isEmpty {
                Text("Nothing to explain: no bird matched confidently.").foregroundStyle(palette.muted)
            } else if listening {
                Text("Stop listening first: Why this ID needs the bird model to itself.").foregroundStyle(palette.muted)
            } else if runner.running != nil {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: Double(runner.done), total: Double(max(1, runner.total))) {
                        Text(runner.done == 0 ? "Reading the window…" : "Model pass \(runner.done) of \(runner.total)…")
                            .font(.subheadline).monospacedDigit()
                    }
                    Button("Cancel") { runner.cancel() }
                }
            } else {
                Text(Occlusion.planNote(settings.whyGrid, perPassMs: WhyRunner.perPassMs))
                    .font(.footnote).foregroundStyle(palette.muted)
                ForEach(birds.filter { $0.bestOffset != nil }) { b in
                    Button {
                        Task { await runner.run(recording, bird: b, grid: settings.whyGrid) }
                    } label: {
                        Label("Why \(b.species.common)?", systemImage: "questionmark.circle")
                    }
                }
            }
            if let m = runner.message { Text(m).font(.footnote).foregroundStyle(palette.error) }
        }
    }
}
