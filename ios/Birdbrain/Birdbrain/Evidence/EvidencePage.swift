import CoreLocation
import SwiftData
import SwiftUI

/// "How sure?" on a bird's row, straight to its page (#226). In words: a picture alone says nothing.
struct HowSureButton: View {
    let bird: String
    /// The confidence, on a row that shows it: it stands above the button, as Sabih asked.
    var best: Double?
    let action: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        if let best {
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(Int((best * 100).rounded()))%").foregroundStyle(palette.text).monospacedDigit()
                // Taller to the finger than to the eye: the row keeps its height.
                Button(action: action) {
                    Text("How sure?").font(.footnote.weight(.semibold)).foregroundStyle(palette.accent).lineLimit(1).fixedSize()
                        .padding(.vertical, 12).padding(.leading, 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -12)
                .accessibilityLabel("How sure is it? \(bird)")
            }
        } else {
            pill
        }
    }

    private var pill: some View {
        Button(action: action) {
            Text("How sure?").font(.footnote.weight(.semibold)).foregroundStyle(palette.accent)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 12).frame(minHeight: 32)
                .background(Capsule().fill(palette.accent.opacity(0.14)))
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("How sure is it? \(bird)")
    }
}

/// "How sure is it?" (DECISIONS.md #220): the witnesses for a bird, one by one, its doubts, and the sound to judge by ear.
struct EvidencePage: View {
    /// Under V3.0's names, as sightings are saved.
    let scientific: String, common: String
    /// The listen it belongs to; nil: the one the bird was last heard in.
    let session: String?
    /// The listen going on now or just over, for look-alikes heard in the same sound.
    let listen: ListenModel?
    @Query private var sightings: [SightingRecord]
    @Environment(\.modelContext) private var context
    @Environment(\.palette) private var palette
    @State private var chances: [String: Float]?
    @State private var likely = TreeOfVoices.likely
    @State private var reports: Evidence.Reports?
    /// Whether the server offers eBird's reports (#237); without it this page has two witnesses.
    @AppStorage(EbirdSwitch.key) private var ebird = false
    @State private var player = ClipPlayer()

    init(species: Species, listen: ListenModel) {
        let bird = BirdNames.v3(species)
        self.init(bird.scientific, bird.common, session: listen.session, listen: listen)
    }

    init(sighting: SightingRecord) {
        self.init(sighting.scientific, sighting.common, session: sighting.sessionId, listen: nil)
    }

    private init(_ scientific: String, _ common: String, session: String?, listen: ListenModel?) {
        self.scientific = scientific
        self.common = common
        self.session = session
        self.listen = listen
        _sightings = Query(filter: #Predicate<SightingRecord> { $0.scientific == scientific }, sort: \SightingRecord.lastTime)
    }

    /// This bird's sightings in that listen; for a bird not in it, those of the listen it was last heard in.
    private var mine: [SightingRecord] {
        let own = sightings.filter { $0.sessionId == session }
        guard own.isEmpty, let last = sightings.last else { return own }
        return sightings.filter { $0.sessionId == last.sessionId }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.s3) {
                if let last = mine.last {
                    let evidence = evidence(mine)
                    EvidenceScene(scientific: scientific, common: common, headline: evidence.headline)
                    Text(evidence.advice).foregroundStyle(palette.text)
                    witnesses(evidence, last: last)
                    ForEach(evidence.doubts) { DoubtRow(doubt: $0) }
                    sound
                } else {
                    Text("This bird is no longer in your sightings.").foregroundStyle(palette.muted).card()
                }
            }
            .padding(Metrics.s3)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(palette.page)
        .navigationTitle("How sure is it?")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: place(of: mine.last)?.key) { await score() }
        .task { if Account.shared.isApproved, EbirdSwitch.isDue() { _ = await AskRules.services() } }
        .onDisappear { player.stop() }
    }

    // MARK: Gathering

    private func evidence(_ mine: [SightingRecord]) -> Evidence {
        let sound = Evidence.Sound(best: mine.map(\.peakConfidence).max() ?? 0, windows: mine.reduce(0) { $0 + $1.hits }, times: mine.count)
        let live = listen?.session == mine.last?.sessionId ? listen?.rivals[scientific] ?? [:] : [:]
        return Evidence(sound: sound, chance: chances?[scientific], reports: reports,
                        doubts: Evidence.doubts(for: scientific, calls: mine.map { $0.firstTime...max($0.firstTime, $0.lastTime) },
                                                heard: heardWith(mine), rivals: live, name: Self.name,
                                                here: { chances?[$0].map { $0 >= Detections.locationThreshold } ?? true }),
                        likely: likely)
    }

    /// The copycats heard in the same listen, and when.
    private func heardWith(_ mine: [SightingRecord]) -> [String: [ClosedRange<Date>]] {
        guard let session = mine.last?.sessionId else { return [:] }
        var out: [String: [ClosedRange<Date>]] = [:]
        for m in SoundAlikes.mimics(of: scientific) {
            let other = m.scientific
            let found = try? context.fetch(FetchDescriptor<SightingRecord>(predicate: #Predicate { $0.scientific == other && $0.sessionId == session }))
            if let found, !found.isEmpty { out[other] = found.map { $0.firstTime...max($0.firstTime, $0.lastTime) } }
        }
        return out
    }

    private struct Place: Equatable {
        let latitude: Double, longitude: Double, week: Int
        var key: String { "\(AskRegion.roundCoordinate(latitude)),\(AskRegion.roundCoordinate(longitude)),\(week)" }
    }

    /// Where it was heard, else where the filter works for.
    private func place(of s: SightingRecord?) -> Place? {
        guard let s else { return nil }
        let here = LocationService.shared.filterLocation?.coordinate
        guard let lat = s.latitude ?? here?.latitude, let lon = s.longitude ?? here?.longitude else { return nil }
        return Place(latitude: lat, longitude: lon, week: BirdNETWeek.of(s.lastTime))
    }

    private func score() async {
        guard let p = place(of: mine.last) else { chances = nil; return }
        let wanted = Set([scientific] + SoundAlikes.alike(scientific).map(\.scientific) + SoundAlikes.mimics(of: scientific).map(\.scientific))
        let found = try? await BirdModelHost.shared.run { model in
            (try model.locationConfidences(latitude: p.latitude, longitude: p.longitude, week: p.week), model.species)
        }
        guard let (scores, species) = found, !Task.isCancelled else { return }
        var out: [String: Float] = [:]
        for s in species where s.index < scores.count {
            let name = BirdNames.v3(s).scientific
            if wanted.contains(name) { out[name] = max(scores[s.index], out[name] ?? 0) }
        }
        likely = TreeOfVoices.likely
        chances = out
    }

    /// The English name BirdNET uses, from its own list.
    private static func name(_ scientific: String) -> String { names[scientific] ?? scientific }
    private static let names: [String: String] = {
        guard let url = Bundle.main.url(forResource: "birdnet-v3.0-labels", withExtension: "json"), let data = try? Data(contentsOf: url),
              let list = try? Species.v3List(labelsJSON: data).species else { return [:] }
        return Dictionary(list.map { ($0.scientific, $0.common) }, uniquingKeysWith: { a, _ in a })
    }()

    // MARK: Parts

    private func witnesses(_ e: Evidence, last: SightingRecord) -> some View {
        let recent = BirdNETWeek.of(last.lastTime) == BirdNETWeek.of(.now) && Date.now.timeIntervalSince(last.lastTime) < 20 * 86_400
        let when = recent ? "this week" : "in \(SeasonYear.when(BirdNETWeek.of(last.lastTime) - 1))"
        return VStack(spacing: 10) {
            WitnessRow(stand: e.sound.stand, title: "The sound", value: Evidence.percent(e.sound.best), line: e.soundLine)
            WitnessRow(stand: e.place, title: "The place and week", value: e.chance.map { Evidence.percent(Double($0)) }, line: e.placeLine(when: when))
            if ebird {
                ReportsRow(scientific: scientific, last: last.lastTime, latitude: place(of: last)?.latitude, longitude: place(of: last)?.longitude, reports: $reports)
            }
        }
    }

    /// The best saved window, to judge by ear.
    @ViewBuilder private var sound: some View {
        let store = SightingStore(context: context)
        if let rec = mine.sorted(by: { $0.peakConfidence > $1.peakConfidence }).lazy.compactMap({ store.recording(id: $0.recordingId) }).first(where: { $0.source == "autoclip" }) {
            let playing = player.playing == rec.fileURL
            VStack(alignment: .leading, spacing: 6) {
                Button { player.toggle(rec.fileURL) } label: { Label(playing ? "Stop" : "Hear it again", systemImage: playing ? "stop.fill" : "play.fill") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(listen?.isActive == true)
                if let note = player.message ?? (listen?.isActive == true ? "Stop listening to play it." : nil) {
                    Text(note).font(.footnote).foregroundStyle(palette.muted)
                }
            }
        }
    }
}

/// One witness: what it says, and whether it agrees.
private struct WitnessRow: View {
    let stand: Evidence.Stand
    let title: String
    var value: String?
    let line: String
    @Environment(\.palette) private var palette

    static func icon(_ s: Evidence.Stand) -> (name: String, says: String) {
        switch s {
        case .yes: ("checkmark.circle.fill", "Agrees")
        case .weak: ("circle.lefthalf.filled", "Partly agrees")
        case .no: ("xmark.circle.fill", "Does not agree")
        case .unknown: ("questionmark.circle", "Not known")
        }
    }

    var body: some View {
        let icon = Self.icon(stand)
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon.name).font(.title2).frame(width: 30)
                .foregroundStyle(stand == .yes ? palette.accent : stand == .no ? palette.error : palette.muted)
                .accessibilityLabel(icon.says)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.body.weight(.bold)).foregroundStyle(palette.text)
                    Spacer(minLength: 8)
                    if let value { Text(value).font(.title3.weight(.heavy)).monospacedDigit().foregroundStyle(palette.text) }
                }
                Text(line).font(.subheadline).foregroundStyle(palette.muted)
            }
        }
        .card(padding: 14)
        .accessibilityElement(children: .combine)
    }
}

/// eBird: asked only on a tap, because the bird's name and a rough position leave the phone for it.
private struct ReportsRow: View {
    let scientific: String
    let last: Date
    let latitude: Double?, longitude: Double?
    @Binding var reports: Evidence.Reports?
    @State private var asking = false
    @State private var problem: String?
    @State private var signingIn = false
    @Environment(\.palette) private var palette
    private var account: Account { .shared }

    var body: some View {
        if let reports {
            VStack(alignment: .leading, spacing: 0) {
                WitnessRow(stand: reports.stand, title: "Reports nearby", value: reports.listed ? "\(reports.places)\(reports.more ? "+" : "")" : nil, line: Evidence.reportsLine(reports))
                if let url = URL(string: reports.url) {
                    Link("Reports from eBird", destination: url).font(.footnote).padding(.horizontal, 14).frame(minHeight: 44)
                }
            }
        } else {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "person.2").font(.body).frame(width: 30).foregroundStyle(palette.muted).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Reports nearby").font(.body.weight(.bold)).foregroundStyle(palette.text)
                    if Date.now.timeIntervalSince(last) > 30 * 86_400 {
                        note("Too long ago to check: eBird’s answer covers the last 30 days.")
                    } else if latitude == nil {
                        note("Without a location this can’t be checked.")
                    } else if !account.isApproved {
                        note(History.lockedNote(History.access(status: account.user?.status), feature: "Checking eBird"))
                        if account.session == nil { Button("Sign in or create an account") { signingIn = true }.foregroundStyle(palette.accent) }
                    } else {
                        Button { Task { await check() } } label: { Text(asking ? "Asking eBird…" : "Check eBird") }
                            .buttonStyle(SecondaryButtonStyle()).disabled(asking)
                        note(problem ?? "Sends the bird’s name and your position to about 10 km to Birdbrain’s server, which asks eBird. Nothing else.")
                    }
                }
            }
            .card(padding: 14)
            .sheet(isPresented: $signingIn) { SignInSheet(account: .shared) }
        }
    }

    private func note(_ text: String) -> some View { Text(text).font(.footnote).foregroundStyle(palette.muted) }

    private func check() async {
        guard let latitude, let longitude else { return }
        asking = true
        defer { asking = false }
        do { reports = try await account.nearbyReports(species: scientific, latitude: latitude, longitude: longitude) } catch {
            let code = (error as? API.Failure)?.code
            problem = code == "not_found" || code == "ebird_unavailable" || code == "unknown_species"
                ? "eBird can’t be checked right now." : error.localizedDescription
        }
    }
}

private struct DoubtRow: View {
    let doubt: Evidence.Doubt
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: doubt.kind == .tip ? "ear" : "exclamationmark.triangle.fill").font(.title3).frame(width: 30)
                .foregroundStyle(doubt.kind == .tip ? palette.muted : palette.warn).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(doubt.kind == .tip ? "Good to know" : "One doubt").font(.body.weight(.bold)).foregroundStyle(palette.text)
                Text(doubt.text).font(.subheadline).foregroundStyle(palette.muted)
            }
        }
        .card(padding: 14)
        .accessibilityElement(children: .combine)
    }
}

/// The bird on a post before a low sun, with the verdict beside it. Its own colours in both themes, like the tree.
private struct EvidenceScene: View {
    let scientific: String, common: String, headline: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                let w = size.width, h = size.height, x = w - 78
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: 0xF28B62)))
                ctx.fill(Path(ellipseIn: CGRect(x: x - 105, y: h / 2 - 100, width: 210, height: 210)), with: .color(Color(hex: 0xFFB08A)))
                ctx.fill(Path(roundedRect: CGRect(x: x - 26, y: h - 58, width: 52, height: 80), cornerRadius: 6), with: .color(Color(hex: 0x5A3A35)))
                ctx.fill(Path(roundedRect: CGRect(x: x - 32, y: h - 66, width: 64, height: 14), cornerRadius: 7), with: .color(Color(hex: 0x6F4A42)))
            }
            BirdArt(shape: .of(common), plumage: Plumage.of(scientific), width: 118)
                .offset(x: -78 + 59, y: -66 + 118 * (BirdArt.box.height - BirdArt.feet) / BirdArt.box.width)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            VStack(alignment: .leading, spacing: 6) {
                Text(common).font(.headline)
                Text(headline).font(.system(.title, weight: .heavy)).lineSpacing(-2)
            }
            .foregroundStyle(Color(hex: 0x14261F))
            .padding(Metrics.s3)
            .padding(.trailing, 130)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(minHeight: 230)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
