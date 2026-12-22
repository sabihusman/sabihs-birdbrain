import Foundation
import QuartzCore
import Testing
@testable import Birdbrain

/// The live spectrogram's own clock (#191): it runs at real speed between the microphone's deliveries, stays about two
/// deliveries behind the newest sound, never passes it, and starts again after a reset.
struct SmoothSpectrogramTests {
    @Test @MainActor func theClockGlidesAndNeverPassesTheSound() {
        let v = LiveVisuals()
        let chunk = [Float](repeating: 0.01, count: 4_800) // 0.1 s at 48 kHz
        for _ in 0..<10 { v.push(chunk) }
        let t0 = CACurrentMediaTime()
        let first = v.displayNow(at: t0)
        #expect(first <= v.nowSec && first > v.nowSec - 1)
        // Between deliveries it keeps moving at about real speed: 16 ms later, about 16 ms on.
        var last = first
        for i in 1...5 {
            let now = v.displayNow(at: t0 + Double(i) * 0.016)
            #expect(now > last, "frame \(i) did not move")
            #expect(now - last < 0.03, "frame \(i) jumped")
            #expect(now <= v.nowSec)
            last = now
        }
        // With no sound for a long while it stops at the newest sound, never beyond.
        #expect(v.displayNow(at: t0 + 0.4) <= v.nowSec)
        v.reset()
        #expect(v.displayNow(at: t0 + 0.5) <= 0)
    }
}
