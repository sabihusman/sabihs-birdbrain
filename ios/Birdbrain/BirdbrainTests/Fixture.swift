import AVFoundation
import Foundation
import Testing
@testable import Birdbrain

/// Reads a tab-separated reference file made by `scripts/export-ios-fixtures.mts` from the web app's own code.
enum Fixture {
    final class Token {}

    /// Rows of fields, without the `#` header line.
    static func rows(_ name: String) throws -> [[Substring]] {
        let bundle = Bundle(for: Token.self)
        guard let url = bundle.url(forResource: name, withExtension: "tsv")
            ?? bundle.url(forResource: name, withExtension: "tsv", subdirectory: "Fixtures")
        else { throw FixtureError.missing(name) }
        return try String(contentsOf: url, encoding: .utf8)
            .split(separator: "\n")
            .filter { !$0.hasPrefix("#") }
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false) }
    }

    /// The first 3 s of the sample clip at 48 kHz: one BirdNET window.
    static func sampleWindow() throws -> [Float] {
        let url = try #require(Bundle(for: Token.self).url(forResource: "birdnet-sample", withExtension: "wav"))
        let file = try AVAudioFile(forReading: url)
        #expect(file.processingFormat.sampleRate == 48_000)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)).prefix(BirdNETAudio.windowSamples))
    }

    enum FixtureError: Error { case missing(String) }
}
