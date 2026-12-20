import Foundation

/// 16-bit PCM WAV, as the web app's `encodeWav` (`src/audio/wav.ts`) writes it, so saved sounds are the same files.
nonisolated enum WAV {
    static func encode(mono samples: [Float], sampleRate: Int) -> Data {
        let dataBytes = samples.count * 2
        var d = Data(capacity: 44 + dataBytes)
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16)
        u16(1) // PCM
        u16(1) // mono
        u32(sampleRate)
        u32(sampleRate * 2) // bytes per second
        u16(2) // block align
        u16(16) // bits per sample
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        for x in samples {
            // clamp16: negative values scale by 0x8000, positive by 0x7FFF; then Math.round
            let s = Double(max(-1, min(1, x)))
            let v = (s < 0 ? s * 0x8000 : s * 0x7FFF)
            let rounded = Int16((v + 0.5).rounded(.down)) // Math.round: half up
            withUnsafeBytes(of: rounded.littleEndian) { d.append(contentsOf: $0) }
        }
        return d
    }
}
