import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Settings' pages (DECISIONS.md #248), a subject each.

/// How Listen looks: a picture and a line per layout (#172, #216).
struct LayoutPage: View {
    @Bindable var settings: AppSettings
    let account: Account
    @Environment(\.palette) private var palette

    var body: some View {
        let approved = ListenLayout.memberAccess(account)
        let chosen = ListenLayout.effective(settings.listenLayout, approved: approved)
        SettingsPage("Listen screen") {
            Section {
                ForEach(ListenLayout.offered(approved: approved)) { option in
                    Button { settings.listenLayout = option } label: {
                        HStack(spacing: 16) {
                            LayoutArt(layout: option, width: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.name).font(.headline).foregroundStyle(palette.text)
                                Text(option.summary).font(.subheadline).foregroundStyle(palette.muted)
                            }
                            Spacer(minLength: 0)
                            if option == chosen { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(palette.accent) }
                        }
                        .padding(.vertical, 6).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(option == chosen ? .isSelected : [])
                }
            } footer: {
                if !approved { Text("With an account you can also pick BirdAmp, a Winamp-style player.") }
            }
        }
    }
}

struct AlertsPage: View {
    @Bindable var settings: AppSettings
    var alerter: BirdAlerter = .shared

    var body: some View {
        SettingsPage("When a bird is found") {
            Section {
                Toggle("Vibrate", isOn: $settings.vibrateOnBird)
                Toggle("Play a sound", isOn: $settings.soundOnBird)
            } footer: {
                Text("When a bird is first heard, and again after 30 seconds without it. The silent switch mutes the sound.")
            }
            Section {
                Button("Try it") { alerter.preview() }.disabled(!settings.vibrateOnBird && !settings.soundOnBird)
            }
        }
    }
}

struct IdentificationPage: View {
    @Bindable var settings: AppSettings
    @Environment(\.palette) private var palette

    var body: some View {
        SettingsPage("Identification") {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("Show a bird from") { Text(SettingsText.percent(settings.threshold)).monospacedDigit().font(.headline) }
                    Slider(value: Binding(get: { Double(settings.threshold) }, set: { settings.threshold = Float($0) }), in: 0.05...0.95, step: 0.05)
                        .accessibilityLabel("Show a bird from")
                        .accessibilityValue("\(SettingsText.percent(settings.threshold)) sure")
                    HStack { Text("More birds"); Spacer(); Text("Fewer mistakes") }.font(.caption).foregroundStyle(palette.muted)
                }
                .padding(.vertical, 4)
            } header: { Text("How sure it must be") } footer: {
                Text("Lower catches faint and distant birds, with more wrong names. 60% suits most places.")
            }
            Section {
                Toggle("Other sounds too", isOn: $settings.includeNonBird)
            } footer: { Text("Dogs, engines, sirens, voices and the like.") }
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("Listens again every") { Text(String(format: "%.1f s", 3 - settings.overlapSeconds)).monospacedDigit() }
                    Slider(value: $settings.overlapSeconds, in: 0...2.5, step: 0.5)
                        .accessibilityLabel("Listens again every")
                        .accessibilityValue(String(format: "%.1f seconds", 3 - settings.overlapSeconds))
                    HStack { Text("Less battery"); Spacer(); Text("Catches short calls") }.font(.caption).foregroundStyle(palette.muted)
                }
                .padding(.vertical, 4)
                Picker("“Why this ID” detail", selection: $settings.whyGrid) {
                    ForEach(Occlusion.Grid.allCases) { Text($0.label).tag($0) }
                }
            } header: { Text("Fine tuning") } footer: {
                Text("Each check hears 3 seconds of sound. A change counts from the next Start. Finer “Why this ID” detail uses more battery.")
            }
        }
    }
}

struct RecordingPage: View {
    @Bindable var settings: AppSettings

    var body: some View {
        SettingsPage("Microphone and clips") {
            Section {
                Toggle("Save a clip of each bird", isOn: $settings.autoSaveClips)
            } footer: {
                Text("Keeps the 3 seconds a bird was found in, under Recordings. A bird gets another clip in the same listen only when it is clearer.")
            }
            Section {
                Toggle("Cut wind and handling noise", isOn: $settings.lowCut)
            } footer: {
                Text("Takes out rumble below 150 Hz before the bird is identified. Saved sound stays as recorded. Counts from the next Start.")
            }
        }
    }
}

/// What is saved on this phone: how much, taking it out, bringing it in, and deleting it (#158, #177).
struct DataPage: View {
    @Environment(\.modelContext) private var context
    @Environment(\.palette) private var palette
    @State private var totals = SightingStore.Totals()
    @State private var share: ShareFile?
    @State private var picking = false
    @State private var confirmDelete = false
    @State private var note: String?

    var body: some View {
        SettingsPage("Birds and recordings") {
            Section("On this phone") {
                LabeledContent("Sightings", value: totals.sightings.formatted())
                LabeledContent("Recordings", value: totals.recordings.formatted())
                LabeledContent("Space used", value: ByteCountFormatter.string(fromByteCount: Int64(totals.bytes), countStyle: .file))
            }
            if let note { Section { Text(note) } }
            Section {
                Button("Export as a spreadsheet (CSV)") { export(csv: true) }
                Button("Export for a map app (GeoJSON)") { export(csv: false) }
                Button("Import an exported file") { picking = true }
            } header: { Text("Export and import") } footer: {
                Text("Each bird with its times, place and how sure Birdbrain was, without the sounds. GeoJSON holds only birds with a place. Importing a file twice adds nothing twice.")
            }
            Section {
                Button("Delete all birds and recordings", role: .destructive) { confirmDelete = true }
                    .disabled(totals.sightings + totals.windows + totals.recordings == 0)
            } footer: { Text("Deleting the app deletes them too. Export first to keep a list.") }
        }
        .task { refresh() }
        .sheet(item: $share) { ShareSheet(items: [$0.url]).ignoresSafeArea() }
        .confirmationDialog("Delete all birds and recordings?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) { deleteAll() }
        } message: {
            Text("\(totals.sightings) sightings and \(totals.recordings) recordings will be deleted from this phone. This can’t be undone.")
        }
        .fileImporter(isPresented: $picking,
                      allowedContentTypes: [.commaSeparatedText, .json, UTType(filenameExtension: "geojson") ?? .json, .plainText]) { result in
            if case .success(let url) = result { importFile(url) }
        }
    }

    private func refresh() { totals = (try? SightingStore(context: context).totals()) ?? .init() }

    /// Reads an export, this app's or the old web app's, and adds its sightings (#158).
    private func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let sightings = try WebImport.read(Data(contentsOf: url))
            let r = try SightingStore(context: context).importWebSightings(sightings, names: try? WebImport.Names.bundled())
            note = "Added \(r.added) sighting\(r.added == 1 ? "" : "s")"
                + (r.skipped > 0 ? "; \(r.skipped) already here" : "") + " from “\(url.lastPathComponent)”."
        } catch {
            note = error.localizedDescription
        }
        refresh()
    }

    private func export(csv: Bool) {
        do {
            let rows = try context.fetch(FetchDescriptor<SightingRecord>(sortBy: [SortDescriptor(\.firstTime)])).map { WebExport.Row($0) }
            let url = URL.temporaryDirectory.appendingPathComponent(WebExport.fileName(ext: csv ? "csv" : "geojson"))
            try (csv ? Data(WebExport.csv(rows).utf8) : WebExport.geoJSON(rows)).write(to: url)
            share = ShareFile(url: url)
            note = nil
        } catch {
            note = "Couldn’t make the file (\(error.localizedDescription))."
        }
    }

    private func deleteAll() {
        do {
            try SightingStore(context: context).deleteAll()
            ListenLog.shared.deleteAll()
            note = "All birds and recordings deleted."
        } catch {
            note = "Couldn’t delete (\(error.localizedDescription))."
        }
        refresh()
    }
}

/// A page under Settings: the card rows on the page colour, with its name on top.
struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }

    var body: some View {
        List { Group { content }.cardRows() }
            .themedList()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// A file to hand to the share sheet (Save to Files, AirDrop, Mail…).
struct ShareFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
