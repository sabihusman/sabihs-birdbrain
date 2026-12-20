import AudioToolbox
import Foundation

/// "A bird is found" (the web app's #134, iPhone side in DECISIONS.md #153): which birds count as found, as the web
/// app's `NewBirdTracker` (`src/app/bird-alert.ts`). A bird is found the first time it is heard in a listening session
/// and again after 30 s without it, so a bird singing steadily alerts once, not every window.
nonisolated struct NewBirdTracker {
    static let gap: TimeInterval = 30 // LUMP_GAP_SECONDS
    private var lastHeard: [String: Date] = [:]

    /// A new listening session: every bird is new again.
    mutating func reset() { lastHeard = [:] }

    /// The birds in this window that count as found now, in the order given; remembers all of them as heard.
    mutating func check(_ keys: [String], at time: Date) -> [String] {
        var found: [String] = []
        var seen = Set<String>()
        for key in keys where seen.insert(key).inserted {
            if let last = lastHeard[key], time.timeIntervalSince(last) <= Self.gap {
                // still the same sighting
            } else {
                found.append(key)
            }
            lastHeard[key] = time
        }
        return found
    }
}

/// Plays the alert: a vibration and a short chime, each with its own switch in Settings. Both are system sounds
/// (`MicrophoneCapture` allows them while recording, which iOS otherwise mutes); the chime follows the silent switch.
/// One alert per window, however many birds are new (as the web app).
final class BirdAlerter {
    static let shared = BirdAlerter(settings: .shared)
    private let settings: AppSettings
    private var chime: SystemSoundID?

    init(settings: AppSettings) {
        self.settings = settings
    }

    /// For a window with newly found birds.
    func birdFound() {
        if settings.vibrateOnBird { vibrate() }
        if settings.soundOnBird { playChime() }
    }

    /// "Try it" in Settings: whatever is switched on.
    func preview() { birdFound() }

    func vibrate() {
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
    }

    func playChime() {
        if chime == nil { chime = Self.makeChime() }
        if let chime { AudioServicesPlaySystemSound(chime) }
    }

    deinit {
        if let chime { AudioServicesDisposeSystemSoundID(chime) }
    }

    /// Two soft notes (E6 then A6, 90 ms each with gentle edges), quiet, written once as a WAV for the system sound.
    /// Short and quiet on purpose: the microphone hears it too.
    static func chimeSamples(sampleRate: Int = 44_100) -> [Float] {
        let notes: [Double] = [1318.51, 1760.0]
        let noteLength = Int(0.09 * Double(sampleRate))
        let fade = Int(0.012 * Double(sampleRate))
        var out: [Float] = []
        for f in notes {
            for i in 0..<noteLength {
                let edge = min(1, Double(min(i, noteLength - 1 - i)) / Double(fade))
                out.append(Float(0.25 * edge * sin(2 * Double.pi * f * Double(i) / Double(sampleRate))))
            }
        }
        return out
    }

    private static func makeChime() -> SystemSoundID? {
        let url = URL.cachesDirectory.appendingPathComponent("bird-found-chime.wav")
        do {
            try WAV.encode(mono: chimeSamples(), sampleRate: 44_100).write(to: url)
        } catch {
            return nil
        }
        var id: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == kAudioServicesNoError else { return nil }
        return id
    }
}
