import SwiftUI

/// The words of the recording page's Spectrogram card (the web app's `src/ui/confidence-text.ts`, #188).
nonisolated enum RecordingText {
    static let caption = "Close to what the model sees. Colour strips: species per window. Tap to seek."

    /// "About this bird" before a bird is known: the web app's recording page words (#194).
    static let reanalyse = "Re-analyse"
    static let analysingAgain = "Analysing again"
    /// After a Re-analyse: what it used.
    static func reanalysed(model: String, threshold: Float) -> String {
        "Analysed again with \(model) at your minimum of \(Occlusion.percent(threshold))."
    }
    static let analyseToLookUp = "Analyse to see which bird this is."
    static let noBirdToLookUp = "No bird matched confidently, so there’s nothing to look up."

    /// "Confidence 95% · your minimum 60%" (`confidenceLine`).
    static func confidenceLine(best: Double, threshold: Double) -> String {
        "Confidence \(Occlusion.percent(Float(best))) · your minimum \(Occlusion.percent(Float(threshold)))"
    }

    /// One line per matched window, in time order: "0:02–0:05 · 96%", the end clipped to the recording (`windowLines`).
    static func windowLines(_ windows: [(offsetSec: Double, confidence: Double)], durationSec: Double) -> [String] {
        windows.sorted { $0.offsetSec < $1.offsetSec }.map { w in
            "\(Occlusion.clock(w.offsetSec))–\(Occlusion.clock(min(durationSec, w.offsetSec + Clips.windowSeconds))) · \(Occlusion.percent(Float(w.confidence)))"
        }
    }

    /// Seconds at a tap `x` across a picture `width` wide of a recording `durationSec` long (`seekSecAt`).
    static func seekSec(x: Double, width: Double, durationSec: Double) -> Double {
        guard width > 0, durationSec > 0 else { return 0 }
        return max(0, min(durationSec, x / width * durationSec))
    }
}

/// The playback line over a sound's picture (a recording's, #188, or a species clip's, #206): one shape, moved on every
/// screen refresh while `url` plays (#191: a new shape each frame, as at first, made it stutter).
struct PlaybackLine: View {
    let player: ClipPlayer
    let url: URL
    let durationSec: Double
    let width: CGFloat

    var body: some View {
        TimelineView(.animation(paused: player.playing != url)) { context in
            let at = player.playing == url && durationSec > 0 ? min(1, player.currentTime / durationSec) : nil
            Rectangle().fill(.white.opacity(0.9)).frame(width: 2)
                .offset(x: (at ?? 0) * width - 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(at == nil ? 0 : 1)
                .animation(nil, value: context.date)
        }
    }
}

/// The whole recording as a spectrogram (the web app's Spectrogram card): a strip per bird found in each window along
/// the top with a light wash of its colour, the playback line, and a tap to play from there.
struct RecordingSpectrogram: View {
    let url: URL
    let durationSec: Double
    /// The windows with birds: where each starts, and the colours of the birds found in it.
    let marks: [(startSec: Double, colors: [Color])]
    let player: ClipPlayer
    /// "Why this ID", drawn over its window as the web app's Spectrogram does (#200).
    var why: WhyRunner.Shot?
    @State private var picture: CGImage?
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                ZStack {
                    if let picture { Image(decorative: picture, scale: 1).resizable().interpolation(.medium) } else { Color.black }
                    Canvas { ctx, size in draw(&ctx, size) }
                    PlaybackLine(player: player, url: url, durationSec: durationSec, width: geo.size.width)
                }
                .contentShape(Rectangle())
                .onTapGesture { p in
                    player.play(url, from: RecordingText.seekSec(x: p.x, width: geo.size.width, durationSec: durationSec))
                }
            }
            .frame(height: 170)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement()
            .accessibilityLabel("Spectrogram of the recording, with a colour strip for each bird found per window")
            .accessibilityHint("Tap to play from that point")
            HStack {
                Text("0:00")
                Spacer()
                Text(Occlusion.clock(durationSec))
            }
            .font(.caption2).monospacedDigit().foregroundStyle(palette.muted)
            Text(RecordingText.caption).font(.caption).foregroundStyle(palette.muted)
        }
        .task(id: url) {
            let columns = Int(min(1200, max(300, durationSec * 50)))
            picture = await Task.detached { [url] in
                (try? FileImport.decode(url, maxSeconds: ListenModel.maxRecordingSeconds))?.samples
            }.value.flatMap { samples in WhyPicture.image(samples, columns: columns) }
        }
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        guard durationSec > 0 else { return }
        let strip: CGFloat = 6
        if let why {
            // The full 3 s grid at its scale, as the web app's: a last window that runs past the end is cut at the
            // edge, not squeezed.
            let x0 = why.offsetSec / durationSec * size.width
            let x1 = (why.offsetSec + Clips.windowSeconds) / durationSec * size.width
            WhyOverlay.draw(&ctx, why, x0: x0, x1: x1, height: size.height)
        }
        for m in marks {
            let x0 = m.startSec / durationSec * size.width
            let x1 = min(durationSec, m.startSec + Clips.windowSeconds) / durationSec * size.width
            for (i, c) in m.colors.enumerated() {
                // The wash goes while "Why this ID" is shown, as the web app's (it would tint the explanation).
                if why == nil { ctx.fill(Path(CGRect(x: x0, y: 0, width: x1 - x0, height: size.height)), with: .color(c.opacity(0.18))) }
                ctx.fill(Path(CGRect(x: x0, y: CGFloat(i) * strip, width: x1 - x0, height: strip - 1)), with: .color(c.opacity(0.95)))
            }
        }
    }
}
