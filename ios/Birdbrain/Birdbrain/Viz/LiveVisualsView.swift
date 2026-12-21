import QuartzCore
import SwiftUI

/// The web app's live views under "How BirdNET decides" (DECISIONS.md #164; the waveform taken off Listen, #166): the
/// spectrogram (last 10 s, 0–15 kHz, Inferno, the dashed box the 3 s being analysed, a coloured bar under
/// each window that found a bird), then the 3D view (#165) in the place the confidence chart had (#166), with the
/// chart's legend of birds over the minimum under it.
struct LiveVisualsView: View {
    let visuals: LiveVisuals
    let threshold: Float
    @State private var showCaptions = false
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Live").font(.subheadline.weight(.semibold))
                Spacer()
                Button { showCaptions.toggle() } label: { Image(systemName: "info.circle") }
                    .accessibilityLabel("What am I seeing?")
            }
            SpectrogramStrip(visuals: visuals).frame(height: 180)
            // The 3D view takes the confidence chart's place (#165, #166); the chart's legend stays, under it.
            BirdField3DView(visuals: visuals)
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            legend
            Text("Your minimum: \(Int((threshold * 100).rounded()))%").font(.caption).foregroundStyle(palette.muted)
            if showCaptions {
                VStack(alignment: .leading, spacing: 4) {
                    Text("**Spectrogram**: auto-scaled, close to what BirdNET sees. Dashed box: the 3 s being analysed.")
                    Text("**3D view**: the boxes are BirdNET’s top birds with their confidence; the points are the live sound, low notes at the bottom, high at the top. Lines join loud sounds to likely birds. Drag to turn it.")
                }
                .font(.caption).foregroundStyle(palette.muted)
            }
        }
    }

    /// The legend always names the bird next to its colour.
    private var legend: some View {
        let tracked = visuals.tracked(threshold: threshold)
        return FlowLegend(items: tracked.map { ($0.common, $0.color.color) })
    }
}

struct FlowLegend: View {
    let items: [(String, Color)]
    @Environment(\.palette) private var palette

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { content }
            VStack(alignment: .leading, spacing: 4) { content }
        }
        .font(.caption)
        .foregroundStyle(palette.text)
    }

    @ViewBuilder private var content: some View {
        ForEach(items, id: \.0) { item in
            HStack(spacing: 4) { Circle().fill(item.1).frame(width: 8, height: 8); Text(item.0) }
        }
    }
}

/// The live spectrogram (last 10 s, 0–15 kHz) with its window marks and the dashed box; also BirdAmp's strip.
struct SpectrogramStrip: View {
    let visuals: LiveVisuals
    var corner: CGFloat = 10

    var body: some View {
        // While sound is arriving, every screen refresh: the picture glides between the microphone's deliveries.
        let live = CACurrentMediaTime() - visuals.lastPushAt < 1 && visuals.version >= 0
        TimelineView(.animation(paused: !live)) { timeline in
            Canvas { ctx, size in
                _ = timeline.date
                let secs = Double(LiveVisuals.specSeconds)
                let now = visuals.displayNow(at: CACurrentMediaTime())
                // The image ends at the newest sound; drawn this much to the right, its last slice waits off the edge.
                let shift = CGFloat((visuals.nowSec - now) / secs) * size.width
                if let image = visuals.spectrogramImage() {
                    ctx.draw(Image(decorative: image, scale: 1), in: CGRect(x: shift, y: 0, width: size.width, height: size.height))
                }
                let x = { (sec: Double) in CGFloat((sec - (now - secs)) / secs) * size.width }
                for m in visuals.marks {
                    let x0 = x(m.startSec), x1 = x(m.startSec + 3)
                    let bar = (x1 - x0) / CGFloat(max(1, m.colors.count))
                    for (i, c) in m.colors.enumerated() {
                        ctx.fill(Path(CGRect(x: x0 + CGFloat(i) * bar, y: size.height - 5, width: bar, height: 5)), with: .color(c.color))
                    }
                }
                if let s = visuals.liveWindowStart {
                    ctx.stroke(Path(CGRect(x: x(s), y: 1, width: x(s + 3) - x(s), height: size.height - 2)),
                               with: .color(.white.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                ctx.draw(Text("15 kHz").font(.caption2).foregroundStyle(.white.opacity(0.6)), at: CGPoint(x: 4, y: 3), anchor: .topLeading)
                ctx.draw(Text("0").font(.caption2).foregroundStyle(.white.opacity(0.6)), at: CGPoint(x: 4, y: size.height - 8), anchor: .bottomLeading)
            }
        }
        .background(Color(hex: 0x000004))
        .clipShape(RoundedRectangle(cornerRadius: corner))
        .accessibilityLabel("Live spectrogram")
    }
}
