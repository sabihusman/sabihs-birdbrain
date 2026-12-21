import Foundation
import Testing
@testable import Birdbrain

/// The recording page's Spectrogram card (#188) against the web app's own output (`recording-spectrogram.json` from
/// scripts/export-ios-fixtures.mts; src/ui/confidence-text.ts, src/species/clip-layout.ts).
struct RecordingSpectrogramTests {
    struct Web: Decodable {
        struct Line: Decodable { let best: Double; let threshold: Double; let text: String }
        struct W: Decodable { let offsetSec: Double; let confidence: Double }
        struct Set: Decodable { let duration: Double; let windows: [W]; let lines: [String] }
        struct Seek: Decodable { let x: Double; let width: Double; let d: Double; let sec: Double }
        let lines: [Line]
        let windowSets: [Set]
        let seeks: [Seek]
    }

    @Test func wordsAndSeekingMatchTheWebApp() throws {
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "recording-spectrogram", withExtension: "json"))
        let web = try JSONDecoder().decode(Web.self, from: Data(contentsOf: url))
        for l in web.lines { #expect(RecordingText.confidenceLine(best: l.best, threshold: l.threshold) == l.text) }
        for s in web.windowSets {
            #expect(RecordingText.windowLines(s.windows.map { ($0.offsetSec, $0.confidence) }, durationSec: s.duration) == s.lines)
        }
        for s in web.seeks { #expect(RecordingText.seekSec(x: s.x, width: s.width, durationSec: s.d) == s.sec, "\(s.x) of \(s.width)") }
    }
}
