import Foundation

/// Plain text and article sections from Wikipedia, as the web app makes them (`src/species/html-text.ts`,
/// `src/species/wiki-sections.ts`; DECISIONS.md #154). Strings are handled in UTF-16 units, as JavaScript's are, so
/// the cuts land on the same characters; `WikiTests` checks the output against the TypeScript's.
nonisolated enum WikiText {
    // MARK: html-text.ts

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}", "ndash": "–", "mdash": "—",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "hellip": "…", "copy": "©",
    ]

    /// Character references decoded, one level only (`decodeEntities`).
    static func decodeEntities(_ s: String) -> String {
        replace(s, pattern: "&(#x[0-9a-f]+|#[0-9]+|[a-z]+);", options: .caseInsensitive) { whole, groups in
            let ref = groups[0]
            if ref.hasPrefix("#") {
                let hex = ref.dropFirst().first.map { $0 == "x" || $0 == "X" } ?? false
                let code = hex ? Int(ref.dropFirst(2), radix: 16) : Int(ref.dropFirst())
                guard let code, code > 0, code <= 0x10FFFF, let scalar = Unicode.Scalar(code) else { return whole }
                return String(Character(scalar))
            }
            return named[ref.lowercased()] ?? whole
        }
    }

    /// Tags removed, references decoded, spaces collapsed; nil for nothing (`htmlToText`).
    static func htmlToText(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        let noTags = replace(s, pattern: "<[^>]*>") { _, _ in "" }
        let text = replace(decodeEntities(noTags), pattern: "\\s+") { _, _ in " " }.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: wiki-sections.ts

    static let maxSectionChars = 600

    enum Kind: String, CaseIterable, Codable, Sendable {
        case description, song, habitat, diet

        var label: String {
            switch self {
            case .description: "Description"
            case .song: "Song and calls"
            case .habitat: "Habitat"
            case .diet: "Diet"
            }
        }

        /// Heading patterns, matched case-insensitively against the start of a heading (`SECTION_PATTERNS`).
        var patterns: [String] {
            switch self {
            case .description: ["^description", "^identification", "^appearance"]
            case .song: ["^vocali[sz]ation", "^voice", "^song", "^call", "^sounds?\\b"]
            case .habitat: ["^distribution and habitat", "^habitat", "^distribution", "^range"]
            case .diet: ["^diet", "^feeding", "^food", "^foraging"]
            }
        }
    }

    struct ArticleSection: Codable, Equatable, Sendable {
        let heading: String
        let level: Int
        let text: String
    }

    struct Section: Codable, Equatable, Sendable {
        let kind: Kind
        /// Heading as shown on Wikipedia.
        let heading: String
        /// Plain text, paragraphs separated by a blank line, cut at a sentence end.
        let text: String
        let truncated: Bool
        let url: String
    }

    static func pageURL(for title: String) -> String {
        let underscored = replace(title, pattern: "\\s+") { _, _ in "_" }
        return "https://en.wikipedia.org/wiki/" + encodeURIComponent(underscored)
    }

    static func sectionAnchor(_ heading: String) -> String {
        replace(heading.trimmingCharacters(in: .whitespacesAndNewlines), pattern: "\\s+") { _, _ in "_" }
    }

    /// One section per heading of any level, "Lead" for the text before the first (`parseSections`).
    static func parseSections(_ extract: String) -> [ArticleSection] {
        var out: [ArticleSection] = []
        var heading = "Lead", level = 0
        var buffer: [String] = []
        func flush() {
            let joined = replace(buffer.joined(separator: "\n"), pattern: "\\n{3,}") { _, _ in "\n\n" }
            let text = jsTrim(joined)
            if !text.isEmpty { out.append(ArticleSection(heading: heading, level: level, text: text)) }
            buffer = []
        }
        let clean = replace(extract, pattern: "[\\u0000-\\u0008\\u000b\\u000c\\u000e-\\u001f]") { _, _ in "" }
        let headingRegex = try! NSRegularExpression(pattern: "^(={2,6})\\s*(.+?)\\s*\\1\\s*$")
        for line in clean.components(separatedBy: "\n") {
            let ns = line as NSString
            if let m = headingRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                flush()
                heading = jsTrim(ns.substring(with: m.range(at: 2)))
                level = m.range(at: 1).length
                continue
            }
            buffer.append(line)
        }
        flush()
        return out
    }

    /// Cut to about `max` characters at the last sentence end, or at a word with " […]" (`truncateAtSentence`).
    static func truncateAtSentence(_ text: String, max: Int = maxSectionChars) -> (text: String, truncated: Bool) {
        let t = jsTrim(text) as NSString
        if t.length <= max { return (t as String, false) }
        let head = t.substring(to: Swift.min(t.length, max + 1))
        var cut = -1
        let re = try! NSRegularExpression(pattern: "[.!?][\"')\\]]?(?=\\s)")
        for m in re.matches(in: head, range: NSRange(location: 0, length: (head as NSString).length)) {
            let end = m.range.location + m.range.length
            if end <= max { cut = end }
        }
        if cut >= Int((Double(max) * 0.4).rounded(.down)) {
            return (jsTrim(t.substring(to: cut)), true)
        }
        let words = jsTrim(replace(t.substring(to: max), pattern: "\\s+\\S*$") { _, _ in "" })
        return ("\(words) […]", true)
    }

    /// The first section of each kind, in display order, cut to size (`pickSections`).
    static func pickSections(_ sections: [ArticleSection], pageURL: String, max: Int = maxSectionChars) -> [Section] {
        Kind.allCases.compactMap { kind in
            let regexes = kind.patterns.map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) }
            guard let hit = sections.first(where: { s in
                s.heading != "Lead" && regexes.contains { $0.firstMatch(in: s.heading, range: NSRange(location: 0, length: (s.heading as NSString).length)) != nil }
            }) else { return nil }
            let cut = truncateAtSentence(hit.text, max: max)
            return Section(kind: kind, heading: hit.heading, text: cut.text, truncated: cut.truncated,
                           url: "\(pageURL)#\(sectionAnchor(hit.heading))")
        }
    }

    // MARK: helpers

    /// JavaScript's `trim()`: whitespace and line ends, including no-break spaces.
    static func jsTrim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// JavaScript's `encodeURIComponent`.
    static func encodeURIComponent(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics.intersection(.init(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(128)))
        allowed.insert(charactersIn: "-_.!~*'()")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// Regex replace with a closure (whole match, capture groups) → replacement, on UTF-16 ranges.
    private static func replace(_ s: String, pattern: String, options: NSRegularExpression.Options = [],
                                with transform: (String, [String]) -> String) -> String {
        let re = try! NSRegularExpression(pattern: pattern, options: options)
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let groups = (1..<max(1, m.numberOfRanges)).map { i -> String in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
            out += transform(ns.substring(with: m.range), groups)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }
}
