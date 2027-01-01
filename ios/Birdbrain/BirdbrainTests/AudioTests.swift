import AVFoundation
import Foundation
import Testing
@testable import Birdbrain

/// Windowing as in the web app (tests/resample-windowing.test.ts, `hopFor` in src/audio/engine.ts).
struct WindowerTests {
    @Test func overlappingWindowsOfTheRightSizeAndOffsets() {
        var w = Windower(windowSamples: 10, hopSamples: 4)!
        var out: [Windower.Window] = []
        for i in stride(from: 0, to: 30, by: 7) {
            out += w.push((0..<7).map { Float(i + $0) })
        }
        // 35 samples pushed: windows start at 0, 4, 8, 12, 16, 20 (20+10 = 30 <= 35), 24 (34 <= 35)
        #expect(out.map(\.offsetSamples) == [0, 4, 8, 12, 16, 20, 24])
        for o in out {
            #expect(o.samples == (0..<10).map { Float(o.offsetSamples + $0) })
        }
    }

    @Test func rejectsAnInvalidHop() {
        #expect(Windower(windowSamples: 10, hopSamples: 0) == nil)
        #expect(Windower(windowSamples: 10, hopSamples: 11) == nil)
    }

    @Test func oneChunkCanFinishSeveralWindows() {
        var w = Windower(windowSamples: 4, hopSamples: 2)!
        let out = w.push((0..<10).map(Float.init))
        #expect(out.map(\.offsetSamples) == [0, 2, 4, 6])
        #expect(out.last?.samples == [6, 7, 8, 9])
    }

    @Test func resetStartsAgainFromZero() {
        var w = Windower(windowSamples: 4, hopSamples: 2)!
        _ = w.push([Float](repeating: 1, count: 6))
        w.reset()
        #expect(w.push([Float](repeating: 2, count: 4)).map(\.offsetSamples) == [0])
    }

    @Test func hopMatchesTheWebApp() {
        #expect(BirdNETAudio.windowSamples == 144_000)
        #expect(BirdNETAudio.hopSamples(overlapSeconds: BirdNETAudio.defaultOverlapSeconds) == 72_000)
        #expect(BirdNETAudio.hopSamples(overlapSeconds: 0) == 144_000)
        #expect(BirdNETAudio.hopSamples(overlapSeconds: 2.5) == 24_000)
        #expect(BirdNETAudio.hopSamples(overlapSeconds: 9) == 24_000)
        #expect(BirdNETAudio.hopSamples(overlapSeconds: -1) == 144_000)
    }
}

/// The microphone's buffers to mono 48 kHz (the web app's StreamingResampler does the same job).
struct MonoResamplerTests {
    /// One second of a 1 kHz tone at `rate`, in `channels` channels, fed in 4,096-frame buffers as a tap would.
    private func resampledTone(rate: Double, channels: AVAudioChannelCount) -> [Float] {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
        let resampler = MonoResampler(inputFormat: format)!
        var out: [Float] = []
        let total = Int(rate)
        var start = 0
        while start < total {
            let n = min(4096, total - start)
            let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
            buf.frameLength = AVAudioFrameCount(n)
            for ch in 0..<Int(channels) {
                for k in 0..<n {
                    buf.floatChannelData![ch][k] = Float(sin(2 * Double.pi * 1000 * Double(start + k) / rate)) * 0.5
                }
            }
            out += resampler.convert(buf)
            start += n
        }
        return out
    }

    private func zeroCrossings(_ x: ArraySlice<Float>) -> Int {
        zip(x, x.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
    }

    @Test(arguments: [44_100.0, 48_000.0, 16_000.0])
    func keepsLengthAndPitch(rate: Double) {
        let y = resampledTone(rate: rate, channels: 1)
        // The converter holds back a few samples of delay; a second in gives about a second out.
        #expect(abs(y.count - 48_000) < 200, "got \(y.count) samples")
        // Count over 0.5 s away from the start: a 1 kHz tone crosses zero 2,000 times a second.
        let crossings = zeroCrossings(y[4_800..<28_800])
        #expect(abs(crossings - 1_000) <= 4, "got \(crossings) crossings in 0.5 s")
    }

    @Test func stereoBecomesOneChannelAtTheSameLevel() {
        let y = resampledTone(rate: 48_000, channels: 2)
        let peak = y[4_800...].map(abs).max() ?? 0
        #expect(abs(peak - 0.5) < 0.05, "peak \(peak)")
    }
}

/// An alarm or a call takes the microphone (#224): the listen waits and tries again, it does not end.
struct MicrophoneRetryTests {
    @Test func triesSoonThenLessOften() {
        #expect((1...7).map(MicrophoneCapture.retryDelay) == [1, 2, 4, 8, 16, 30, 30])
    }

    @Test func saysWhatHasTheMicrophone() {
        // The code iOS gave a background app after an alarm: "!int".
        let refused = NSError(domain: NSOSStatusErrorDomain, code: 560_557_684)
        #expect(refused.code == AVAudioSession.ErrorCode.cannotInterruptOthers.rawValue)
        #expect(MicrophoneCapture.busyWords(refused)?.contains("alarm") == true)
        #expect(MicrophoneCapture.busyWords(MicrophoneCapture.CaptureError.noMicrophone) == nil)
    }
}

/// Saved sounds are played louder, and never changed on disk (DECISIONS.md #241).
struct LoudnessTests {
    private func tone(_ amplitude: Float, hz: Double = 2000, seconds: Double = 1) -> [Float] {
        (0..<Int(seconds * 48_000)).map { amplitude * Float(sin(2 * .pi * hz * Double($0) / 48_000)) }
    }
    private func peak(_ x: [Float]) -> Float { x.reduce(0) { max($0, abs($1)) } }

    @Test func aFaintBirdPlaysLoudAndALoudOneStays() {
        #expect(peak(Loudness.louder(tone(0.005))) > 0.15) // -46 dBFS: hardly heard before
        #expect(abs(peak(Array(Loudness.louder(tone(0.4))[24_000...])) - 0.4) < 0.02) // past the low-cut's first moment
        #expect(peak(Loudness.louder(tone(0.00001))) < 0.001) // silence is not blown up to full hiss
        #expect(Loudness.louder([Float](repeating: 0, count: 4800)).allSatisfy { $0 == 0 })
        #expect(Loudness.louder([]).isEmpty)
    }

    @Test func aClickDoesNotKeepTheBirdQuiet() {
        var x = tone(0.005)
        for i in 1000..<1010 { x[i] = 0.5 }
        let y = Loudness.louder(x)
        #expect(peak(Array(y[24_000...])) > 0.05)
        #expect(peak(y) <= 1)
    }

    @Test func rumbleGoes() {
        let y = Loudness.louder(tone(0.005, hz: 30))
        #expect(peak(Array(y[24_000...])) < peak(Loudness.louder(tone(0.005))))
        #expect(Loudness.gain(for: tone(0.005)) < Loudness.most)
    }

    @Test func theFileIsNotTouched() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let data = WAV.encode(mono: tone(0.005), sampleRate: 48_000)
        try data.write(to: url)
        #expect(try Loudness.wav(url).count == data.count)
        #expect(try Data(contentsOf: url) == data)
    }
}
