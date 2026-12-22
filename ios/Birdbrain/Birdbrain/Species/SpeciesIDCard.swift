import SwiftData
import SwiftUI

/// Members' Species ID card on a bird's page (DECISIONS.md #27, #42, #187), as the web app's
/// `src/ui/components/species-id-card.ts`: the most recent sighting with its place, the bird's saved clip (player,
/// spectrogram with the identifying windows outlined, the windows line, "Why this ID" on the best one), and
/// "Sighting history ›". Read from this phone only.
struct SpeciesIDCard: View {
    /// The card's heading, for the ✓ in the Species list to scroll to (#207).
    static let scrollID = "species-id-card"

    let species: Species
    @Query private var sightings: [SightingRecord]
    @Query private var clips: [SpeciesClipRecord]
    @State private var signingIn = false
    @Environment(\.palette) private var palette

    init(species: Species) {
        self.species = species
        let sci = species.scientific
        _sightings = Query(filter: #Predicate<SightingRecord> { $0.scientific == sci }, sort: \SightingRecord.lastTime)
        _clips = Query(filter: #Predicate<SpeciesClipRecord> { $0.scientific == sci })
    }

    private var access: History.Access {
        Clips.collecting ? .member : History.access(status: Account.shared.user?.status)
    }

    var body: some View {
        Section {
            if access != .member {
                Text(History.lockedNote(access, feature: "the species ID card")).font(.subheadline).foregroundStyle(palette.muted)
                if access == .signedOut { Button("Sign in or create an account") { signingIn = true } }
            } else {
                if let latest = sightings.last(where: \.hasPosition), let lat = latest.latitude, let lon = latest.longitude {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Most recent sighting · \(History.when(latest.lastTime)) · peak \(History.percent(latest.peakConfidence)) · "
                             + History.plural(latest.hits, "window"))
                            .font(.footnote).foregroundStyle(palette.muted)
                        if latest.soundOnly {
                            Text("Verified by sound only, not location: this bird isn’t usually here.").font(.footnote).foregroundStyle(palette.warn)
                        }
                        LocationDetails(latitude: lat, longitude: lon, accuracy: latest.accuracy, fixTime: latest.fixTime, time: latest.firstTime)
                    }
                } else {
                    Text(sightings.isEmpty ? "You haven’t recorded it on this phone yet."
                                           : "\(History.plural(sightings.count, "sighting")), none with a position yet.")
                        .font(.subheadline).foregroundStyle(palette.muted)
                }
                if let clip = clips.first {
                    ClipCard(clip: clip, species: species)
                } else if !sightings.isEmpty {
                    Text("No clip yet.").font(.subheadline).foregroundStyle(palette.muted)
                }
                NavigationLink { SpeciesHistoryView(species: species) } label: { Text("Sighting history") }
            }
        } header: {
            Text("Species ID card").id(Self.scrollID)
        }
        .sheet(isPresented: $signingIn) { SignInSheet(account: .shared) }
    }
}

/// A bird's page opened at its Species ID card (the ✓ in the Species list, #207; the web app's `focusIdCardOnOpen`).
struct SpeciesCardLink: Hashable {
    let species: Species
}

/// The clip: play it, see it (the identifying windows outlined and labelled with their confidence), read which windows
/// they were, and run "Why this ID" on the best one (the web app's `clip-card.ts`).
struct ClipCard: View {
    let clip: SpeciesClipRecord
    let species: Species
    @State private var player = ClipPlayer()
    @State private var picture: CGImage?
    @State private var why = WhyRunner()
    @Environment(\.palette) private var palette

    var body: some View {
        let windows = clip.windows
        let best = Clips.whyWindow(windows: windows, durationSec: clip.durationSec, confidence: clip.confidence)
        VStack(alignment: .leading, spacing: 8) {
            Button {
                player.toggle(clip.fileURL)
            } label: {
                Label(player.playing == clip.fileURL ? "Stop" : "Play the \(Int(clip.durationSec.rounded())) s clip · \(History.percent(clip.confidence))",
                      systemImage: player.playing == clip.fileURL ? "stop.fill" : "play.fill")
            }
            .buttonStyle(.borderless)
            if let m = player.message { Text(m).font(.footnote).foregroundStyle(palette.muted) }
            spectrogram(windows)
            Text("Outlined: the 3 s windows that identified it, with their confidence. Tap to play from there.").font(.caption).foregroundStyle(palette.muted)
            Text(Clips.describe(windows)).font(.footnote).foregroundStyle(palette.muted)
            whyPart(best)
            Text(Clips.windowMeaning).font(.footnote).foregroundStyle(palette.text)
        }
        .task(id: clip.fileName) {
            let url = clip.fileURL
            picture = await Task.detached { (try? FileImport.decode(url))?.samples }.value.flatMap { WhyPicture.image($0) }
        }
        .onDisappear { player.stop() }
    }

    private func spectrogram(_ windows: [Clips.Window]) -> some View {
        GeometryReader { geo in
            ZStack {
                if let picture { Image(decorative: picture, scale: 1).resizable().interpolation(.medium) } else { Color.black }
                Canvas { ctx, size in
                    let d = max(clip.durationSec, Clips.windowSeconds)
                    for o in Clips.outlines(windows: windows, durationSec: clip.durationSec) ?? [] {
                        let rect = CGRect(x: o.start / d * size.width, y: 1, width: (o.end - o.start) / d * size.width, height: size.height - 2)
                        ctx.stroke(Path(rect), with: .color(.black.opacity(0.8)), lineWidth: 4)
                        ctx.stroke(Path(rect), with: .color(species.color.color), lineWidth: 2)
                        ctx.draw(Text(o.label).font(.caption2.bold()).foregroundStyle(.white), at: CGPoint(x: rect.minX + 4, y: rect.minY + 4), anchor: .topLeading)
                    }
                    // "Why this ID" on the clip itself, over its window, as the web app's clip card (#201).
                    if let shot = why.shot {
                        WhyOverlay.draw(&ctx, shot, x0: shot.offsetSec / d * size.width,
                                        x1: (shot.offsetSec + Clips.windowSeconds) / d * size.width, height: size.height)
                    }
                }
                // The moving line and a tap to play from there, as on a recording's spectrogram (#206).
                PlaybackLine(player: player, url: clip.fileURL, durationSec: clip.durationSec, width: geo.size.width)
            }
            .contentShape(Rectangle())
            .onTapGesture { p in
                player.play(clip.fileURL, from: RecordingText.seekSec(x: p.x, width: geo.size.width, durationSec: clip.durationSec))
            }
        }
        .frame(height: 140)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityElement()
        .accessibilityLabel("Spectrogram of the saved \(clip.common) clip, with the windows that identified it outlined")
        .accessibilityHint("Tap to play from that point")
    }

    @ViewBuilder private func whyPart(_ best: (offsetSec: Double, confidence: Double, known: Bool)) -> some View {
        if let shot = why.shot {
            Text(Occlusion.clipLine(result: shot.result, offsetSec: shot.offsetSec)).font(.footnote)
        }
        if why.running != nil {
            ProgressView(value: Double(why.done), total: Double(max(1, why.total))) {
                Text(why.done == 0 ? "Reading the clip…" : "Model pass \(why.done) of \(why.total)…").font(.footnote).monospacedDigit()
            }
            Button("Cancel") { why.cancel() }.buttonStyle(.borderless)
        } else {
            Button("Why this ID? (\(best.known ? "window at \(Occlusion.clock(best.offsetSec))" : "clip centre"))") {
                Task { await why.run(url: clip.fileURL, offsetSec: best.offsetSec, species: species, grid: AppSettings.shared.whyGrid) }
            }
            .buttonStyle(.borderless)
            Text("Mutes parts of the \(best.known ? "best window" : "middle 3 s") (\(Occlusion.planNote(AppSettings.shared.whyGrid, perPassMs: WhyRunner.perPassMs).dropLast())) to show what the ID depends on. Runs only when you tap.")
                .font(.caption).foregroundStyle(palette.muted)
        }
        if let m = why.message { Text(m).font(.footnote).foregroundStyle(palette.error) }
    }
}
