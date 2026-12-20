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

    /// How Listen is arranged (the web app's `listenLayout`; Focus on first run, #63). A BirdAmp choice is kept when
    /// signed out and shows as Focus until an approved member signs in (`ListenLayout.effective`).
    var listenLayout: ListenLayout {
        didSet { defaults.set(listenLayout.rawValue, forKey: Keys.layout) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        listenLayout = defaults.string(forKey: Keys.layout).flatMap(ListenLayout.init(rawValue:)) ?? .focus
        vibrateOnBird = defaults.object(forKey: Keys.vibrate) as? Bool ?? true
        soundOnBird = defaults.object(forKey: Keys.sound) as? Bool ?? true
    }

    private enum Keys {
        static let vibrate = "birdbrain.alert.vibrate"
        static let sound = "birdbrain.alert.sound"
        static let layout = "birdbrain.listen.layout"
    }
}
