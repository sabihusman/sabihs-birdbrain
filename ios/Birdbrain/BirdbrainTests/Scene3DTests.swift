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
        let f = Scene3D.build(energies: try sampleEnergies(), birds: birds, time: 3)
        #expect(f.anchors.map(\.name) == ["Redpoll", "Clay-colored Sparrow", "Hoary Redpoll"])
        #expect(f.points.count == 64 && f.lines.count.isMultiple(of: 2) && f.lines.count > 200)
        // A bird keeps its place (from its name), and a more confident one floats higher.
        let a = Scene3D.birdPosition(scientific: "Acanthis flammea", confidence: 0.9, time: 0)
        #expect(a == Scene3D.birdPosition(scientific: "Acanthis flammea", confidence: 0.9, time: 0))
        #expect(a.y > Scene3D.birdPosition(scientific: "Acanthis flammea", confidence: 0.2, time: 0).y)
        #expect(abs(Scene3D.ease(0, toward: 1, dt: 0.3) - 0.5) < 1e-6)
    }

    @Test func labelsLandOnScreen() throws {
        let f = Scene3D.build(energies: try sampleEnergies(), birds: birds, time: 3)
        let vp = Scene3D.viewProjection(aspect: 370 / 300, time: 3, yaw: 0, pitch: 0)
        for a in f.anchors {
            let p = try #require(Scene3D.project(a.position, vp))
            #expect((0...1).contains(p.x) && (0...1).contains(p.y), "\(a.name) at \(p)")
        }
    }

    @Test func labelsNeverOverlap() {
        let c = Scene3D.unclutter([(CGPoint(x: 100, y: 50), CGSize(width: 120, height: 14)), (CGPoint(x: 130, y: 52), CGSize(width: 120, height: 14))])
        let r0 = CGRect(x: c[0].x - 60, y: c[0].y - 7, width: 120, height: 14), r1 = CGRect(x: c[1].x - 60, y: c[1].y - 7, width: 120, height: 14)
        #expect(!r0.intersects(r1) && c[0] == CGPoint(x: 100, y: 50))
    }

    @Test func drawsOffscreen() throws {
        let renderer = try #require(Renderer3D())
        let f = Scene3D.build(energies: try sampleEnergies(), birds: birds, time: 3)
        let (w, h) = (1110, 900)
        let vp = Scene3D.viewProjection(aspect: Float(w) / Float(h), time: 3, yaw: 0, pitch: 0)
        let image = try #require(renderer.image(f, viewProjection: vp, width: w, height: h))
        // With the labels drawn as the view draws them, for checking by eye.
        let out = UIGraphicsImageRenderer(size: CGSize(width: w, height: h)).image { ctx in
            UIImage(cgImage: image).draw(at: .zero)
            let font = UIFont.monospacedDigitSystemFont(ofSize: 30, weight: .medium)
            let items = f.anchors.compactMap { a -> (Scene3D.Anchor, NSString, CGPoint, CGSize)? in
                guard let p = Scene3D.project(a.position + SIMD3(0, 0.05 + 0.13 * a.confidence, 0), vp) else { return nil }
                let text = "\(a.name) \(String(format: "%.2f", a.confidence))" as NSString
                return (a, text, CGPoint(x: CGFloat(p.x) * CGFloat(w), y: CGFloat(p.y) * CGFloat(h) - 30), text.size(withAttributes: [.font: font]))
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
