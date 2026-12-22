import MapKit
import SwiftData
import SwiftUI

/// Members' "Sighting history" for one bird (DECISIONS.md #27, #29, #181), as the web app's
/// `src/ui/views/species-history.ts`: a summary, a map of where you heard it (pins, or a heat map from 10 located
/// sightings on), and every sighting, newest first. Built only from this phone's own sightings; nothing is sent.
nonisolated enum History {
    static let feature = "Sighting history"
    /// Below this many located sightings the map starts on pins; from here on, heat.
    static let heatDefaultMinSightings = 10

    enum Mode: Equatable { case pins, heat }

    static func defaultMode(located: Int) -> Mode { located < heatDefaultMinSightings ? .pins : .heat }

    /// Who may open it (`memberAccess`): approved members; the rest see one line instead.
    enum Access: Equatable { case member, signedOut, pending, blocked }

    static func access(status: String?) -> Access {
        guard let status else { return .signedOut }
        switch status {
        case "approved": return .member
        case "pending": return .pending
        default: return .blocked
        }
    }

    /// The line shown in place of a member feature (`lockedNote`).
    static func lockedNote(_ access: Access, feature: String = feature) -> String {
        switch access {
        case .signedOut, .member: "Sign in to unlock \(feature)."
        case .pending: "\(feature) unlocks once your account is approved."
        case .blocked: "Your account cannot use \(feature)."
        }
    }

    static func when(_ d: Date) -> String { d.formatted(date: .abbreviated, time: .shortened) }

    static func percent(_ p: Double) -> String { "\(Int((p * 100).rounded()))%" }

    static func plural(_ n: Int, _ one: String) -> String { "\(n) \(one)\(n == 1 ? "" : "s")" }

    /// One sighting in a line (`describeSighting`): "Dec 20, 2026 at 8:10 PM – 8:12 PM · peak 95% · 10 windows".
    static func describe(first: Date, last: Date, peak: Double, hits: Int) -> String {
        let span = first == last ? when(first) : "\(when(first)) – \(last.formatted(date: .omitted, time: .standard))"
        return "\(span) · peak \(percent(peak)) · \(plural(hits, "window"))"
    }

    /// The summary line, from sightings in time order (oldest first).
    static func summary(count: Int, windows: Int, located: Int, first: Date?, last: Date?) -> String {
        guard count > 0, let first, let last else { return "No sightings of this species yet." }
        return "\(plural(count, "sighting")) (\(plural(windows, "analysed window"))), \(located) with a position · first \(when(first)) · last \(when(last))"
    }

    /// A sighting's place in one line: "41.6005, -93.7241 · ±12 m".
    static func position(latitude: Double?, longitude: Double?, accuracy: Double?) -> String {
        guard let latitude, let longitude else { return "No position recorded" }
        let at = String(format: "%.4f, %.4f", latitude, longitude)
        return accuracy.map { "\(at) · ±\(Int($0.rounded())) m" } ?? at
    }

    /// How hot a sighting glows on the heat map: its peak confidence, at least 0.2 (the web app's heat weight).
    static func heatWeight(_ peak: Double) -> Double { max(0.2, min(1, peak)) }

    /// The map's area: every sighting with a 20 % margin, never closer than about 1.5 km across (the web app fits the
    /// bounds padded by 0.2 at zoom 15 at most).
    static func region(_ points: [(latitude: Double, longitude: Double)], minSpan: Double = 0.014) -> MKCoordinateRegion? {
        guard let first = points.first else { return nil }
        var lo = first, hi = first
        for p in points.dropFirst() {
            lo = (min(lo.latitude, p.latitude), min(lo.longitude, p.longitude))
            hi = (max(hi.latitude, p.latitude), max(hi.longitude, p.longitude))
        }
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (lo.latitude + hi.latitude) / 2, longitude: (lo.longitude + hi.longitude) / 2),
            span: MKCoordinateSpan(latitudeDelta: max(minSpan, (hi.latitude - lo.latitude) * 1.4),
                                   longitudeDelta: max(minSpan, (hi.longitude - lo.longitude) * 1.4)))
    }
}

/// The page, behind the member gate.
struct SpeciesHistoryView: View {
    let species: Species
    @State private var signingIn = false
    @Environment(\.palette) private var palette
    private var account: Account { .shared }

    /// The account's access; in debug builds `-birdbrain.debugMember YES` opens it without an account, for the
    /// simulator (never in the App Store build).
    private var access: History.Access {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "birdbrain.debugMember") { return .member }
        #endif
        return History.access(status: account.user?.status)
    }

    var body: some View {
        Group {
            if access == .member {
                HistoryBody(species: species)
            } else {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(History.lockedNote(access)).foregroundStyle(palette.muted)
                            if access == .signedOut { Button("Sign in or create an account") { signingIn = true } }
                        }
                    }
                    .cardRows()
                }
                .themedList()
            }
        }
        .sheet(isPresented: $signingIn) { SignInSheet(account: .shared) }
        .navigationTitle(History.feature)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct HistoryBody: View {
    let species: Species
    @Query private var sightings: [SightingRecord]
    @Query private var clips: [SpeciesClipRecord]
    @State private var mode: History.Mode?
    @Environment(\.palette) private var palette

    init(species: Species) {
        self.species = species
        let scientific = species.scientific
        _sightings = Query(filter: #Predicate<SightingRecord> { $0.scientific == scientific }, sort: \SightingRecord.firstTime)
        _clips = Query(filter: #Predicate<SpeciesClipRecord> { $0.scientific == scientific })
    }

    private var located: [SightingRecord] { sightings.filter(\.hasPosition) }

    var body: some View {
        List {
            Group {
                Section {
                    HStack(spacing: 12) {
                        Circle().fill(species.color.color).frame(width: 14, height: 14)
                        VStack(alignment: .leading) {
                            Text(species.common).font(.headline)
                            Text(species.scientific).font(.caption).italic().foregroundStyle(palette.muted)
                        }
                    }
                    if let clip = clips.first { HistoryClipPlayer(clip: clip) }
                    Text(History.summary(count: sightings.count, windows: sightings.reduce(0) { $0 + $1.hits }, located: located.count,
                                         first: sightings.first?.firstTime, last: sightings.last?.lastTime))
                        .font(.footnote).foregroundStyle(palette.muted)
                }
                if !located.isEmpty { mapSection }
                if !sightings.isEmpty {
                    Section("All sightings") {
                        ForEach(sightings.reversed()) { s in row(s) }
                    }
                }
            }
            .cardRows()
        }
        .themedList()
    }

    private var mapSection: some View {
        let current = mode ?? History.defaultMode(located: located.count)
        return Section {
            HistoryMap(sightings: located, color: species.color.color, mode: current)
                .frame(height: 280)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text("Your own sightings, from this phone. The map needs a connection.")
                .font(.footnote).foregroundStyle(palette.muted)
        } header: {
            HStack {
                Text("Where you heard it")
                Spacer()
                Button(current == .heat ? "Show pins" : "Show heat map") { mode = current == .heat ? .pins : .heat }
                    .font(.footnote.weight(.semibold))
                    .accessibilityValue(current == .heat ? "Heat map" : "Pins")
            }
        }
    }

    private func row(_ s: SightingRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(History.when(s.firstTime)).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(History.percent(s.peakConfidence)) · \(s.source)").font(.subheadline).monospacedDigit()
            }
            Text(History.describe(first: s.firstTime, last: s.lastTime, peak: s.peakConfidence, hits: s.hits))
                .font(.caption).foregroundStyle(palette.muted)
            if s.soundOnly {
                Text("Verified by sound only, not location: this bird isn’t usually here.").font(.caption).foregroundStyle(palette.warn)
            }
            if let lat = s.latitude, let lon = s.longitude {
                LocationDetails(latitude: lat, longitude: lon, accuracy: s.accuracy, fixTime: s.fixTime, time: s.firstTime)
                    .padding(.top, 2)
            } else {
                Text(History.position(latitude: nil, longitude: nil, accuracy: nil)).font(.caption).foregroundStyle(palette.muted)
            }
        }
    }
}

/// Apple Maps with the sightings as pins in the bird's colour, or as a heat map: soft circles that build up where it
/// was heard often, from cool to hot by its confidence (the web app's accent → warn → error gradient).
private struct HistoryMap: View {
    let sightings: [SightingRecord]
    let color: Color
    let mode: History.Mode
    @Environment(\.palette) private var palette

    var body: some View {
        let area = History.region(sightings.compactMap { s in s.latitude.flatMap { lat in s.longitude.map { (lat, $0) } } })
        Map(initialPosition: area.map(MapCameraPosition.region) ?? .automatic) {
            ForEach(sightings) { s in
                let at = CLLocationCoordinate2D(latitude: s.latitude ?? 0, longitude: s.longitude ?? 0)
                if mode == .heat {
                    let w = History.heatWeight(s.peakConfidence)
                    MapCircle(center: at, radius: 140)
                        .foregroundStyle((w < 0.475 ? palette.accent : w < 0.825 ? palette.warn : palette.error).opacity(0.18 + 0.2 * w))
                    MapCircle(center: at, radius: 60)
                        .foregroundStyle((w < 0.475 ? palette.accent : w < 0.825 ? palette.warn : palette.error).opacity(0.25 + 0.25 * w))
                } else {
                    Annotation(History.when(s.firstTime), coordinate: at, anchor: .center) {
                        Circle().fill(color).frame(width: 16, height: 16).overlay(Circle().stroke(.white, lineWidth: 1.5))
                    }
                    .annotationTitles(.hidden)
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
    }
}

/// The bird's clip at the top of its history (the web app's clip player there, #187).
private struct HistoryClipPlayer: View {
    let clip: SpeciesClipRecord
    @State private var player = ClipPlayer()
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                player.toggle(clip.fileURL)
            } label: {
                Label(player.playing == clip.fileURL ? "Stop" : "Play its clip (\(Int(clip.durationSec.rounded())) s, \(History.percent(clip.confidence)))",
                      systemImage: player.playing == clip.fileURL ? "stop.fill" : "play.fill")
            }
            .buttonStyle(.borderless)
            if let m = player.message { Text(m).font(.footnote).foregroundStyle(palette.muted) }
        }
        .onDisappear { player.stop() }
    }
}
