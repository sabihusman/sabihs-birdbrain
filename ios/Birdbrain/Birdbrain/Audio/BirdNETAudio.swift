import Foundation

/// BirdNET V2.4's audio constants, as in the web app's `src/model/constants.ts` (DECISIONS.md #6, #148).
nonisolated enum BirdNETAudio {
    static let sampleRate = 48_000
    static let windowSeconds = 3
    static let windowSamples = sampleRate * windowSeconds // 144,000
    /// A new window every 1.5 s: half of each window is shared with the one before.
    static let defaultOverlapSeconds = 1.5

    /// Samples between window starts for an overlap: `AudioEngine.hopFor` in `src/audio/engine.ts`.
    /// Overlap is held to 0–2.5 s, so the hop is 0.5–3 s.
    static func hopSamples(overlapSeconds: Double) -> Int {
        let overlap = min(2.5, max(0, overlapSeconds))
        let hop = Int(((3 - overlap) * Double(sampleRate)).rounded())
        return max(sampleRate / 2, min(windowSamples, hop))
    }
}
