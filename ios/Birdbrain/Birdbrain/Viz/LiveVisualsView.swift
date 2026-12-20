import Charts
import SwiftUI

/// The web app's live views under "How BirdNET decides" (DECISIONS.md #164): the waveform (last 3 s, auto-scaled,
/// "×N"), the spectrogram (last 10 s, 0–15 kHz, Inferno, the dashed box the 3 s being analysed, a coloured bar under
/// each window that found a bird), and the confidence per bird over time with the threshold dashed.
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
            timeline.frame(height: 120)
            legend
            // Sabih's layout B (#165): the 3D view sits with the others, right under the timeline.
            BirdField3DView(visuals: visuals)
                .frame(height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            if showCaptions {
                VStack(alignment: .leading, spacing: 4) {
                    Text("**Waveform**: last 3 s, auto-scaled (×\(Int(visuals.waveGain))).")
                    Text("**Spectrogram**: auto-scaled, close to what BirdNET sees. Dashed box: the 3 s being analysed.")
                    Text("**Confidence**: per bird over time. Dashed line: your minimum.")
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

    private var timeline: some View {
        let tracked = visuals.tracked(threshold: threshold)
        return Chart {
            RuleMark(y: .value("Minimum", threshold))
                .foregroundStyle(palette.muted).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            ForEach(tracked, id: \.self) { sp in
                ForEach(visuals.points) { p in
                    LineMark(x: .value("Time", p.sec), y: .value("Confidence", p.probs[sp] ?? 0), series: .value("Bird", sp.common))
                        .foregroundStyle(sp.color.color)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
            }
        }
        .chartYScale(domain: 0...1)
        .chartYAxis { AxisMarks(values: [0, 0.5, 1]) { v in AxisGridLine(); AxisValueLabel { Text("\(Int((v.as(Double.self) ?? 0) * 100))%") } } }
        .chartXAxis(.hidden)
        .accessibilityLabel("Per-species confidence over time")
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
