import AVFoundation
import Foundation

/// Importing a sound file, as the web app's Recordings tab does (`src/audio/windowing.ts`, `import-cap.ts`,
/// `inference.worker.ts` `handleAnalyzeFile`; DECISIONS.md #18, #157): decoded on the phone to mono 48 kHz, cut to 60 s,
/// then analysed in 3 s windows every 1.5 s; a last piece of 1 s or more is padded with silence, a shorter one dropped.
nonisolated enum FileImport {
    static let maxSeconds = 60 // MAX_IMPORT_SECONDS
    static let minSegmentSamples = BirdNETAudio.sampleRate // MIN_SEGMENT_SAMPLES: 1 s

    struct WindowPlan: Equatable, Sendable {
        let offsetSamples: Int
        /// True when the window runs past the end and is padded with silence.
        let padded: Bool
    }

    enum ImportError: LocalizedError {
        case unreadable(String)
        case empty
        var errorDescription: String? {
            switch self {
            case .unreadable(let why): "This file could not be read as sound (\(why))."
            case .empty: "This file has no sound in it."
            }
        }
    }

    /// Windows over a finite signal (`planWindows`).
    static func planWindows(total: Int, window: Int = BirdNETAudio.windowSamples,
                            hop: Int = BirdNETAudio.hopSamples(overlapSeconds: BirdNETAudio.defaultOverlapSeconds),
                            minSamples: Int = minSegmentSamples) -> [WindowPlan] {
        var plan: [WindowPlan] = []
        guard total > 0 else { return plan }
        var offset = 0
        while offset < total {
            let remaining = total - offset
            if remaining >= window {
                plan.append(WindowPlan(offsetSamples: offset, padded: false))
            } else {
                if remaining >= minSamples && (plan.isEmpty || plan[plan.count - 1].offsetSamples + window < total) {
                    plan.append(WindowPlan(offsetSamples: offset, padded: true))
                }
                break
            }
            offset += hop
        }
        return plan
    }

    /// Exactly `window` samples from `offset`, padded with silence past the end (`extractWindow`).
    static func extractWindow(_ signal: [Float], offset: Int, window: Int = BirdNETAudio.windowSamples) -> [Float] {
        var out = [Float](repeating: 0, count: window)
        let end = min(signal.count, offset + window)
        if end > offset { out.replaceSubrange(0..<(end - offset), with: signal[offset..<end]) }
        return out
    }

    /// A file's sound as mono 48 kHz floats, at most `maxSeconds` long; `capped` says whether it was cut.
    static func decode(_ url: URL, maxSeconds: Int = maxSeconds) throws -> (samples: [Float], capped: Bool, originalSeconds: Double) {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw ImportError.unreadable(error.localizedDescription) }
        let format = file.processingFormat
        guard file.length > 0 else { throw ImportError.empty }
        guard let resampler = MonoResampler(inputFormat: format) else { throw ImportError.unreadable("unsupported format") }
        let originalSeconds = Double(file.length) / format.sampleRate
        let limit = maxSeconds * BirdNETAudio.sampleRate
        var out: [Float] = []
        out.reserveCapacity(min(limit, Int(originalSeconds * Double(BirdNETAudio.sampleRate)) + 1024))
        let chunk: AVAudioFrameCount = 16_384
        while file.framePosition < file.length && out.count < limit {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { break }
            do { try file.read(into: buffer, frameCount: chunk) } catch { throw ImportError.unreadable(error.localizedDescription) }
            if buffer.frameLength == 0 { break }
            out += resampler.convert(buffer)
        }
        if out.count < limit { out += resampler.finish() } // the converter's delay, at the end of the file
        let capped = out.count > limit || originalSeconds > Double(maxSeconds) + 0.01
        if out.count > limit { out.removeLast(out.count - limit) }
        guard !out.isEmpty else { throw ImportError.empty }
        return (out, capped, originalSeconds)
    }
}
