import Foundation

/// A species heard in one window.
nonisolated struct Detection: Sendable, Identifiable {
    let species: Species
    let confidence: Float
    /// False when the location model says the species is not expected here and now (below 0.03).
    let inRange: Bool
    var id: Int { species.index }
}

/// Turning BirdNET's per-class confidences into detections: `rankScores` and `selectDetections` in the web app's
/// `src/model/postprocess.ts` (DECISIONS.md #5).
nonisolated enum Detections {
    /// The web app's default confidence threshold (Settings › Identification).
    static let defaultThreshold: Float = 0.6
    /// BirdNET-Analyzer's `sf_thresh`, the web app's `GEO_FILTER_THRESHOLD`.
    static let locationThreshold: Float = 0.03

    /// Every class at or above `floor`, most confident first, each marked in or out of range by the location model's
    /// confidences (`nil` = no location, everything in range). BirdNET is multi-label: several birds can be high.
    static func ranked(_ confidences: [Float], species: [Species], floor: Float = 0.01,
                       location: [Float]? = nil) -> [Detection] {
        confidences.indices
            .filter { confidences[$0] >= floor }
            .map { i in
                Detection(species: species[i], confidence: confidences[i],
                          inRange: location.map { $0[i] >= locationThreshold } ?? true)
            }
            .sorted { $0.confidence > $1.confidence }
    }

    /// The detections to show and keep: at or above `threshold`, in range when location is used, birds only unless
    /// `includeNonBird`.
    static func selected(_ ranked: [Detection], threshold: Float = defaultThreshold, applyLocation: Bool = true,
                         includeNonBird: Bool = false) -> [Detection] {
        ranked.filter { d in
            d.confidence >= threshold && (!applyLocation || d.inRange) && (includeNonBird || d.species.isBird)
        }
    }
}
