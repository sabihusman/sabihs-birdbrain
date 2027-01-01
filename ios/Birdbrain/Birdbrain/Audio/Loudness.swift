import AVFoundation
import Foundation

/// Saved sounds made loud enough to hear (DECISIONS.md #241). They are kept raw, and the iPhone's measurement mode adds no
/// gain, so a far bird sits near silence. Only what is played is changed: the file, its export and the analysis never are.
nonisolated enum Loudness {
    /// How strong the loudest twentieth of a second should play (mean size, full scale = 1; a click hardly moves a mean).
    static let target: Float = 0.11
    /// 36 dB: beyond it there is only hiss.
    static let most: Float = 63

    /// Without the rumble under birdsong, louder, and never past full scale: a click is rounded off, not the reason to stay quiet.
    static func louder(_ samples: [Float], rate: Int = BirdNETAudio.sampleRate) -> [Float] {
        var filter = LowCutFilter(sampleRate: Double(rate))
        var out = filter.process(samples)
        let gain = gain(for: out, rate: rate)
        for i in out.indices { out[i] = limited(out[i] * gain) }
        return out
    }

    static func gain(for samples: [Float], rate: Int = BirdNETAudio.sampleRate) -> Float {
        let size = max(1, rate / 20)
        var loudest: Float = 0
        var i = 0
        while i < samples.count {
            let end = min(samples.count, i + size)
            var sum: Float = 0
            for k in i..<end { sum += abs(samples[k]) }
            loudest = max(loudest, sum / Float(size))
            i = end
        }
        return loudest > 0 ? min(most, max(1, target / loudest)) : 1
    }

    private static func limited(_ x: Float) -> Float {
        let size = abs(x), knee: Float = 0.6
        guard size > knee else { return x }
        let out = knee + (1 - knee) * tanh((size - knee) / (1 - knee))
        return x < 0 ? -out : out
    }

    /// The sound in `url` ready to play.
    static func wav(_ url: URL) throws -> Data {
        WAV.encode(mono: louder(try FileImport.decode(url, maxSeconds: 3600).samples), sampleRate: BirdNETAudio.sampleRate)
    }
}
