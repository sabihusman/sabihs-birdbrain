import Foundation

/// Reads a tab-separated reference file made by `scripts/export-ios-fixtures.mts` from the web app's own code.
enum Fixture {
    private final class Token {}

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

    enum FixtureError: Error { case missing(String) }
}
