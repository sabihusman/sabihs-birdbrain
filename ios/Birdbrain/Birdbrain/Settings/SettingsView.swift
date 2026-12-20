import SwiftUI

/// Settings (DECISIONS.md #153). For now: what happens when a bird is found.
struct SettingsView: View {
    @Bindable var settings: AppSettings = .shared
    var alerter: BirdAlerter = .shared

    var body: some View {
        NavigationStack {
            Form {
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
            }
            .navigationTitle("Settings")
        }
    }
}
