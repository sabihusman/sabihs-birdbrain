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

    /// How Listen is arranged (the web app's `listenLayout`); the tree until another is picked (#223). A BirdAmp choice is
    /// kept when signed out and shows as the tree until an approved member signs in (`ListenLayout.effective`).
    var listenLayout: ListenLayout {
        didSet { defaults.set(listenLayout.rawValue, forKey: Keys.layout) }
    }

    // MARK: Detection, microphone, recording (the web app's Settings; DECISIONS.md #177)


    /// Confidence threshold, 5–95 % in steps of 5 (the web app's 60 % default).
    var threshold: Float {
        didSet {
            let clamped = Self.clampThreshold(threshold)
            if clamped != threshold { threshold = clamped; return }
            defaults.set(Double(threshold), forKey: Keys.threshold)
        }
    }

    /// Seconds two windows share, 0–2.5 in steps of 0.5 (1.5 s: a new window every 1.5 s).
    var overlapSeconds: Double {
        didSet {
            let clamped = min(2.5, max(0, (overlapSeconds * 2).rounded() / 2))
            if clamped != overlapSeconds { overlapSeconds = clamped; return }
            defaults.set(overlapSeconds, forKey: Keys.overlap)
        }
    }

    /// Show dogs, engines, voices and the like too (off by default).
    var includeNonBird: Bool {
        didSet { defaults.set(includeNonBird, forKey: Keys.nonBird) }
    }

    /// The 150 Hz low-cut before BirdNET hears the sound (on by default); saved sound is never filtered.
    var lowCut: Bool {
        didSet { defaults.set(lowCut, forKey: Keys.lowCut) }
    }

    /// Keep a found bird's 3 s window in Recordings (on by default).
    var autoSaveClips: Bool {
        didSet { defaults.set(autoSaveClips, forKey: Keys.autoSave) }
    }

    /// How finely "Why this ID" cuts a window (Medium, 49 passes, as the web app's default; #178).
    var whyGrid: Occlusion.Grid {
        didSet { defaults.set(whyGrid.rawValue, forKey: Keys.whyGrid) }
    }

    /// The web app's slider steps: 5 % to 95 % by 5.
    nonisolated static func clampThreshold(_ t: Float) -> Float {
        let stepped = (min(0.95, max(0.05, t)) * 20).rounded() / 20
        return stepped
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        threshold = Self.clampThreshold(Float(defaults.object(forKey: Keys.threshold) as? Double ?? Double(Detections.defaultThreshold)))
        overlapSeconds = min(2.5, max(0, defaults.object(forKey: Keys.overlap) as? Double ?? BirdNETAudio.defaultOverlapSeconds))
        includeNonBird = defaults.object(forKey: Keys.nonBird) as? Bool ?? false
        lowCut = defaults.object(forKey: Keys.lowCut) as? Bool ?? true
        autoSaveClips = defaults.object(forKey: Keys.autoSave) as? Bool ?? true
        whyGrid = defaults.string(forKey: Keys.whyGrid).flatMap(Occlusion.Grid.init(rawValue:)) ?? .medium
        listenLayout = defaults.string(forKey: Keys.layout).flatMap(ListenLayout.init(rawValue:)) ?? .standard
        vibrateOnBird = defaults.object(forKey: Keys.vibrate) as? Bool ?? true
        soundOnBird = defaults.object(forKey: Keys.sound) as? Bool ?? true
    }

    private enum Keys {
        static let vibrate = "birdbrain.alert.vibrate"
        static let sound = "birdbrain.alert.sound"
        static let layout = "birdbrain.listen.layout"
        static let threshold = "birdbrain.threshold"
        static let overlap = "birdbrain.overlap"
        static let nonBird = "birdbrain.nonBird"
        static let lowCut = "birdbrain.lowCut"
        static let autoSave = "birdbrain.autoSaveClips"
        static let whyGrid = "birdbrain.why.grid"
    }
}
