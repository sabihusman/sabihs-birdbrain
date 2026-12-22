import AVFoundation

/// Turns the microphone's buffers (whatever rate and channel count the hardware gives) into mono 48 kHz floats,
/// one buffer at a time, keeping the converter's state between buffers so the stream has no seams.
nonisolated final class MonoResampler {
    static let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: Double(BirdNETAudio.sampleRate), channels: 1, interleaved: false)!

    let inputFormat: AVAudioFormat
    private let converter: AVAudioConverter

    init?(inputFormat: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: inputFormat, to: Self.outputFormat) else { return nil }
        converter.downmix = true // stereo inputs (some external mics) become one channel, not just the left one
        converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        self.inputFormat = inputFormat
        self.converter = converter
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let ratio = Self.outputFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 64
        guard buffer.frameLength > 0,
              let out = AVAudioPCMBuffer(pcmFormat: Self.outputFormat, frameCapacity: capacity) else { return [] }
        var given = false
        var error: NSError?
        // `.noDataNow` (not `.endOfStream`) keeps the stream open for the next buffer.
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if given {
                inputStatus.pointee = .noDataNow
                return nil
            }
            given = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, let data = out.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength)))
    }

    /// At the end of a finite stream (a file): what the converter still holds back (its filter's delay).
    func finish() -> [Float] {
        var out: [Float] = []
        while true {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: Self.outputFormat, frameCapacity: 4096) else { break }
            var error: NSError?
            let status = converter.convert(to: buffer, error: &error) { _, inputStatus in
                inputStatus.pointee = .endOfStream
                return nil
            }
            if let data = buffer.floatChannelData, buffer.frameLength > 0 {
                out += UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength))
            }
            if status != .haveData || buffer.frameLength == 0 { break }
        }
        return out
    }
}
