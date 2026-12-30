import Foundation
import Testing
@testable import Birdbrain

/// Wikipedia text as the web app makes it (src/species/html-text.ts, wiki-sections.ts, wiki.ts; DECISIONS.md #154).
/// The section results are the TypeScript's own output on the web app's Redpoll fixture (export-ios-fixtures.mts).
struct WikiTests {
    private struct Expected: Decodable {
        let pageUrl: String
        let parsed: [WikiText.ArticleSection]
        let picked: [WikiText.Section]
        let truncations: [Truncation]
        struct Truncation: Decodable {
            let text: String, max: Int, outText: String, truncated: Bool
            init(from decoder: Decoder) throws {
                var c = try decoder.unkeyedContainer()
                text = try c.decode(String.self)
                max = try c.decode(Int.self)
                struct Out: Decodable { let text: String; let truncated: Bool }
                let out = try c.decode(Out.self)
                outText = out.text
                truncated = out.truncated
            }
        }
    }

    private func data(_ name: String) throws -> Data {
        try Data(contentsOf: try #require(Bundle(for: Fixture.Token.self).url(forResource: name, withExtension: "json")))
    }

    private func redpollExtract() throws -> String {
        struct F: Decodable { struct Q: Decodable { struct P: Decodable { let extract: String }; let pages: [P] }; let query: Q }
        return try JSONDecoder().decode(F.self, from: data("wiki-extract-redpoll")).query.pages[0].extract
    }

    @Test func sectionsMatchTheWebApp() throws {
        let expected = try JSONDecoder().decode(Expected.self, from: data("wiki-sections-redpoll"))
        let extract = try redpollExtract()
        #expect(WikiText.parseSections(extract) == expected.parsed)
        #expect(WikiText.pickSections(WikiText.parseSections(extract), pageURL: expected.pageUrl) == expected.picked)
        #expect(expected.picked.map(\.kind) == [.description, .song, .habitat, .diet])
        for t in expected.truncations {
            let ours = WikiText.truncateAtSentence(t.text, max: t.max)
            #expect(ours.text == t.outText && ours.truncated == t.truncated, "\(t.text.prefix(30))…")
        }
    }

    /// "Not usual where you are" (#180): the words and where-it-lives as the web app's not-usual-card.ts gives them.
    @Test func notUsualCardMatchesTheWebApp() throws {
        struct Web: Decodable {
            struct NotUsual: Decodable {
                struct Words: Decodable { let title, why, `where`, loading, none, offline: String }
                struct Case: Decodable { let kind: String; let text: String?; let heading: String?; let url: String?; let pageUrl: String? }
                let text: Words
                let cases: [Case]
            }
            let pageUrl: String
            let picked: [WikiText.Section]
            let notUsual: NotUsual
        }
        let web = try JSONDecoder().decode(Web.self, from: data("wiki-sections-redpoll"))
        let w = web.notUsual.text
        #expect([NotUsual.title, NotUsual.why, NotUsual.whereTitle, NotUsual.loading, NotUsual.none, NotUsual.offline]
                == [w.title, w.why, w.where, w.loading, w.none, w.offline])
        func ok(_ sections: [WikiText.Section]) -> WikiClient.SectionsResult {
            .ok(.init(title: "Lesser redpoll", pageURL: web.pageUrl, sections: sections, fetchedAt: .now))
        }
        let ours: [NotUsual.WhereItLives] = [ok(web.picked), ok(web.picked.filter { $0.kind != .habitat }), .offline, .notFound, .error("HTTP 500")]
            .map(NotUsual.whereItLives)
        let theirs: [NotUsual.WhereItLives] = web.notUsual.cases.map { c in
            switch c.kind {
            case "text": .text(c.text!, heading: c.heading!, url: c.url!)
            case "offline": .offline
            default: .none(pageURL: c.pageUrl)
            }
        }
        #expect(ours == theirs)
        // Only the first paragraph, as written.
        let two = WikiText.Section(kind: .habitat, heading: "Range", text: "\n  \nFirst part.\n \nSecond part.", truncated: false, url: "https://x/y#Range")
        #expect(NotUsual.whereItLives(ok([two])) == .none(pageURL: web.pageUrl)) // As the web app: an empty first paragraph.
        let plain = WikiText.Section(kind: .habitat, heading: "Range", text: "First part.\n\nSecond part.", truncated: false, url: "https://x/y#Range")
        #expect(NotUsual.whereItLives(ok([plain])) == .text("First part.", heading: "Range", url: "https://x/y#Range"))
    }

    @Test func controlCharactersGoAndParagraphsStay() {
        #expect(WikiText.parseSections("One.\u{0007}\n\n\n\nTwo.").first?.text == "One.\n\nTwo.")
        #expect(WikiText.pickSections(WikiText.parseSections("Lead.\n\n== Diet ==\nSeeds."), pageURL: "https://x/y").map(\.kind) == [.diet])
    }

    @Test func htmlToTextAsTheWebApp() {
        #expect(WikiText.decodeEntities("Swainson&#039;s thrush") == "Swainson's thrush")
        #expect(WikiText.decodeEntities("Smith &amp; Jones &quot;Birds&quot; &#x27;99 &rsquo; &nbsp;") == "Smith & Jones \"Birds\" '99 ’ \u{00A0}")
        #expect(WikiText.decodeEntities("&bogus; &#0; &#xFFFFFFF;") == "&bogus; &#0; &#xFFFFFFF;")
        #expect(WikiText.decodeEntities("&amp;lt;") == "&lt;")
        #expect(WikiText.htmlToText("<span class=\"mw-page-title-main\">Swainson&#039;s thrush</span>") == "Swainson's thrush")
        #expect(WikiText.htmlToText("<a href=\"//commons.wikimedia.org/wiki/User:X\" title=\"User:X\">O&#039;Brien</a>\n &amp; co") == "O'Brien & co")
        #expect(WikiText.htmlToText("<span></span>") == nil)
        #expect(WikiText.htmlToText(nil) == nil)
    }

    @Test func urlsAsTheWebApp() throws {
        #expect(WikiText.pageURL(for: "Lesser redpoll") == "https://en.wikipedia.org/wiki/Lesser_redpoll")
        #expect(WikiText.pageURL(for: "Swainson's thrush") == "https://en.wikipedia.org/wiki/Swainson's_thrush")
        #expect(WikiText.encodeURIComponent("a b/c?é") == "a%20b%2Fc%3F%C3%A9")
        #expect(WikiClient.imageFileName("https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Lesser_Redpoll.jpg/320px-Lesser_Redpoll.jpg") == "Lesser_Redpoll.jpg")
        #expect(WikiClient.imageFileName("https://upload.wikimedia.org/wikipedia/commons/a/ab/Caf%C3%A9.jpg") == "Café.jpg")
        let items = try #require(URLComponents(url: WikiClient.extractRequestURL("Acanthis cabaret"), resolvingAgainstBaseURL: false)?.queryItems)
        #expect(Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") }) == [
            "action": "query", "prop": "extracts", "explaintext": "1", "exsectionformat": "wiki", "redirects": "1",
            "titles": "Acanthis cabaret", "format": "json", "formatversion": "2",
        ])
    }

    /// The same cases as tests/photo-text.test.ts (#233).
    @Test func pictureCreditIsTextAndTheLargePictureIsOfTheSameFile() {
        let c = WikiClient.ImageCredit(fileName: "a.jpg", filePageURL: "https://commons.wikimedia.org/wiki/File:a.jpg", artist: "Ann",
                                       license: "CC BY-SA 4.0", licenseURL: "https://creativecommons.org/licenses/by-sa/4.0")
        #expect(c.line == "Image: Ann, CC BY-SA 4.0 · Wikimedia Commons" && c.licenseAddress == "creativecommons.org/licenses/by-sa/4.0")
        let bare = WikiClient.ImageCredit(fileName: "a.jpg", filePageURL: "", artist: nil, license: nil, licenseURL: nil)
        #expect(bare.line == "Image: licence on Wikimedia Commons" && bare.licenseAddress == nil)
        func at(_ w: Int) -> String { "https://thumb.wikimedia.org/wikipedia/commons/thumb/9/98/A.jpg/\(w)px-A.jpg?utm_source=x" }
        #expect(WikiClient.larger(at(330)) == at(1280))
        #expect(WikiClient.larger(at(1280)) == nil && WikiClient.larger("https://upload.wikimedia.org/wikipedia/commons/9/98/A.jpg") == nil)
    }
}
