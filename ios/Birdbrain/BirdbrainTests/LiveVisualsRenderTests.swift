import Foundation
import SwiftUI
import Testing
@testable import Birdbrain

/// The live views drawn from the sample clip (no microphone): a picture for checking by eye, and the state it leaves.
@MainActor
struct LiveVisualsRenderTests {
    @Test func drawsFromTheSampleClip() throws {
        let clip = try BirdNETClassifierTests().sampleWindow()
        let visuals = LiveVisuals()
        // 9 s of sound: the clip three times, in tap-sized chunks.
        for _ in 0..<3 { for start in stride(from: 0, to: clip.count, by: 4096) { visuals.push(Array(clip[start..<min(clip.count, start + 4096)])) } }
        let redpoll = Species(index: 1, scientific: "Acanthis flammea", common: "Redpoll", isBird: true)
        let sparrow = Species(index: 2, scientific: "Spizella pallida", common: "Clay-colored Sparrow", isBird: true)
        for (i, c) in [0.2, 0.7, 0.93, 0.88, 0.4].enumerated() {
            let ranked = [Detection(species: redpoll, confidence: Float(c), inRange: true), Detection(species: sparrow, confidence: Float(c / 4), inRange: true)]
            visuals.addResult(startSec: Double(i) * 1.5, ranked: ranked, found: c >= 0.6 ? [ranked[0]] : [])
        }
        #expect(abs(visuals.nowSec - 9) < 0.03)
        #expect(visuals.marks.count == 3 && visuals.points.count == 5 && visuals.latestColumnDb.count == 256)
        #expect(visuals.tracked(threshold: 0.6).map(\.common) == ["Redpoll", "Clay-colored Sparrow"])
        #expect(visuals.waveGain == 1) // the clip is near full scale (peak 0.9998): no extra gain
        let renderer = ImageRenderer(content: LiveVisualsView(visuals: visuals, threshold: 0.6)
            .environment(\.palette, .dark).frame(width: 370).padding().background(Palette.dark.card))
        renderer.scale = 3
        let image = try #require(renderer.uiImage)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], let png = image.pngData() {
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("live-visuals.png"))
        }
    }
}
