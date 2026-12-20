import SwiftUI

/// Settings (DECISIONS.md #153, #156): what happens when a bird is found, and the theme.
struct SettingsView: View {
    @Bindable var settings: AppSettings = .shared
    var alerter: BirdAlerter = .shared
    @AppStorage(ThemeChoice.key) private var storedTheme = ""
    @Environment(\.palette) private var palette

    var body: some View {
        NavigationStack {
            Form {
                PageTitle("Settings").listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 0, trailing: 4))
                Group {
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
        }
    }
}
