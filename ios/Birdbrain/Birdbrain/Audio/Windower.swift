import Foundation

/// Fixed-length analysis windows with overlap, fed from a stream of chunks: the web app's `Windower`
/// (`src/audio/windowing.ts`). Not thread-safe; `MicrophoneCapture` uses it from one queue.
nonisolated struct Windower {
    struct Window: Sendable {
        let samples: [Float]
        /// Where the window starts in the stream, in samples since the start.
        let offsetSamples: Int
    }

    let windowSamples: Int
    let hopSamples: Int
    private var buffer: [Float]
    private var filled = 0
    /// Samples the window start has moved on so far (for timestamps).
    private var consumed = 0

    /// `nil` unless 0 < hop ≤ window.
    init?(windowSamples: Int, hopSamples: Int) {
        guard hopSamples > 0, hopSamples <= windowSamples else { return nil }
        self.windowSamples = windowSamples
        self.hopSamples = hopSamples
        buffer = [Float](repeating: 0, count: windowSamples)
    }

    /// Adds a chunk; returns every complete window it finished, oldest first.
    mutating func push(_ chunk: UnsafeBufferPointer<Float>) -> [Window] {
        var out: [Window] = []
        var i = 0
        while i < chunk.count {
            let take = min(chunk.count - i, windowSamples - filled)
            buffer.withUnsafeMutableBufferPointer { dst in
                (dst.baseAddress! + filled).update(from: chunk.baseAddress! + i, count: take)
            }
            filled += take
            i += take
            if filled == windowSamples {
                out.append(Window(samples: buffer, offsetSamples: consumed))
                // Slide by the hop, keeping the tail for the overlap.
                let keep = windowSamples - hopSamples
                buffer.withUnsafeMutableBufferPointer { b in
                    let base = b.baseAddress!
                    _ = memmove(base, base + hopSamples, keep * MemoryLayout<Float>.stride)
                }
                filled = keep
                consumed += hopSamples
            }
        }
        return out
    }

    mutating func push(_ chunk: [Float]) -> [Window] {
        chunk.withUnsafeBufferPointer { push($0) }
    }

    mutating func reset() {
        filled = 0
        consumed = 0
    }
}
