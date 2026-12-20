import Foundation
import Observation

/// The app's settings, kept on the phone in UserDefaults (DECISIONS.md #153).
@Observable
final class AppSettings {
    static let shared = AppSettings()

    private let defaults: UserDefaults

    /// Vibrate when a bird is found (on by default).
    var vibrateOnBird: Bool {
        didSet { defaults.set(vibrateOnBird, forKey: Keys.vibrate) }
    }

    /// Play a short sound when a bird is found (on by default; the silent switch mutes it).
    var soundOnBird: Bool {
        didSet { defaults.set(soundOnBird, forKey: Keys.sound) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        vibrateOnBird = defaults.object(forKey: Keys.vibrate) as? Bool ?? true
        soundOnBird = defaults.object(forKey: Keys.sound) as? Bool ?? true
    }

    private enum Keys {
        static let vibrate = "birdbrain.alert.vibrate"
        static let sound = "birdbrain.alert.sound"
    }
}
