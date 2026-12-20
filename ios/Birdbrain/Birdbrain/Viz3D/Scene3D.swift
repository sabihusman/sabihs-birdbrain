import CoreGraphics
import Foundation
import simd

/// The 3D view's scene (DECISIONS.md #165, redrawn as a "sound tree" in #169), built fresh every frame from live data:
/// part truth, part art.
///
/// Truth: the trunk is the live spectrum, 64 bands wound up a spiral (0 Hz at the base, 15 kHz at the top), each band
/// pushed out and lit by its energy against the spectrogram's own 60 dB window. Each crystal in the canopy is one of
/// BirdNET's top candidates in its species colour, sized and raised by its confidence (smoothed between the 1.5 s
/// windows), with a ring round it filled to that confidence and a label with its name and number.
/// Art: the spiral and its fading trails, the colour of pitch (amber, pink, violet, blue), the curved strands from loud
/// bands up to likely birds with light running along them (brighter where a loud band meets a confident bird), the
/// radar floor rippling with loudness, the dust, the slow drift of the camera.
nonisolated enum Scene3D {
    static let bands = 64
    static let maxBirds = 5
    static let floorY: Float = -1.25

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

    /// An earlier moment of the spectrum, for the trails.
    struct Snapshot {
        let energies: [Float]
        let time: Float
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

    /// Smooths confidences towards each window's values, so crystals glide instead of jumping every 1.5 s.
    static func ease(_ current: Float, toward target: Float, dt: Float, seconds: Float = 0.6) -> Float {
        current + (target - current) * min(1, dt / seconds)
    }

    // MARK: Shape

    /// Where band `i` sits: about four turns up the trunk, pushed out by its energy; the whole spiral turns slowly.
    static func bandPosition(_ i: Int, energy: Float, time: Float) -> SIMD3<Float> {
        let t = Float(i) / Float(bands - 1)
        let angle = Float(i) * 0.42 + time * 0.35
        let radius = 0.2 + 0.8 * energy
        return SIMD3(radius * cos(angle), -1 + 1.8 * t, radius * sin(angle))
    }

    /// The colour of pitch: amber at the base, through pink and violet to blue at the top.
    static func bandColor(_ i: Int) -> SIMD3<Float> {
        let stops: [SIMD3<Float>] = [[1, 0.6, 0.2], [1, 0.22, 0.42], [0.78, 0.32, 1], [0.3, 0.62, 1]]
        let x = Float(i) / Float(bands - 1) * Float(stops.count - 1)
        let k = min(stops.count - 2, Int(x))
        return simd_mix(stops[k], stops[k + 1], SIMD3(repeating: x - Float(k)))
    }

    /// Where a bird's crystal sits: in the canopy above the trunk, in its own direction from a hash of its name (so
    /// it keeps its place), higher the more confident it is.
    static func birdPosition(scientific: String, confidence: Float, time: Float) -> SIMD3<Float> {
        let angle = Float(SpeciesColor.hash(scientific) % 3600) / 3600 * 2 * .pi + time * 0.03
        let radius: Float = 1.05
        return SIMD3(radius * cos(angle), 0.7 + 0.8 * confidence, radius * sin(angle))
    }

    static func crystalRadius(_ confidence: Float) -> Float { 0.09 + 0.15 * confidence }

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

    private static func circle(_ out: inout [Vertex], center: SIMD3<Float>, radius: Float, segments: Int,
                               width: Float, color: (Int) -> SIMD4<Float>) {
        var last = center + SIMD3(radius, 0, 0)
        for s in 1...segments {
            let angle = Float(s) / Float(segments) * 2 * .pi
            let next = center + SIMD3(radius * cos(angle), 0, radius * sin(angle))
            let c = color(s - 1)
            ribbon(&out, last, next, c, c, width: width)
            last = next
        }
    }

    private static func hash01(_ n: Int, _ salt: Int) -> Float {
        var x = UInt32(truncatingIfNeeded: n &* 374_761_393 &+ salt &* 668_265_263)
        x = (x ^ (x >> 13)) &* 1_274_126_177
        return Float((x ^ (x >> 16)) & 0xFFFF) / 65_535
    }

    static func build(energies: [Float], birds: [Bird], time: Float, trail: [Snapshot] = []) -> Frame {
        var f = Frame()
        let loudness = energies.reduce(0, +) / Float(max(1, energies.count))

        // The stage: a radar floor, rippling with loudness.
        for (k, r) in ([0.6, 1.2, 1.8, 2.4] as [Float]).enumerated() {
            let c = SIMD4<Float>(0.6, 0.7, 1, 0.07 - 0.01 * Float(k))
            circle(&f.ribbons, center: [0, floorY, 0], radius: r, segments: 48, width: 1) { _ in c }
        }
        for k in 0..<12 {
            let a = Float(k) / 12 * 2 * .pi
            let c = SIMD4<Float>(0.6, 0.7, 1, 0.04)
            ribbon(&f.ribbons, [0.6 * cos(a), floorY, 0.6 * sin(a)], [2.4 * cos(a), floorY, 2.4 * sin(a)], c, c, width: 1)
        }
        for k in 0..<2 {
            let phase = (time * 0.22 + Float(k) * 0.5).truncatingRemainder(dividingBy: 1)
            let c = SIMD4<Float>(1, 0.5, 0.7, (1 - phase) * (0.04 + 0.3 * loudness))
            circle(&f.ribbons, center: [0, floorY, 0], radius: 0.2 + phase * 2.4, segments: 48, width: 1.6) { _ in c }
        }
        // Dust, rising slowly.
        for n in 0..<90 {
            let rise = (hash01(n, 3) + time * (0.01 + 0.02 * hash01(n, 4))).truncatingRemainder(dividingBy: 1)
            let p = SIMD3<Float>((hash01(n, 1) - 0.5) * 4.6, floorY + rise * 3.1, (hash01(n, 2) - 0.5) * 4.6)
            let twinkle = 0.5 + 0.5 * sin(time * (0.6 + hash01(n, 5)) + Float(n))
            sprite(&f.sprites, p, SIMD4(0.8, 0.85, 1, 0.06 + 0.16 * twinkle), radius: 1.6)
        }

        // The trunk's trails: where the spiral was a moment ago, fading.
        for (k, snap) in trail.enumerated() where snap.energies.count == bands {
            let age = Float(k + 1) / Float(trail.count + 1) // older first
            var last = bandPosition(0, energy: snap.energies[0], time: snap.time)
            for i in 1..<bands {
                let p = bandPosition(i, energy: snap.energies[i], time: snap.time)
                let e = (snap.energies[i] + snap.energies[i - 1]) / 2
                let c = SIMD4(bandColor(i), age * (0.02 + 0.1 * e))
                ribbon(&f.ribbons, last, p, c, c, width: 1.1)
                last = p
            }
        }

        // The trunk now: the spiral, a spoke from the axis to each band, and a light on each band.
        let positions = (0..<bands).map { bandPosition($0, energy: energies[$0], time: time) }
        let axis = SIMD4<Float>(1, 1, 1, 0.08)
        ribbon(&f.ribbons, [0, -1, 0], [0, 0.8, 0], axis, axis, width: 1)
        for i in 0..<bands {
            let e = energies[i], rgb = bandColor(i), p = positions[i]
            ribbon(&f.ribbons, [0, p.y, 0], p, SIMD4(rgb, 0.01), SIMD4(rgb, 0.03 + 0.14 * e), width: 1)
            if i > 0 {
                let e0 = energies[i - 1]
                ribbon(&f.ribbons, positions[i - 1], p, SIMD4(bandColor(i - 1), 0.16 + 0.4 * e0), SIMD4(rgb, 0.16 + 0.4 * e), width: 1.5)
            }
            sprite(&f.sprites, p, SIMD4(simd_mix(rgb, SIMD3(repeating: 1), SIMD3(repeating: 0.35 * e)), 0.2 + 0.45 * e),
                   radius: 1.8 + 4 * e)
        }

        // The canopy: a crystal per bird, and strands up to it from the loudest bands.
        let loudest = (0..<bands).filter { energies[$0] > 0.12 }.sorted { energies[$0] > energies[$1] }.prefix(14)
        for b in birds.prefix(maxBirds) {
            let at = birdPosition(scientific: b.scientific, confidence: b.confidence, time: time)
            let r = crystalRadius(b.confidence)
            f.anchors.append(Anchor(name: b.name, confidence: b.confidence, position: at + SIMD3(0, r * 1.5, 0), rgb: b.rgb))

            for i in loudest {
                let p = positions[i], strength = energies[i] * b.confidence
                // A curve that leaves the trunk upwards and bends out to the bird.
                let control = SIMD3<Float>(p.x * 0.5, max(p.y, at.y) + 0.25, p.z * 0.5)
                let from = bandColor(i), alpha = min(0.5, 0.025 + 0.4 * strength), width = 0.8 + 1.1 * strength
                let phase = hash01(i, 9) * 3
                var last = p
                let steps = 9
                for s in 1...steps {
                    let t = Float(s) / Float(steps), t0 = Float(s - 1) / Float(steps)
                    let q = simd_mix(simd_mix(p, control, SIMD3(repeating: t)), simd_mix(control, at, SIMD3(repeating: t)), SIMD3(repeating: t))
                    ribbon(&f.ribbons, last, q,
                           SIMD4(simd_mix(from, b.rgb, SIMD3(repeating: t0)), alpha), SIMD4(simd_mix(from, b.rgb, SIMD3(repeating: t)), alpha),
                           width: width, t0: phase + t0, t1: phase + t)
                    last = q
                }
            }

            // The crystal: an octahedron turning one way, a smaller one inside turning the other, a light at its heart.
            let spin = time * 0.8 + Float(SpeciesColor.hash(b.scientific) % 100)
            let c = SIMD4(b.rgb, 0.3 + 0.4 * b.confidence)
            for (radius, turn, width) in [(r, spin, Float(1.3)), (r * 0.5, -spin * 1.6, Float(1))] {
                let ring = (0..<4).map { k -> SIMD3<Float> in
                    let a = turn + Float(k) * .pi / 2
                    return at + SIMD3(radius * cos(a), 0, radius * sin(a))
                }
                let top = at + SIMD3(0, radius * 1.3, 0), bottom = at - SIMD3(0, radius * 1.3, 0)
                for k in 0..<4 {
                    ribbon(&f.ribbons, ring[k], ring[(k + 1) % 4], c, c, width: width)
                    ribbon(&f.ribbons, ring[k], top, c, c, width: width)
                    ribbon(&f.ribbons, ring[k], bottom, c, c, width: width)
                }
            }
            let breath = 1 + 0.12 * sin(time * 2.2 + Float(SpeciesColor.hash(b.scientific) % 7))
            sprite(&f.sprites, at, SIMD4(simd_mix(b.rgb, SIMD3(repeating: 1), SIMD3(repeating: 0.3)), 0.35 + 0.35 * b.confidence),
                   radius: (5 + 11 * b.confidence) * breath)
            // The ring round it, filled to the confidence.
            let segments = 40
            circle(&f.ribbons, center: at, radius: r * 2, segments: segments, width: 1.3) { s in
                Float(s) / Float(segments) < b.confidence ? SIMD4(b.rgb, 0.8) : SIMD4(b.rgb, 0.1)
            }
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

    /// The camera drifting round the tree (`yaw` adds the finger's turn), as one matrix: far enough back that the
    /// whole canopy stays in view from every side (a narrow view moves it further back).
    static func viewProjection(aspect: Float, time: Float, yaw: Float, pitch: Float) -> simd_float4x4 {
        let angle = time * 0.1 + yaw
        let elevation = 0.4 + pitch
        let distance = 5.9 * max(1, 1 / aspect)
        let eye = SIMD3<Float>(distance * cos(angle) * cos(elevation), 0.25 + distance * sin(elevation), distance * sin(angle) * cos(elevation))
        return perspective(fovY: 0.72, aspect: aspect, near: 0.1, far: 40) * lookAt(eye: eye, center: [0, 0.2, 0], up: [0, 1, 0])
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
