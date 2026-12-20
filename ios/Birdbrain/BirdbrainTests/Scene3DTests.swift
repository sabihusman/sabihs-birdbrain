import Foundation
import simd
import Testing
import UIKit
@testable import Birdbrain

/// The 3D view's scene (DECISIONS.md #165): built from the sample clip's spectrum and three birds, drawn offscreen.
@MainActor
struct Scene3DTests {
    private func sampleEnergies() throws -> [Float] {
        let visuals = LiveVisuals()
        let clip = try BirdNETClassifierTests().sampleWindow()
        for start in stride(from: 0, to: 60_000, by: 4096) { visuals.push(Array(clip[start..<min(clip.count, start + 4096)])) }
        return Scene3D.bandEnergies(columnDb: visuals.latestColumnDb, topDb: visuals.spectrumTopDb)
    }

    private let birds: [Scene3D.Bird] = [("Redpoll", "Acanthis flammea", 0.93), ("Clay-colored Sparrow", "Spizella pallida", 0.36),
                                         ("Hoary Redpoll", "Acanthis hornemanni", 0.15)].map { n, s, c in
        let col = SpeciesColor(scientificName: s)
        return Scene3D.Bird(name: n, scientific: s, confidence: Float(c), rgb: SIMD3(Float(col.red) / 255, Float(col.green) / 255, Float(col.blue) / 255))
    }

    @Test func bandsFollowTheSpectrum() throws {
        let e = try sampleEnergies()
        #expect(e.count == 64 && e.allSatisfy { (0...1).contains($0) })
        #expect(e.max()! > 0.5) // the redpoll's calls are loud in the clip
        #expect(Scene3D.bandEnergies(columnDb: [], topDb: -70) == [Float](repeating: 0, count: 64))
    }

    @Test func sceneHasTheBirdsAndTheirLines() throws {
        let e = try sampleEnergies()
        let f = Scene3D.build(energies: e, birds: birds, time: 3)
        #expect(f.anchors.map(\.name) == ["Redpoll", "Clay-colored Sparrow", "Hoary Redpoll"])
        // Strips and lights are two triangles each: a light per band and one per bird.
        #expect(f.ribbons.count.isMultiple(of: 6) && f.sprites.count == (64 + 3) * 6)
        // Lines to the birds add to the web.
        #expect(f.ribbons.count > Scene3D.build(energies: e, birds: [], time: 3).ribbons.count + 3 * 12 * 6)
        // A bird keeps its place (from its name), and a more confident one floats higher.
        let a = Scene3D.birdPosition(scientific: "Acanthis flammea", confidence: 0.9, time: 0)
        #expect(a == Scene3D.birdPosition(scientific: "Acanthis flammea", confidence: 0.9, time: 0))
        #expect(a.y > Scene3D.birdPosition(scientific: "Acanthis flammea", confidence: 0.2, time: 0).y)
        // A louder band stands further out; low notes sit below high ones.
        let quiet = Scene3D.bandPosition(10, energy: 0, time: 0), loud = Scene3D.bandPosition(10, energy: 1, time: 0)
        #expect(simd_length(SIMD2(loud.x, loud.z)) > simd_length(SIMD2(quiet.x, quiet.z)) && quiet.y == loud.y)
        #expect(Scene3D.bandPosition(0, energy: 0, time: 0).y < Scene3D.bandPosition(63, energy: 0, time: 0).y)
    }

    /// Quick with the sound, and smooth (#170): a band is nearly up within three frames and takes longer to fall;
    /// confidences glide; the same result at 60 or 120 frames a second.
    @Test func motionIsQuickAndSmooth() {
        var up: Float = 0
        for _ in 0..<3 { up = Scene3D.respond(up, to: 1, dt: 1 / 60) }
        #expect(up > 0.85 && up < 1)
        var down: Float = 1
        for _ in 0..<3 { down = Scene3D.respond(down, to: 0, dt: 1 / 60) }
        #expect(down > 0.55 && down < 0.7)
        var fast: Float = 0
        for _ in 0..<6 { fast = Scene3D.respond(fast, to: 1, dt: 1 / 120) }
        #expect(abs(fast - up) < 1e-4)
        #expect(Scene3D.punch(0) == 0 && Scene3D.punch(1) == 1 && Scene3D.punch(0.3) < 0.3 && Scene3D.punch(0.8) > 0.8)
        #expect(abs(Scene3D.ease(0, toward: 1, dt: 0.175) - 0.5) < 1e-6)
    }

    /// Every bird's box stays in view from every side, on a wide view and a narrow one.
    @Test func birdsStayInView() {
        for aspect in [Float(341) / 320, 0.6] {
            for step in 0..<24 {
                let vp = Scene3D.viewProjection(aspect: aspect, time: 0, yaw: Float(step) / 24 * 2 * .pi, pitch: 0)
                for conf in [Float(0.05), 1] {
                    let at = Scene3D.birdPosition(scientific: "Acanthis flammea", confidence: conf, time: 0)
                    let r = Scene3D.boxHalf(conf)
                    for corner in [SIMD3<Float>(r, r, r), SIMD3(-r, -r, -r), SIMD3(-r, r, r), SIMD3(r, -r, -r)] {
                        let p = Scene3D.project(at + corner, vp)
                        #expect(p != nil && (0...1).contains(p!.x) && (0...1).contains(p!.y), "aspect \(aspect) step \(step) conf \(conf)")
                    }
                }
            }
        }
        let c = Scene3D.keepInside(CGPoint(x: 330, y: -5), size: CGSize(width: 100, height: 14), view: CGSize(width: 341, height: 320))
        #expect(c == CGPoint(x: 287, y: 11))
    }

    @Test func labelsNeverOverlap() {
        let c = Scene3D.unclutter([(CGPoint(x: 100, y: 50), CGSize(width: 120, height: 14)), (CGPoint(x: 130, y: 52), CGSize(width: 120, height: 14))])
        let r0 = CGRect(x: c[0].x - 60, y: c[0].y - 7, width: 120, height: 14), r1 = CGRect(x: c[1].x - 60, y: c[1].y - 7, width: 120, height: 14)
        #expect(!r0.intersects(r1) && c[0] == CGPoint(x: 100, y: 50))
    }

    @Test func drawsOffscreen() throws {
        let renderer = try #require(Renderer3D())
        let e = try sampleEnergies()
        let f = Scene3D.build(energies: e.map(Scene3D.punch), birds: birds, time: 7)
        let (w, h) = (1023, 960) // 341 × 320 points at 3×
        let vp = Scene3D.viewProjection(aspect: Float(w) / Float(h), time: 7, yaw: 0, pitch: 0)
        let image = try #require(renderer.image(f, viewProjection: vp, time: 7, width: w, height: h, scale: 3))
        // With the labels drawn as the view draws them, for checking by eye.
        let out = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { _ in
            UIImage(cgImage: image).draw(at: .zero)
            let font = UIFont.monospacedDigitSystemFont(ofSize: 33, weight: .medium)
            let items = f.anchors.compactMap { a -> (Scene3D.Anchor, NSString, CGPoint, CGSize)? in
                guard let p = Scene3D.project(a.position, vp) else { return nil }
                let text = "\(a.name) \(String(format: "%.2f", a.confidence))" as NSString
                let size = text.size(withAttributes: [.font: font])
                let at = Scene3D.keepInside(CGPoint(x: CGFloat(p.x) * CGFloat(w), y: CGFloat(p.y) * CGFloat(h) - 30), size: size,
                                            view: CGSize(width: w, height: h))
                return (a, text, at, size)
            }
            for ((a, text, _, size), c) in zip(items, Scene3D.unclutter(items.map { ($0.2, $0.3) })) {
                text.draw(at: CGPoint(x: c.x - size.width / 2, y: c.y - size.height / 2),
                          withAttributes: [.font: font, .foregroundColor: UIColor(red: CGFloat(a.rgb.x), green: CGFloat(a.rgb.y), blue: CGFloat(a.rgb.z), alpha: 1)])
            }
        }
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], let png = out.pngData() {
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("view3d.png"))
        }
    }
}
