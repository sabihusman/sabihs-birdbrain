import AVFoundation
import MapKit
import SwiftData
import SwiftUI

/// Saved sightings, newest first, by day (DECISIONS.md #152), and at the top a switch to Species: the web app's
/// Species tab inside this one (#186; the iPhone's tab bar holds five).
struct SightingsView: View {
    @Query(sort: \SightingRecord.lastTime, order: .reverse) private var sightings: [SightingRecord]
    @Environment(\.palette) private var palette
    @Environment(\.modelContext) private var context
    @State private var dayToDelete: Date?
    @AppStorage("birdbrain.sightings.view") private var view = "sightings"
    @State private var path = NavigationPath()
    @State private var proving: SightingRecord?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                PageTitle(view == "species" ? "Species" : "Sightings")
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 0, trailing: 4))
                Picker("Show", selection: $view) {
                    Text("Sightings").tag("sightings")
                    Text("Species").tag("species")
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                Group {
                    if view == "species" {
                        SpeciesBrowser(openCard: { path.append(SpeciesCardLink(species: $0)) })
                    } else if sightings.isEmpty {
                        ContentUnavailableView("No sightings yet", systemImage: "binoculars",
                                               description: Text("Birds heard on Listen are saved here, on this phone only."))
                    } else {
                        ForEach(days, id: \.day) { group in
                            Section {
                                ForEach(group.items) { s in
                                    NavigationLink(value: s.id) { SightingRow(sighting: s) { proving = s } }
                                }
                            } header: {
                                DayHeading(day: group.day) { dayToDelete = group.day }
                            }
                        }
                    }
                }
                .cardRows()
                if view != "species" && !sightings.isEmpty {
                    Text("Kept on this phone only.").font(.caption).foregroundStyle(palette.muted).listRowBackground(Color.clear)
                }
            }
            .themedList()
            .toolbar(.hidden, for: .navigationBar)
            .deleteDayConfirmation(day: $dayToDelete, context: context)
            .navigationDestination(for: String.self) { id in
                if let s = sightings.first(where: { $0.id == id }) { SightingDetailView(sighting: s) } else { GonePage() }
            }
            .navigationDestination(for: Species.self) { SpeciesPage(species: $0) }
            .navigationDestination(item: $proving) { EvidencePage(sighting: $0) }
            .navigationDestination(for: SpeciesCardLink.self) { SpeciesPage(species: $0.species, toCard: true) }
        }
    }

    private var days: [(day: Date, items: [SightingRecord])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: sightings) { calendar.startOfDay(for: $0.lastTime) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0]!) }
    }
}

private struct SightingRow: View {
    let sighting: SightingRecord
    let onProof: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(SpeciesColor(scientificName: sighting.scientific).color).frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(sighting.common).foregroundStyle(palette.text)
                Text(subtitle).font(.caption).foregroundStyle(palette.muted).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            HowSureButton(bird: sighting.common, best: sighting.peakConfidence, action: onProof)
        }
    }

    private var subtitle: String {
        var parts = [sighting.firstTime.formatted(date: .omitted, time: .shortened)]
        if sighting.hits > 1 { parts.append("\(sighting.hits) windows") }
        if sighting.soundOnly { parts.append("sound only") }
        return parts.joined(separator: " · ")
    }
}

/// One sighting: when, how sure, where, and its saved window to play.
struct SightingDetailView: View {
    let sighting: SightingRecord
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var player = ClipPlayer()
    @State private var confirmDelete = false

    var body: some View {
        List {
            Group {
            Section {
                HStack(spacing: 12) {
                    Circle().fill(SpeciesColor(scientificName: sighting.scientific).color).frame(width: 18, height: 18)
                    VStack(alignment: .leading) {
                        Text(sighting.common).font(.title2.bold())
                        Text(sighting.scientific).italic().foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Confidence", value: "\(Int((sighting.peakConfidence * 100).rounded()))%")
                LabeledContent("Heard", value: heardText)
                if sighting.hits > 1 { LabeledContent("Windows", value: "\(sighting.hits)") }
                NavigationLink("How sure is it?") { EvidencePage(sighting: sighting) }
                NavigationLink("About this bird") {
                    SpeciesPage(species: Species(index: -1, scientific: sighting.scientific, common: sighting.common, isBird: true))
                }
                if sighting.fromWebApp {
                    Text("Brought over from the web app; its sound stayed in the browser.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if sighting.soundOnly {
                    // The web app's SOUND_ONLY_NOTE.
                    Text("Verified by sound only, not location: this bird isn’t usually here.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let rec = recording {
                Section("Sound") {
                    Button {
                        player.toggle(rec.fileURL)
                    } label: {
                        Label(player.playing == rec.fileURL ? "Stop" : "Play the \(Int(rec.durationSec)) s window",
                              systemImage: player.playing == rec.fileURL ? "stop.fill" : "play.fill")
                    }
                    if let message = player.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            if let lat = sighting.latitude, let lon = sighting.longitude {
                Section("Where") {
                    let here = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                    Map(initialPosition: .region(MKCoordinateRegion(center: here, latitudinalMeters: 3000, longitudinalMeters: 3000)),
                        interactionModes: []) {
                        Marker(sighting.common, coordinate: here)
                            .tint(SpeciesColor(scientificName: sighting.scientific).color)
                    }
                    .frame(height: 200)
                    .listRowInsets(EdgeInsets())
                    // Coordinates, Google Maps and the Plus Code, as the web app's location block (#182).
                    LocationDetails(latitude: lat, longitude: lon, accuracy: sighting.accuracy, fixTime: sighting.fixTime,
                                    time: sighting.firstTime)
                }
            }
            Section {
                Button("Delete this sighting", role: .destructive) { confirmDelete = true }
            }
            }
            .cardRows()
        }
        .themedList()
        .navigationTitle(sighting.common)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete this sighting?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                player.stop()
                try? SightingStore(context: context).delete(sighting)
                dismiss()
            }
        } message: {
            Text("Its \(sighting.hits == 1 ? "window" : "\(sighting.hits) windows") and saved sound are deleted too.")
        }
        .onDisappear { player.stop() }
    }

    private var recording: RecordingRecord? {
        SightingStore(context: context).recording(id: sighting.recordingId)
    }

    private var heardText: String {
        let first = sighting.firstTime.formatted(date: .abbreviated, time: .shortened)
        guard sighting.lastTime.timeIntervalSince(sighting.firstTime) >= 60 else { return first }
        return "\(first) – \(sighting.lastTime.formatted(date: .omitted, time: .shortened))"
    }
}

/// Plays a saved window. While Listen has the microphone, playing would stop it, so it says so instead.
@Observable
final class ClipPlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var playing: URL?
    private(set) var message: String?
    @ObservationIgnored private var player: AVAudioPlayer?

    /// Normal playback at normal volume: listening leaves the session in `.measurement` mode, and `setCategory` without a
    /// mode keeps it, so sounds played after a listen were hard to hear (#238).
    static func prepare(_ session: AVAudioSession) throws { try session.setCategory(.playback, mode: .default) }

    func toggle(_ url: URL) {
        if playing == url { stop(); return }
        stop()
        let session = AVAudioSession.sharedInstance()
        // `.playAndRecord`: listening that came back after an alarm (#224).
        if session.category == .record || session.category == .playAndRecord {
            message = "Stop listening to play it."
            return
        }
        do {
            try Self.prepare(session)
            try session.setActive(true)
            let original = try AVAudioPlayer(contentsOf: url)
            message = nil
            guard original.duration > Self.longSeconds else {
                // A sound that cannot be made louder still plays as it is.
                begin((try? Loudness.wav(url)).flatMap { try? AVAudioPlayer(data: $0) } ?? original, url)
                return
            }
            // A long recording takes a moment: worked out off the main thread.
            playing = url
            message = "Getting it ready…"
            preparing = Task { [weak self] in
                let data = await Task.detached { try? Loudness.wav(url) }.value
                guard let self, !Task.isCancelled, playing == url else { return }
                message = nil
                begin(data.flatMap { try? AVAudioPlayer(data: $0) } ?? original, url)
            }
        } catch {
            message = "Couldn’t play it (\(error.localizedDescription))."
        }
    }

    private static let longSeconds: TimeInterval = 30
    @ObservationIgnored private var preparing: Task<Void, Never>?
    /// Where a long recording starts once it is ready.
    @ObservationIgnored private var startAt: TimeInterval = 0

    private func begin(_ p: AVAudioPlayer, _ url: URL) {
        p.delegate = self
        p.currentTime = min(p.duration, startAt)
        startAt = 0
        p.play()
        player = p
        playing = url
    }

    func stop() {
        if preparing != nil, player == nil { message = nil }
        preparing?.cancel()
        preparing = nil
        startAt = 0
        player?.stop()
        player = nil
        playing = nil
    }

    /// Where playback is, in seconds (0 when stopped).
    var currentTime: TimeInterval { player?.currentTime ?? 0 }

    /// Plays `url` from `seconds` (the recording's spectrogram: tap to seek, #188).
    func play(_ url: URL, from seconds: TimeInterval) {
        if playing != url { toggle(url) }
        guard playing == url else { return }
        guard let player else { startAt = max(0, seconds); return }
        player.currentTime = max(0, min(player.duration, seconds))
        if !player.isPlaying { player.play() }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }
}
