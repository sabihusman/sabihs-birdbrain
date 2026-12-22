import MetalKit
import SwiftUI
import UIKit

/// The 3D view (DECISIONS.md #165): Sabih's layout B, part of the visuals under "How BirdNET decides", right under the
/// confidence timeline; labels with each bird's name and confidence. Drag sideways to turn it, up and down to tilt.
struct BirdField3DView: UIViewRepresentable {
    let visuals: LiveVisuals

    func makeCoordinator() -> Coordinator { Coordinator(visuals: visuals) }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.renderer?.device)
        view.colorPixelFormat = Renderer3D.pixelFormat
        view.sampleCount = Renderer3D.sampleCount
        // A Metal view draws at 1 pixel per point unless told: use the screen's full density (3× on the iPhone 17 Pro).
        view.contentScaleFactor = context.environment.displayScale
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = 60
        view.delegate = context.coordinator
        view.isAccessibilityElement = true
        view.accessibilityLabel = "3D view of the live sound and BirdNET's top birds"
        view.addGestureRecognizer(UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:))))
        context.coordinator.view = view
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}

    static func dismantleUIView(_ uiView: MTKView, coordinator: Coordinator) {
        uiView.isPaused = true
        uiView.delegate = nil
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        let visuals: LiveVisuals
        let renderer = Renderer3D()
        weak var view: MTKView?
        private var start = CACurrentMediaTime()
        private var last = CACurrentMediaTime()
        private var energies = [Float](repeating: 0, count: Scene3D.bands)
        private var shown: [String: Float] = [:]
        private var yaw: Float = 0, pitch: Float = 0
        private var labels: [String: UILabel] = [:]

        init(visuals: LiveVisuals) { self.visuals = visuals }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            let d = g.translation(in: g.view)
            yaw += Float(d.x) * 0.01
            pitch = max(-0.3, min(0.9, pitch - Float(d.y) * 0.005))
            g.setTranslation(.zero, in: g.view)
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let renderer, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable else { return }
            let now = CACurrentMediaTime()
            let dt = Float(min(0.1, now - last))
            last = now
            let time = Float(now - start)

            // The spectrum, following the sound closely: each note of a call flicks the points and lines (#170).
            let target = Scene3D.bandEnergies(columnDb: visuals.latestColumnDb, topDb: visuals.spectrumTopDb)
            for i in 0..<energies.count { energies[i] = Scene3D.respond(energies[i], to: Scene3D.punch(target[i]), dt: dt) }

            // The birds: the newest window's top candidates, confidences gliding between windows.
            let latest = (visuals.points.last?.probs ?? [:]).filter { $0.key.isBird }.sorted { $0.value > $1.value }.prefix(Scene3D.maxBirds)
            var birds: [Scene3D.Bird] = []
            var keep = Set<String>()
            for (sp, conf) in latest where conf >= 0.03 || (shown[sp.scientific] ?? 0) > 0.03 {
                let c = Scene3D.ease(shown[sp.scientific] ?? 0, toward: conf, dt: dt)
                shown[sp.scientific] = c
                keep.insert(sp.scientific)
                let col = sp.color
                birds.append(.init(name: sp.common, scientific: sp.scientific, confidence: c,
                                   rgb: SIMD3(Float(col.red) / 255, Float(col.green) / 255, Float(col.blue) / 255)))
            }
            shown = shown.filter { keep.contains($0.key) }

            let frame = Scene3D.build(energies: energies, birds: birds, time: time)
            let size = view.drawableSize
            let vp = Scene3D.viewProjection(aspect: Float(size.width / max(1, size.height)), time: time, yaw: yaw, pitch: pitch)
            renderer.draw(frame, viewProjection: vp, time: time, size: SIMD2(Float(size.width), Float(size.height)),
                          scale: Float(view.contentScaleFactor), pass: pass, drawable: drawable)
            placeLabels(frame.anchors, vp: vp, in: view)
        }

        /// "Redpoll 0.93" above each box, in the bird's colour, following it as the camera moves.
        private func placeLabels(_ anchors: [Scene3D.Anchor], vp: simd_float4x4, in view: MTKView) {
            var used = Set<String>()
            var wanted: [(UILabel, CGPoint)] = []
            for a in anchors {
                used.insert(a.name)
                let label = labels[a.name] ?? {
                    let l = UILabel()
                    l.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
                    view.addSubview(l)
                    labels[a.name] = l
                    return l
                }()
                label.text = "\(a.name) \(String(format: "%.2f", a.confidence))"
                label.textColor = UIColor(red: CGFloat(a.rgb.x), green: CGFloat(a.rgb.y), blue: CGFloat(a.rgb.z), alpha: 1)
                label.sizeToFit()
                if let p = Scene3D.project(a.position, vp) {
                    label.isHidden = false
                    wanted.append((label, CGPoint(x: CGFloat(p.x) * view.bounds.width, y: CGFloat(p.y) * view.bounds.height - 10)))
                } else {
                    label.isHidden = true
                }
            }
            // No label on top of another (birds come most confident first).
            let inside = wanted.map { (Scene3D.keepInside($0.1, size: $0.0.bounds.size, view: view.bounds.size), $0.0.bounds.size) }
            for ((label, _), c) in zip(wanted, Scene3D.unclutter(inside)) { label.center = c }
            for (name, l) in labels where !used.contains(name) {
                l.removeFromSuperview()
                labels[name] = nil
            }
        }
    }
}
