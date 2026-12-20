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
                }
                .cardRows()
            }
            .themedList()
            .tint(palette.accent)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $signingIn) { SignInSheet(account: .shared) }
            .fileImporter(isPresented: $picking,
                          allowedContentTypes: [.commaSeparatedText, .json, UTType(filenameExtension: "geojson") ?? .json, .plainText]) { result in
                if case .success(let url) = result { importFile(url) }
            }
        }
    }
}
