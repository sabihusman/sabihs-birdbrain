import Foundation

/// The last few seconds of raw sound, addressed by sample number since capture started (the web app's `SampleRing`,
/// `src/audio/ring-buffer.ts`): what a species clip is cut from (#187).
nonisolated struct LiveRing {
    let capacity: Int
    private var buffer: [Float]
    /// Samples pushed since the last reset; the ring holds `start..<end`.
    private(set) var end = 0

    init(seconds: Int, sampleRate: Int = BirdNETAudio.sampleRate) {
        capacity = seconds * sampleRate
        buffer = [Float](repeating: 0, count: capacity)
    }

    var start: Int { max(0, end - capacity) }

    mutating func push(_ samples: [Float]) {
        // A chunk longer than the ring: its first samples still count, but only its last `capacity` are kept.
        let skip = max(0, samples.count - capacity)
        end += skip
        buffer.withUnsafeMutableBufferPointer { b in
            for x in samples.dropFirst(skip) {
                b[end % capacity] = x
                end += 1
            }
        }
    }

    /// `count` samples from sample number `from`, or nil when any of them is no longer (or not yet) in the ring.
    func slice(from: Int, count: Int) -> [Float]? {
        guard count > 0, from >= start, from + count <= end else { return nil }
        return (from..<(from + count)).map { buffer[$0 % capacity] }
    }

    mutating func reset() { end = 0 }
}
