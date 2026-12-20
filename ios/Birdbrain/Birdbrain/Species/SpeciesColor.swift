import Foundation
import SwiftUI

/// A species' fixed colour: the Swift port of the web app's `src/species/colors.ts` (DECISIONS.md #10, #147).
///
/// Hue = FNV-1a hash of the scientific name spread with the golden angle; lightness 0.64 and chroma 0.15 in OKLCH,
/// converted to sRGB. It must give exactly the web app's colours: `SpeciesColorTests` compares every name in both
/// models' lists against values exported from the TypeScript (`scripts/export-ios-fixtures.mts`).
/// The name is always shown next to the colour; colour is never the only cue.
nonisolated struct SpeciesColor: Equatable, Sendable {
    let hue: Double
    let red: Int
    let green: Int
    let blue: Int

    static let lightness = 0.64
    static let chroma = 0.15
    /// The golden angle in degrees, so neighbouring hashes get different hues.
    static let goldenAngle = 137.50776405003785

    init(scientificName: String) {
        let hue = (Double(Self.hash(scientificName)) * Self.goldenAngle).truncatingRemainder(dividingBy: 360)
        let rgb = Self.oklchToRGB(lightness: Self.lightness, chroma: Self.chroma, hueDegrees: hue)
        self.hue = hue
        (red, green, blue) = rgb
    }

    var color: Color {
        Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255, opacity: 1)
    }

    /// FNV-1a, 32 bits, over UTF-16 code units: JavaScript's `charCodeAt`, not UTF-8 bytes.
    static func hash(_ s: String) -> UInt32 {
        var h: UInt32 = 0x811c_9dc5
        for unit in s.utf16 {
            h ^= UInt32(unit)
            h = h &* 0x0100_0193 // Math.imul(h, 0x01000193) >>> 0
        }
        return h
    }

    /// OKLCH → sRGB, each channel 0–255, clamped.
    static func oklchToRGB(lightness L: Double, chroma C: Double, hueDegrees: Double) -> (Int, Int, Int) {
        let h = hueDegrees * Double.pi / 180
        let a = C * cos(h)
        let b = C * sin(h)
        let l_ = L + 0.3963377774 * a + 0.2158037573 * b
        let m_ = L - 0.1055613458 * a - 0.0638541728 * b
        let s_ = L - 0.0894841775 * a - 1.291485548 * b
        let l = l_ * l_ * l_
        let m = m_ * m_ * m_
        let s = s_ * s_ * s_
        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let bb = -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s
        return (channel(r), channel(g), channel(bb))
    }

    /// Linear → sRGB gamma, then 0–255. Values are never negative here, so `.rounded()` (half away from zero)
    /// is the same as JavaScript's `Math.round` (half up).
    private static func channel(_ c: Double) -> Int {
        let v = max(0, min(1, c))
        let encoded = v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
        return Int((encoded * 255).rounded())
    }
}
