import SwiftData
import SwiftUI

/// The words of a member's clip on a Listen card (the web app's `clipPlayer`, `src/ui/components/clip-player.ts`, #198).
nonisolated enum ClipText {
    static let play = "▶ Play clip"
    static let stop = "■ Stop"
    static let raw = "Raw, unfiltered audio"
    /// The iPhone records or plays, not both; it also keeps the app from naming its own clip as a new bird.
    static let whileListening = "Stop listening to play it."

    /// The web app's `fmtDuration`: "0:10", "1:02:03".
    static func duration(_ sec: Double) -> String {
        let s = max(0, Int(sec.rounded(.down))), h = s / 3600, m = (s % 3600) / 60, r = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%d:%02d", m, r)
    }

    static func source(_ source: String) -> String {
        source == "live" ? "live listening" : source == "import" ? "imported file" : "recording"
    }

    /// "0:10 · Dec 20, 2026 at 11:01 PM · 95% confidence · live listening"
    static func meta(durationSec: Double, time: Date, confidence: Double, source: String) -> String {
        "\(duration(durationSec)) · \(time.formatted(date: .abbreviated, time: .shortened)) · "
            + "\(Int((confidence * 100).rounded()))% confidence · \(Self.source(source))"
    }
}

/// A member's saved clip of the bird on its Listen card (the web app's `clipSlot`, #99, #198). Read through a query, so a
/// better clip saved while listening shows at once. Plays only once listening stops.
struct ListenClip: View {
    let listening: Bool
    @Query private var clips: [SpeciesClipRecord]
    @State private var player = ClipPlayer()
    @Environment(\.palette) private var palette

    /// `species` as Listen names it; clips are kept under V3.0's name (#193).
    init(species: Species, listening: Bool) {
        let scientific = BirdNames.v3(species).scientific
        _clips = Query(filter: #Predicate<SpeciesClipRecord> { $0.scientific == scientific })
        self.listening = listening
    }

    var body: some View {
        if let clip = clips.first {
            let playing = player.playing == clip.fileURL
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: Metrics.s2) {
                    Button(playing ? ClipText.stop : ClipText.play) { player.toggle(clip.fileURL) }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 14).frame(minHeight: 36)
                        .background(Capsule().fill(listening ? palette.muted : palette.accent))
                        .buttonStyle(.plain)
                        .disabled(listening)
                        .accessibilityLabel(playing ? "Stop the clip" : "Play the saved \(clip.common) clip")
                    Text(ClipText.raw).font(.footnote).foregroundStyle(palette.text)
                }
                Text(listening ? ClipText.whileListening : ClipText.meta(durationSec: clip.durationSec, time: clip.time,
                                                                       confidence: clip.confidence, source: clip.source))
                    .font(.footnote).foregroundStyle(palette.muted)
                if let m = player.message { Text(m).font(.footnote).foregroundStyle(palette.muted) }
            }
            .onChange(of: listening) { _, now in if now { player.stop() } }
            .onDisappear { player.stop() }
        }
    }
}
