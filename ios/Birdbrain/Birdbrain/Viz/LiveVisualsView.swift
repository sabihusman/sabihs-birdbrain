import SwiftUI

/// The web app's live views under "How BirdNET decides" (DECISIONS.md #164): the waveform (last 3 s, auto-scaled,
/// "×N"), the spectrogram (last 10 s, 0–15 kHz, Inferno, the dashed box the 3 s being analysed, a coloured bar under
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
            waveform.frame(height: 64)
            spectrogram.frame(height: 180)
            // The 3D view takes the confidence chart's place (#165, #166); the chart's legend stays, under it.
            BirdField3DView(visuals: visuals)
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            legend
            Text("Your minimum: \(Int((threshold * 100).rounded()))%").font(.caption).foregroundStyle(palette.muted)
            if showCaptions {
                VStack(alignment: .leading, spacing: 4) {
                    Text("**Waveform**: last 3 s, auto-scaled (×\(Int(visuals.waveGain))).")
                    Text("**Spectrogram**: auto-scaled, close to what BirdNET sees. Dashed box: the 3 s being analysed.")
                    Text("**3D view**: the boxes are BirdNET’s top birds with their confidence; the points are the live sound, low notes at the bottom, high at the top. Lines join loud sounds to likely birds. Drag to turn it.")
                }
                .font(.caption).foregroundStyle(palette.muted)
            }
        }
    }

    private var waveform: some View {
        Canvas { ctx, size in
            _ = visuals.version
            let cols = visuals.waveColumns()
            let g = visuals.waveGain
            let mid = size.height / 2
            let w = size.width / CGFloat(cols.count)
            var path = Path()
            for (i, c) in cols.enumerated() {
                let top = mid - min(mid, max(0.5, CGFloat(Double(c.max) * g) * mid))
                let bottom = mid - max(-mid, min(-0.5, CGFloat(Double(c.min) * g) * mid))
                path.addRect(CGRect(x: CGFloat(i) * w, y: top, width: max(1, w), height: bottom - top))
            }
            ctx.fill(path, with: .color(palette.accent))
            ctx.draw(Text("×\(Int(g))").font(.caption2).foregroundStyle(.white.opacity(0.7)), at: CGPoint(x: size.width - 4, y: 4), anchor: .topTrailing)
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0x000004)))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityLabel("Live waveform")
    }

    private var spectrogram: some View {
        Canvas { ctx, size in
            _ = visuals.version
            if let image = visuals.spectrogramImage() {
                ctx.draw(Image(decorative: image, scale: 1), in: CGRect(origin: .zero, size: size))
            }
            let secs = Double(LiveVisuals.specSeconds)
            let x = { (sec: Double) in CGFloat((sec - (visuals.nowSec - secs)) / secs) * size.width }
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
        .background(Color(hex: 0x000004))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityLabel("Live spectrogram")
    }

    /// The legend always names the bird next to its colour.
    private var legend: some View {
        let tracked = visuals.tracked(threshold: threshold)
        return FlowLegend(items: tracked.map { ($0.common, $0.color.color) })
    }
}

private struct FlowLegend: View {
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
