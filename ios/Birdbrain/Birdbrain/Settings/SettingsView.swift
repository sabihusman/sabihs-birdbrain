import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Settings (DECISIONS.md #153, #156, #172): the Listen layout, what happens when a bird is found, and the theme.
struct SettingsView: View {
    @Bindable var settings: AppSettings = .shared
    var alerter: BirdAlerter = .shared
    @AppStorage(ThemeChoice.key) private var storedTheme = ""
    @Environment(\.palette) private var palette
    @Environment(\.modelContext) private var context
    @State private var picking = false
    @State private var importResult: String?
    @State private var signingIn = false
    /// Listen, so the bird model cannot change under it while it listens.
    var listen: ListenModel?
    @State private var totals = SightingStore.Totals()
    @State private var share: ShareFile?
    @State private var confirmDeleteAll = false
    @State private var dataNote: String?

    /// Reads a web app export and adds its sightings (#158).
    private func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let sightings = try WebImport.read(Data(contentsOf: url))
            let r = try SightingStore(context: context).importWebSightings(sightings, names: try? WebImport.Names.bundled())
            importResult = "Added \(r.added) sighting\(r.added == 1 ? "" : "s")"
                + (r.skipped > 0 ? "; \(r.skipped) already here" : "") + " from “\(url.lastPathComponent)”."
        } catch {
            importResult = error.localizedDescription
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                PageTitle("Settings").listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 0, trailing: 4))
                Group {
                    AccountSection(account: .shared, signingIn: $signingIn)
                    // What's new (#183): the dot shows until the page is opened.
                    Section {
                        NavigationLink { WhatsNewPage() } label: {
                            HStack {
                                Text("What’s new")
                                if WhatsNew.hasDot(WhatsNewService.shared.state, now: .now) {
                                    Circle().fill(palette.accent).frame(width: 8, height: 8).accessibilityLabel("Something new")
                                }
                            }
                        }
                    }
                    Section {
                        let approved = ListenLayout.memberAccess(.shared)
                        Picker("Layout", selection: Binding(get: { ListenLayout.effective(settings.listenLayout, approved: approved) },
                                                             set: { settings.listenLayout = $0 })) {
                            ForEach(ListenLayout.offered(approved: approved)) { option in
                                Label { Text(option.name) } icon: { LayoutArt(layout: option, width: 16) }.tag(option)
                            }
                        }
                    } header: {
                        Text("Listen layout")
                    } footer: {
                        Text(ListenLayout.memberAccess(.shared) ? ListenLayout.sheetIntro
                             : ListenLayout.sheetIntro + " Members can also pick BirdAmp, a Winamp-style player.")
                    }
                    detection
                    Section {
                        Toggle("Vibrate", isOn: $settings.vibrateOnBird)
                        Toggle("Play a sound", isOn: $settings.soundOnBird)
                        Button("Try it") { alerter.preview() }
                            .disabled(!settings.vibrateOnBird && !settings.soundOnBird)
                    } header: {
                        Text("When a bird is found")
                    } footer: {
                        Text("Once when a bird is first heard, and again after 30 seconds without it. The silent switch "
                             + "mutes the sound; the microphone hears it too, so it is kept short and quiet.")
                    }
                    microphone
                    Section {
                        Toggle("Auto-save detections (3 s each)", isOn: $settings.autoSaveClips)
                    } header: {
                        Text("Recording")
                    } footer: {
                        Text("Saves a found bird’s 3 s to Recordings when it is at or above your confidence threshold; a bird gets "
                             + "a new clip only when more confident than its last one this session.")
                    }
                    storageAndExport
                    Section {
                        Button("Import sightings from the web app") { picking = true }
                        if let importResult { Text(importResult).font(.footnote).foregroundStyle(palette.text) }
                    } header: {
                        Text("From the web app")
                    } footer: {
                        Text("In the web app: Settings › Export › “Export CSV” (all sightings) or “Export GeoJSON” (those with a "
                             + "place). Save the file to Files, then choose it here. Importing the same file again adds nothing twice. "
                             + "The sounds stay in the browser.")
                    }
                    Section {
                        LabeledContent("Theme", value: storedTheme.isEmpty ? "Follows the phone" : storedTheme == "dark" ? "Dark" : "Light")
                        if !storedTheme.isEmpty {
                            Button("Follow the phone’s setting again") { storedTheme = "" }
                        }
                    } header: {
                        Text("Light and dark")
                    } footer: {
                        Text("Tap or slide the eclipse switch at the top of any screen. Until you choose, the app follows the "
                             + "phone’s light or dark setting.")
                    }
                    about
                }
                .cardRows()
            }
            .themedList()
            .tint(palette.accent)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $signingIn) { SignInSheet(account: .shared) }
            .sheet(item: $share) { ShareSheet(items: [$0.url]).ignoresSafeArea() }
            .confirmationDialog("Delete all recordings and detections?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Delete everything", role: .destructive) { deleteAll() }
            } message: {
                Text("\(totals.sightings) sightings, \(totals.windows) windows and \(totals.recordings) recordings will be deleted from "
                     + "this phone. This can’t be undone.")
            }
            .task { refreshTotals() }
            .fileImporter(isPresented: $picking,
                          allowedContentTypes: [.commaSeparatedText, .json, UTType(filenameExtension: "geojson") ?? .json, .plainText]) { result in
                if case .success(let url) = result { importFile(url) }
            }
        }
    }

    // MARK: Detection, microphone, data (#177)

    private var detection: some View {
        Section {
            Picker("Bird model", selection: Binding(get: { settings.birdModel }, set: { pick in
                settings.birdModel = pick
                BirdModelHost.shared.use(pick)
                Task { _ = try? await BirdModelHost.shared.load() }
            })) {
                ForEach(BirdModelChoice.allCases) { Text($0.name).tag($0) }
            }
            .disabled(listen?.isActive == true || listen?.state == .paused)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Confidence threshold")
                    Spacer()
                    Text("\(Int((settings.threshold * 100).rounded()))%").monospacedDigit().foregroundStyle(palette.muted)
                }
                Slider(value: Binding(get: { Double(settings.threshold) }, set: { settings.threshold = Float($0) }),
                       in: 0.05...0.95, step: 0.05)
                    .accessibilityLabel("Confidence threshold")
                    .accessibilityValue("\(Int((settings.threshold * 100).rounded())) percent")
                Text("Lower: more birds, more mistakes. Lower catches faint or distant birds but adds false IDs.")
                    .font(.footnote).foregroundStyle(palette.muted)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Window overlap")
                    Spacer()
                    Text(String(format: "%.1f s", settings.overlapSeconds)).monospacedDigit().foregroundStyle(palette.muted)
                }
                Slider(value: $settings.overlapSeconds, in: 0...2.5, step: 0.5)
                    .accessibilityLabel("Window overlap")
                Text("A new 3 s window every \(String(format: "%.1f", 3 - settings.overlapSeconds)) s. More overlap catches short calls "
                     + "better and works the phone harder. Takes effect at the next Start.")
                    .font(.footnote).foregroundStyle(palette.muted)
            }
            Toggle("Show non-bird classes", isOn: $settings.includeNonBird)
            VStack(alignment: .leading, spacing: 4) {
                Picker("“Why this ID” detail", selection: $settings.whyGrid) {
                    ForEach(Occlusion.Grid.allCases) { Text($0.label).tag($0) }
                }
                Text("On a recording's page, Why this ID re-runs the model once per part of the window. Finer uses more battery.")
                    .font(.footnote).foregroundStyle(palette.muted)
            }
        } header: {
            Text("Detection")
        } footer: {
            Text(settings.birdModel.summary + ". "
                 + (listen?.isActive == true || listen?.state == .paused ? "Stop listening to change the model. " : "")
                 + "Non-bird classes: dog, engine, siren, human voice and similar.")
        }
    }

    private var microphone: some View {
        Section {
            Toggle("Low-cut filter (150 Hz)", isOn: $settings.lowCut)
            LabeledContent("Voice processing", value: "Off")
        } header: {
            Text("Microphone")
        } footer: {
            Text("The low-cut takes out wind and handling rumble before the model hears it; saved sound stays unfiltered. "
                 + "The app records in iOS’s measurement mode, so no speech processing (echo, noise, gain) touches the sound. "
                 + "Changes take effect at the next Start.")
        }
    }

    private var storageAndExport: some View {
        Section {
            LabeledContent("On this phone",
                           value: "\(totals.sightings) sightings · \(totals.windows) windows · \(totals.recordings) recordings")
            LabeledContent("Recordings take", value: ByteCountFormatter.string(fromByteCount: Int64(totals.bytes), countStyle: .file))
            Button("Export CSV") { export(csv: true) }
            Button("Export GeoJSON") { export(csv: false) }
            Button("Delete all recordings and detections", role: .destructive) { confirmDeleteAll = true }
                .disabled(totals.sightings + totals.windows + totals.recordings == 0)
            if let dataNote { Text(dataNote).font(.footnote).foregroundStyle(palette.text) }
        } header: {
            Text("Storage and export")
        } footer: {
            Text("Export: one row per sighting (times, species, peak confidence, windows, position, recording), the same files "
                 + "as the web app’s, so either app can import them. GeoJSON has only the sightings with a place.")
        }
    }

    private var about: some View {
        Section {
            NavigationLink { HelpView() } label: { Text("How it works") }
            LabeledContent("Bird identification", value: BirdModelHost.shared.name ?? settings.birdModel.name)
            Link("BirdNET (Cornell Lab of Ornithology)", destination: URL(string: "https://birdnet.cornell.edu/")!)
        } header: {
            Text("About and privacy")
        } footer: {
            Text("Sabih’s Birdbrain · BirdNET+ V3.0 (Apache 2.0) and V2.4 (CC BY-NC-SA 4.0). Audio never leaves this phone. "
                 + "The iPhone app sends no usage counts. Only what you choose goes to the server: your account, your bird "
                 + "list if you share it, your questions to Ask, and a bird’s name with your rough position when you check eBird.")
        }
    }

    private func refreshTotals() {
        totals = (try? SightingStore(context: context).totals()) ?? .init()
    }

    private func export(csv: Bool) {
        do {
            let fetch = FetchDescriptor<SightingRecord>(sortBy: [SortDescriptor(\.firstTime)])
            let rows = try context.fetch(fetch).map { WebExport.Row($0) }
            let name = WebExport.fileName(ext: csv ? "csv" : "geojson")
            let url = URL.temporaryDirectory.appendingPathComponent(name)
            try (csv ? Data(WebExport.csv(rows).utf8) : WebExport.geoJSON(rows)).write(to: url)
            share = ShareFile(url: url)
            dataNote = nil
        } catch {
            dataNote = "Couldn’t make the file (\(error.localizedDescription))."
        }
    }

    private func deleteAll() {
        do {
            try SightingStore(context: context).deleteAll()
            ListenLog.shared.deleteAll()
            dataNote = "All recordings and detections deleted."
        } catch {
            dataNote = "Couldn’t delete (\(error.localizedDescription))."
        }
        refreshTotals()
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
