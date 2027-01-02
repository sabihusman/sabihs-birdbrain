import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The Recordings tab, as the web app's (`src/ui/views/recordings.ts`; DECISIONS.md #157): "Import audio file", then a
/// card per saved sound (the windows Listen kept and imported files), newest first, with the birds found in it.
struct RecordingsView: View {
    let listen: ListenModel
    @Query(sort: \RecordingRecord.createdAt, order: .reverse) private var recordings: [RecordingRecord]
    @Query private var detections: [DetectionRecord]
    @Environment(\.modelContext) private var context
    @Environment(\.palette) private var palette
    @State private var importer = Importer()
    @State private var picking = false
    @State private var dayToDelete: Date?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.s3) {
                    PageTitle("Recordings")
                    importCard
                    if recordings.isEmpty {
                        Text("No recordings yet. Windows with a bird are kept while you listen, or import a file.")
                            .foregroundStyle(palette.muted)
                    }
                    // By day, newest first, each day with its delete button (#168).
                    ForEach(days, id: \.day) { group in
                        DayHeading(day: group.day) { dayToDelete = group.day }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.muted)
                            .padding(.top, Metrics.s2)
                        ForEach(group.items) { r in
                            NavigationLink(value: r.id) { RecordingCard(recording: r, birds: birds(in: r)) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .padding(Metrics.s3)
            }
            .background(palette.page)
            .toolbar(.hidden, for: .navigationBar)
            .deleteDayConfirmation(day: $dayToDelete, context: context)
            .navigationDestination(for: String.self) { id in
                if let r = recordings.first(where: { $0.id == id }) { RecordingDetailView(recording: r, birds: birds(in: r), location: listen.locationConfidences,
                                                                                                   listening: listen.isActive) } else { GonePage() }
            }
            .navigationDestination(for: Species.self) { SpeciesPage(species: $0) }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.audio]) { result in
                if case .success(let url) = result {
                    Task { await importer.importFile(url, store: SightingStore(context: context), location: listen.locationConfidences) }
                }
            }
        }
    }

    private var importCard: some View {
        VStack(alignment: .leading, spacing: Metrics.s2) {
            Button("Import audio file") { picking = true }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(importer.busy)
            Group {
                switch importer.state {
                case .idle:
                    EmptyView()
                case .reading(let name):
                    Label("Reading “\(name)”…", systemImage: "hourglass")
                case .analysing(let name, let done, let total):
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Analysing “\(name)”: window \(done + 1) of \(total)")
                        ProgressView(value: Double(done), total: Double(max(1, total))).tint(palette.accent)
                    }
                case .finished(let name, let birds, let capped):
                    Text("“\(name)”: \(birds == 0 ? "no bird found" : "\(birds) bird window\(birds == 1 ? "" : "s") found")"
                         + (capped ? " in its first 60 seconds." : "."))
                case .failed(let message):
                    Text(message).foregroundStyle(palette.error)
                }
            }
            .font(.subheadline)
            .foregroundStyle(palette.text)
            Text("Recordings are 16-bit WAV at 48 kHz, kept on this phone only. Imported files are analysed here and cut to 60 seconds."
                 + (listen.locationConfidences == nil ? "" : " The location filter from Listen applies."))
                .font(.footnote).foregroundStyle(palette.muted)
        }
        .card(padding: Metrics.s4)
    }

    private var days: [(day: Date, items: [RecordingRecord])] {
        let grouped = Dictionary(grouping: recordings) { Calendar.current.startOfDay(for: $0.createdAt) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0]!) }
    }

    /// The birds found in a recording: one entry per bird, most confident first.
    private func birds(in r: RecordingRecord) -> [RecordingBird] {
        let mine = detections.filter { $0.recordingId == r.id }
        return Dictionary(grouping: mine, by: \.scientific).map { sci, ds in
            RecordingBird(species: Species(index: -1, scientific: sci, common: ds[0].common, isBird: true),
                          best: ds.map(\.confidence).max() ?? 0, windows: ds.count,
                          offsets: ds.compactMap(\.offsetSec).sorted(),
                          bestOffset: ds.max { $0.confidence < $1.confidence }?.offsetSec,
                          matched: ds.compactMap { d in d.offsetSec.map { ($0, d.confidence) } })
        }
        .sorted { $0.best > $1.best }
    }
}

struct RecordingBird: Identifiable {
    let species: Species
    let best: Double
    let windows: Int
    let offsets: [Double]
    /// Where its most confident window starts, for "Why this ID" (#178).
    var bestOffset: Double? = nil
    /// Each window it was found in: where it starts and how sure (the Spectrogram card, #188).
    var matched: [(offsetSec: Double, confidence: Double)] = []
    var id: String { species.scientific }
}

/// One recording: its top bird (or name), when, how long, size, source, and its birds as bars (the web app's card).
private struct RecordingCard: View {
    let recording: RecordingRecord
    let birds: [RecordingBird]
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.s2) {
            Text(birds.first?.species.common ?? recording.name).font(.title3.weight(.semibold)).foregroundStyle(palette.text)
            Text(RecordingDetailView.subtitle(recording, top: birds.first)).font(.subheadline).foregroundStyle(palette.muted)
            if birds.isEmpty {
                Text(recording.notAnalysed ? "Not analysed yet · open it to find the birds" : "No bird found")
                    .font(.subheadline).foregroundStyle(palette.muted)
            }
            ForEach(birds.prefix(3)) { b in BirdBar(bird: b) }
            if birds.count > 3 {
                Text("Also: \(birds.dropFirst(3).map(\.species.common).joined(separator: ", "))")
                    .font(.footnote).foregroundStyle(palette.muted)
            }
        }
        .card()
    }
}

/// A bird found in a recording: colour, names, and its best confidence as a bar and a number.
private struct BirdBar: View {
    let bird: RecordingBird
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 4).fill(bird.species.color.color).frame(width: 16, height: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(bird.species.common).foregroundStyle(palette.text)
                Text(bird.species.scientific).font(.caption).italic().foregroundStyle(palette.muted)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(palette.line)
                        Capsule().fill(bird.species.color.color).frame(width: g.size.width * bird.best)
                    }
                }
                .frame(width: 80, height: 6)
                Text("\(Int((bird.best * 100).rounded()))%").monospacedDigit().foregroundStyle(palette.text)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Metrics.controlRadius).fill(palette.surface2))
        .accessibilityElement(children: .combine)
    }
}

/// A recording's page: play it, its birds (each opening its species page), and delete with the web app's two choices.
struct RecordingDetailView: View {
    let recording: RecordingRecord
    let birds: [RecordingBird]
    /// The location filter Listen worked out, for analysing a "● Record" recording (#173).
    var location: [Float]?
    /// Why this ID waits while Listen uses the model (#178).
    var listening = false
    @State private var analyser = Importer()
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var player = ClipPlayer()
    /// Why this ID: its card runs it, the spectrogram shows it (#200).
    @State private var why = WhyRunner()
    /// Re-analyse was tapped (its line says "Analysed again"; #197).
    @State private var reanalysed = false
    @State private var confirmDelete = false
    /// The same birds elsewhere in the listen it came from, counted when Delete is tapped (#195).
    @State private var listen: (plan: SightingStore.RemovalPlan, birds: [String]) = (.init(), [])
    @State private var asking: Species?
    @State private var proving: SightingRecord?

    var body: some View {
        ScrollViewReader { proxy in
        List {
            Group {
                Section {
                    Text(recording.name).font(.headline)
                    Text(Self.subtitle(recording, top: nil)).font(.subheadline).foregroundStyle(palette.muted)
                    Button {
                        player.toggle(recording.fileURL)
                    } label: {
                        Label(player.playing == recording.fileURL ? "Stop" : "Play", systemImage: player.playing == recording.fileURL ? "stop.fill" : "play.fill")
                    }
                    if let m = player.message { Text(m).font(.footnote).foregroundStyle(palette.muted) }
                    ShareLink(item: RecordingFile(url: recording.fileURL, name: recording.name),
                              preview: SharePreview(RecordingExport.fileName(recording.name))) {
                        Label(RecordingExport.button, systemImage: "square.and.arrow.up")
                    }
                    // Again with the model and settings in use now (the web app's "Re-analyse", #197).
                    if !recording.notAnalysed && !analyser.busy {
                        Button { reanalysed = true; analyse() } label: { Label(RecordingText.reanalyse, systemImage: "arrow.clockwise") }
                        // Only after Re-analyse, not after the first analysis on opening.
                        if reanalysed, case .finished = analyser.state {
                            Text(RecordingText.reanalysed(model: BirdModelHost.shared.name ?? "BirdNET", threshold: AppSettings.shared.threshold))
                                .font(.footnote).foregroundStyle(palette.muted)
                        }
                    }
                }
                Section("Spectrogram") {
                    RecordingSpectrogram(url: recording.fileURL, durationSec: recording.durationSec, marks: marks, player: player, why: why.shot)
                        .id(Self.spectrogramID)
                    if let top = birds.first {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(RecordingText.confidenceLine(best: top.best, threshold: Double(AppSettings.shared.threshold)))
                                .font(.subheadline).monospacedDigit()
                            let lines = RecordingText.windowLines(top.matched, durationSec: recording.durationSec)
                            if lines.count > 1 {
                                Text("\(top.species.common) matched in \(lines.count) windows:").font(.footnote).foregroundStyle(palette.muted)
                                ForEach(lines, id: \.self) { Text("• \($0)").font(.footnote).monospacedDigit() }
                            } else if let one = lines.first {
                                Text("Matched in one 3 s window (\(one.components(separatedBy: " · ")[0])).").font(.footnote).foregroundStyle(palette.muted)
                            }
                        }
                    } else if !recording.notAnalysed {
                        Text("No bird reached your minimum of \(Occlusion.percent(AppSettings.shared.threshold)).").font(.footnote).foregroundStyle(palette.muted)
                    }
                }
                if recording.notAnalysed || analyser.busy {
                    Section(recording.notAnalysed ? "Not analysed yet" : RecordingText.analysingAgain) {
                        if case .analysing(_, let done, let total) = analyser.state {
                            ProgressView(value: Double(done), total: Double(max(1, total))) {
                                Text("Analysing window \(done + 1) of \(total)…")
                            }
                        } else if analyser.busy {
                            ProgressView("Reading the recording…")
                        } else {
                            Text("Find the birds in this recording with \(BirdModelHost.shared.name ?? "BirdNET"), on this phone.")
                                .font(.subheadline).foregroundStyle(palette.muted)
                            Button("Analyse") { analyse() }
                        }
                        if case .failed(let message) = analyser.state { Text(message).font(.footnote).foregroundStyle(palette.error) }
                    }
                }
                Section(birds.isEmpty ? (recording.notAnalysed ? "Birds" : "No bird found") : "Birds found") {
                    ForEach(birds) { b in
                        NavigationLink(value: b.species) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Circle().fill(b.species.color.color).frame(width: 12, height: 12)
                                    Text(b.species.common)
                                    Spacer(minLength: 0)
                                    if b.species.isBird, let s = SightingStore(context: context).sighting(of: b.species.scientific, in: recording.id) {
                                        HowSureButton(bird: b.species.common, best: b.best) { proving = s }
                                    } else {
                                        Text("\(Int((b.best * 100).rounded()))%").monospacedDigit()
                                    }
                                }
                                if !b.offsets.isEmpty {
                                    Text("At " + b.offsets.prefix(8).map { String(format: "%d:%02d", Int($0) / 60, Int($0) % 60) }.joined(separator: ", ")
                                         + (b.offsets.count > 8 ? "…" : ""))
                                        .font(.caption).foregroundStyle(palette.muted).monospacedDigit()
                                }
                            }
                        }
                    }
                }
                WhyThisIDSection(recording: recording, birds: birds, analysing: analyser.busy, listening: listening, runner: why)
                // "About this bird" and Ask follow the top bird, as the web app's recording page (#194).
                if let top = birds.first?.species {
                    AboutBird(species: top) {
                        Section {
                            Button { asking = top } label: { Label("Ask about the \(top.common)", systemImage: "bubble.left.and.text.bubble.right") }
                        }
                    }
                } else {
                    Section("About this bird") {
                        Text(recording.notAnalysed || analyser.busy ? RecordingText.analyseToLookUp : RecordingText.noBirdToLookUp)
                            .font(.footnote).foregroundStyle(palette.muted)
                    }
                }
                Section {
                    Button("Delete this recording", role: .destructive) {
                        listen = (try? SightingStore(context: context).removeListenBirds(recording, dryRun: true)) ?? (.init(), [])
                        confirmDelete = true
                    }
                }
            }
            .cardRows()
        }
        .themedList()
        // As the web app: a finished "Why this ID" brings the spectrogram it is drawn on into view (#200).
        .onChange(of: why.shot?.id) { _, id in
            if id != nil { withAnimation { proxy.scrollTo(Self.spectrogramID, anchor: .top) } }
        }
        }
        .navigationTitle(birds.first?.species.common ?? recording.name)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Delete this recording?", isPresented: $confirmDelete, titleVisibility: .visible) {
            if listen.plan.detections > 0 {
                Button(RemoveBirds.listenBoth(listen.birds), role: .destructive) { delete(keepBirds: false, rest: true) }
            }
            if !birds.isEmpty {
                Button("Delete the sound and its birds", role: .destructive) { delete(keepBirds: false) }
            }
            Button("Delete the sound, keep the birds", role: .destructive) { delete(keepBirds: true) }
        } message: {
            if listen.plan.detections > 0 {
                Text(RemoveBirds.listenLines(listen.plan, birds: listen.birds).joined(separator: " "))
            } else {
                Text(birds.isEmpty ? "The sound file is deleted from this phone."
                                   : "Keep the birds: they stay in Sightings without this sound. Or remove them with it.")
            }
        }
        .navigationDestination(item: $proving) { EvidencePage(sighting: $0) }
        .sheet(item: $asking) { AskSheet(species: $0, found: true) }
        .onDisappear { player.stop() }
        // As the web app: opened, a recording that was never analysed is analysed when the model is already loaded.
        .task { if recording.notAnalysed && BirdModelHost.shared.classifier != nil { analyse() } }
    }

    /// The windows with birds, each with the colours of the birds found in it, most confident first.
    private var marks: [(startSec: Double, colors: [Color])] {
        var byStart: [Double: [(Double, Color)]] = [:]
        for b in birds { for w in b.matched { byStart[w.offsetSec, default: []].append((w.confidence, b.species.color.color)) } }
        return byStart.keys.sorted().map { start in (start, byStart[start]!.sorted { $0.0 > $1.0 }.map(\.1)) }
    }

    private func analyse() {
        Task { await analyser.analyseRecording(recording, store: SightingStore(context: context), location: location) }
    }

    /// `rest`: the same birds go from the rest of the listen first (#195); members' bird list is sent again.
    private func delete(keepBirds: Bool, rest: Bool = false) {
        player.stop()
        let store = SightingStore(context: context)
        if rest { try? store.removeListenBirds(recording) }
        try? store.delete(recording, keepBirds: keepBirds)
        if rest { Task { await FriendsModel.shared.sync(context: context) } }
        dismiss()
    }

    private static let spectrogramID = "spectrogram"

    /// "Dec 20, 2026, 9:12 AM · 0:03 · 281 KB · import · 95%", as the web app's.
    static func subtitle(_ r: RecordingRecord, top: RecordingBird?) -> String {
        var parts = [r.createdAt.formatted(date: .abbreviated, time: .shortened),
                     String(format: "%d:%02d", Int(r.durationSec) / 60, Int(r.durationSec.rounded()) % 60),
                     ByteCountFormatter.string(fromByteCount: Int64(r.bytes), countStyle: .file),
                     r.source == "autoclip" ? "kept while listening" : r.source]
        if let top { parts.append("\(Int((top.best * 100).rounded()))%") }
        return parts.joined(separator: " · ")
    }
}
