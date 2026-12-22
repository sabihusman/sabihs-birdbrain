import CoreGraphics
import Foundation
import simd

/// The 3D view's scene (DECISIONS.md #165; drawn with glowing strips since #169, in the first look again since #170),
/// built fresh every frame from live data: part truth, part art.
///
/// Truth: each box is one of BirdNET's top candidates in its own colour, sized and lit by its confidence (smoothed
/// between the 1.5 s windows), labelled with its name and confidence; every point is one band of the live spectrum
/// (64 bands, 0 Hz at the bottom to 15 kHz at the top), pushed outwards and brightened by its energy, following the
/// sound within a few hundredths of a second.
/// Art: where the bands sit (a golden-angle spiral), the web between them, the lines fanning from bands to birds
/// (brighter where a loud band meets a confident bird), the grid, the glow, and the slow drift of the camera.
nonisolated enum Scene3D {
    static let bands = 64
    static let maxBirds = 5

    /// One corner of a glowing strip (a line from `a` to `b`, `params` = side ±1, end 0/1, half-width in points, place
    /// along its strand for the running light or -1) or of a round sprite at `a` (`params` = corner x, y ±1, radius in
    /// points). The layout is the shader's.
    struct Vertex {
        var a: SIMD3<Float>
        var b: SIMD3<Float>
        var color: SIMD4<Float>
        var params: SIMD4<Float>
    }

    struct Bird: Equatable {
        let name: String
        let scientific: String
        let confidence: Float
        let rgb: SIMD3<Float>
    }

    struct Anchor: Equatable {
        let name: String
        let confidence: Float
        /// Where the label goes: just above the crystal.
        let position: SIMD3<Float>
        let rgb: SIMD3<Float>
    }

    struct Frame {
        var ribbons: [Vertex] = []
        var sprites: [Vertex] = []
        var anchors: [Anchor] = []
    }

    // MARK: Truth

    /// 256 spectrogram rows (row 0 the highest frequency, in dB) → 64 band energies 0…1, low frequencies first,
    /// against the same 60 dB window the spectrogram shows.
    static func bandEnergies(columnDb: [Float], topDb: Double) -> [Float] {
        guard columnDb.count >= bands else { return [Float](repeating: 0, count: bands) }
        let per = columnDb.count / bands
        return (0..<bands).map { b in
            let rows = columnDb.count - (b + 1) * per ..< columnDb.count - b * per
            let db = Double(columnDb[rows].max() ?? -200)
            return Float(max(0, min(1, (db - (topDb - 60)) / 60)))
        }
    }

    /// Smooths confidences towards each window's values, so boxes glide instead of jumping every 1.5 s.
    static func ease(_ current: Float, toward target: Float, dt: Float, seconds: Float = 0.35) -> Float {
        current + (target - current) * min(1, dt / seconds)
    }

    /// Makes calls stand out from the background: quiet bands sink, loud ones stay loud.
    static func punch(_ e: Float) -> Float { e * e * (3 - 2 * e) }

    /// A band following the sound: up within about 25 ms, down within about 110 ms: quick enough to flick with each
    /// note of a call, smooth enough not to flicker (the same at any frame rate).
    static func respond(_ current: Float, to target: Float, dt: Float) -> Float {
        let seconds: Float = target > current ? 0.025 : 0.11
        return current + (target - current) * (1 - exp(-dt / seconds))
    }

    // MARK: Shape

    /// Where band `i` sits: a spiral up the frequency axis, pushed out by its energy.
    static func bandPosition(_ i: Int, energy: Float, time: Float) -> SIMD3<Float> {
        let golden: Float = 2.399_963
        let t = Float(i) / Float(bands - 1)
        let angle = Float(i) * golden + time * 0.05
        let radius = 0.3 + 0.65 * energy + 0.08 * sin(Float(i) * 0.7 + time * 0.3)
        return SIMD3(radius * cos(angle), -1 + 2 * t, radius * sin(angle))
    }

    /// Where a bird's box sits: its own direction from a hash of its name, so it keeps its place, on a ring outside
    /// the cloud; more confident birds float higher.
    static func birdPosition(scientific: String, confidence: Float, time: Float) -> SIMD3<Float> {
        let angle = Float(SpeciesColor.hash(scientific) % 3600) / 3600 * 2 * .pi + time * 0.02
        let radius: Float = 1.5
        return SIMD3(radius * cos(angle), -0.4 + 1.2 * confidence, radius * sin(angle))
    }

    /// Half the side of a bird's box.
    static func boxHalf(_ confidence: Float) -> Float { 0.05 + 0.13 * confidence }

    // MARK: Drawing

    /// A glowing strip from `a` to `b`; `t0`/`t1` place its ends along a strand for the running light (-1: none).
    static func ribbon(_ out: inout [Vertex], _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c0: SIMD4<Float>, _ c1: SIMD4<Float>,
                       width: Float, t0: Float = -1, t1: Float = -1) {
        for (side, end) in [(-1, 0), (1, 0), (-1, 1), (1, 0), (1, 1), (-1, 1)] as [(Float, Float)] {
            out.append(Vertex(a: a, b: b, color: end == 0 ? c0 : c1, params: SIMD4(side, end, width, end == 0 ? t0 : t1)))
        }
    }

    /// A soft round light at `p`.
    static func sprite(_ out: inout [Vertex], _ p: SIMD3<Float>, _ color: SIMD4<Float>, radius: Float) {
        for (x, y) in [(-1, -1), (1, -1), (-1, 1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
            out.append(Vertex(a: p, b: p, color: color, params: SIMD4(x, y, radius, 0)))
        }
    }

    static func build(energies: [Float], birds: [Bird], time: Float) -> Frame {
        var f = Frame()
        // The faint 3D grid: a floor and a back wall.
        let g = SIMD4<Float>(1, 1, 1, 0.05)
        for k in -4...4 {
            let x = Float(k) * 0.5
            ribbon(&f.ribbons, [x, -1.2, -2], [x, -1.2, 2], g, g, width: 0.6)
            ribbon(&f.ribbons, [-2, -1.2, x], [2, -1.2, x], g, g, width: 0.6)
            ribbon(&f.ribbons, [x, -1.2, -2], [x, 1.6, -2], g, g, width: 0.6)
        }
        let positions = (0..<bands).map { bandPosition($0, energy: energies[$0], time: time) }
        for (i, p) in positions.enumerated() {
            let e = energies[i]
            // Loud bands glow warm, bright and large; quiet ones are faint and cool.
            sprite(&f.sprites, p, SIMD4(0.75 + 0.25 * e, 0.55 + 0.3 * e, 0.85, 0.25 + 0.75 * e), radius: 1.4 + 2.6 * e)
        }
        // The spectrum's own web: each band joined to its neighbour and to three fixed others, lit by their energy.
        for i in 0..<bands {
            for j in [i + 1, (i * 7 + 3) % bands, (i * 13 + 5) % bands, (i * 29 + 11) % bands] where j < bands && j != i {
                let e = min(energies[i], energies[j])
                let c = SIMD4<Float>(0.95, 0.3, 0.5, 0.05 + 0.5 * e)
                ribbon(&f.ribbons, positions[i], positions[j], c, c, width: 0.5 + 0.5 * e)
            }
        }
        for b in birds.prefix(maxBirds) {
            let at = birdPosition(scientific: b.scientific, confidence: b.confidence, time: time)
            let h = boxHalf(b.confidence)
            f.anchors.append(Anchor(name: b.name, confidence: b.confidence, position: at + SIMD3(0, h, 0), rgb: b.rgb))
            // Lines from every band with some energy to the bird: pink-red at the band end, the bird's colour at its end.
            for (i, p) in positions.enumerated() where energies[i] > 0.1 {
                let a = min(1, energies[i] * b.confidence * 1.6)
                ribbon(&f.ribbons, p, at, SIMD4(1, 0.2, 0.4, a * 0.8), SIMD4(b.rgb, a), width: 0.5 + 0.7 * a)
            }
            // The box: a wireframe cube sized by confidence, a small light at its heart.
            let c = SIMD4(b.rgb, 0.5 + 0.5 * b.confidence)
            let corners = (0..<8).map { k in at + SIMD3(k & 1 == 0 ? -h : h, k & 2 == 0 ? -h : h, k & 4 == 0 ? -h : h) }
            for (a, z) in [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)] {
                ribbon(&f.ribbons, corners[a], corners[z], c, c, width: 0.9)
            }
            sprite(&f.sprites, at, SIMD4(b.rgb, 0.4 + 0.5 * b.confidence), radius: 2 + 3 * b.confidence)
        }
        return f
    }

    // MARK: Camera

    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let y = 1 / tan(fovY / 2), x = y / aspect, z = far / (near - far)
        return simd_float4x4(columns: (SIMD4(x, 0, 0, 0), SIMD4(0, y, 0, 0), SIMD4(0, 0, z, -1), SIMD4(0, 0, z * near, 0)))
    }

    static func lookAt(eye: SIMD3<Float>, center: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
        let f = simd_normalize(center - eye), s = simd_normalize(simd_cross(f, up)), u = simd_cross(s, f)
        return simd_float4x4(columns: (SIMD4(s.x, u.x, -f.x, 0), SIMD4(s.y, u.y, -f.y, 0), SIMD4(s.z, u.z, -f.z, 0),
                                       SIMD4(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)))
    }

    /// The camera drifting round the scene (`yaw` adds the finger's turn), as one matrix: far enough back that every
    /// bird's box stays in view from every side (a narrow view moves it further back).
    static func viewProjection(aspect: Float, time: Float, yaw: Float, pitch: Float) -> simd_float4x4 {
        let angle = time * 0.12 + yaw
        let elevation = 0.35 + pitch
        let distance = 5.4 * max(1, 1 / aspect)
        let eye = SIMD3<Float>(distance * cos(angle) * cos(elevation), distance * sin(elevation), distance * sin(angle) * cos(elevation))
        return perspective(fovY: 0.75, aspect: aspect, near: 0.1, far: 40) * lookAt(eye: eye, center: [0, 0.1, 0], up: [0, 1, 0])
    }

    /// Label boxes (centre, size) nudged down past any earlier one they would overlap, most confident first.
    static func unclutter(_ labels: [(center: CGPoint, size: CGSize)]) -> [CGPoint] {
        var placed: [CGRect] = []
        return labels.map { l in
            var r = CGRect(x: l.center.x - l.size.width / 2, y: l.center.y - l.size.height / 2, width: l.size.width, height: l.size.height)
            while let hit = placed.first(where: { $0.insetBy(dx: -2, dy: -1).intersects(r) }) { r.origin.y = hit.maxY + 2 }
            placed.append(r)
            return CGPoint(x: r.midX, y: r.midY)
        }
    }

    /// A label's centre moved the least that keeps the whole label inside the view.
    static func keepInside(_ center: CGPoint, size: CGSize, view: CGSize, margin: CGFloat = 4) -> CGPoint {
        CGPoint(x: min(max(center.x, size.width / 2 + margin), max(size.width / 2 + margin, view.width - size.width / 2 - margin)),
                y: min(max(center.y, size.height / 2 + margin), max(size.height / 2 + margin, view.height - size.height / 2 - margin)))
    }

    /// A point in the scene → view coordinates (0…1, top-left origin), or nil behind the camera: for the labels.
    static func project(_ p: SIMD3<Float>, _ vp: simd_float4x4) -> SIMD2<Float>? {
        let c = vp * SIMD4(p, 1)
        guard c.w > 0.01 else { return nil }
        return SIMD2((c.x / c.w + 1) / 2, (1 - c.y / c.w) / 2)
    }
}
