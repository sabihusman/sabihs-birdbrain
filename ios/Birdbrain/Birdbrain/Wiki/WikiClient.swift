import Foundation

/// Wikipedia for a species page, as the web app's `getSpeciesSummary` and `getSpeciesSections`
/// (`src/species/wiki.ts`, `wiki-sections.ts`; DECISIONS.md #154): the REST summary with the picture's Commons credit,
/// and the article's Description / Song / Habitat / Diet, looked up by scientific name first, then common name. Each
/// is kept on the phone (Caches/wiki), so a bird looked at once works offline. Only the bird's name is sent.
nonisolated struct WikiClient: Sendable {
    /// Wikipedia asks API clients to name themselves (the web app sends the same, as `WIKI_USER_AGENT`).
    static let userAgent = "SabihsBirdbrain-iOS/1.0 (https://sabihs-birdbrain.vercel.app/; on-device bird ID app)"

    struct Image: Codable, Sendable { let source: String; let width: Int; let height: Int }

    struct ImageCredit: Codable, Sendable {
        let fileName: String
        let filePageURL: String
        let artist: String?
        let license: String?
        let licenseURL: String?

        /// The credit as plain text: a tap near a picture must not leave the app (#233).
        var line: String {
            let by = artist.map { "\($0), " } ?? ""
            return license.map { "Image: \(by)\($0) · Wikimedia Commons" } ?? "Image: \(by)licence on Wikimedia Commons"
        }
        /// The licence's address to read, which the Creative Commons licences ask for; shown under the large picture.
        var licenseAddress: String? { licenseURL.map { $0.replacing(/^https?:\/\//, with: "") } }
    }

    struct Summary: Codable, Sendable {
        let title: String
        let displayTitle: String
        let description: String?
        let extract: String
        let thumbnail: Image?
        let pageURL: String
        /// "scientific" or "common": which name found the page.
        let lookedUpBy: String
        let image: ImageCredit?
        let fetchedAt: Date
    }

    enum SummaryResult: Codable, Sendable {
        case ok(Summary)
        case notFound(searchURL: String)
        case disambiguation(pageURL: String, searchURL: String)
        case offline
        case error(String)
    }

    struct Sections: Codable, Sendable {
        let title: String
        let pageURL: String
        let sections: [WikiText.Section]
        let fetchedAt: Date
    }

    enum SectionsResult: Codable, Sendable {
        case ok(Sections)
        case notFound
        case offline
        case error(String)
    }

    var session: URLSession = .shared
    var cacheFolder: URL = URL.cachesDirectory.appendingPathComponent("wiki", isDirectory: true)

    /// The same picture 1280 px wide, a size Wikimedia keeps ready; nil when the address is not of a smaller one.
    static func larger(_ source: String) -> String? {
        guard source.contains("/thumb/"), let m = source.firstMatch(of: /\/(\d+)px-/), let width = Int(m.1), width < 1280 else { return nil }
        return source.replacingCharacters(in: m.range, with: "/1280px-")
    }

    // MARK: Summary

    func summary(for species: Species, force: Bool = false) async -> SummaryResult {
        let key = "summary-en-\(species.scientific)"
        if !force, let cached: SummaryResult = readCache(key) { return cached }
        var disambiguation: String?
        var sawNetworkError = false
        for (by, name) in [("scientific", species.scientific), ("common", species.common)] {
            let url = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/"
                          + WikiText.encodeURIComponent(name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "_"))
                          + "?redirect=true")!
            switch await getJSON(url) {
            case .network:
                sawNetworkError = true
            case .status(404):
                continue
            case .status(let code):
                return .error("Wikipedia returned \(code)")
            case .json(let json):
                if json["type"] as? String == "disambiguation" {
                    disambiguation = Self.pageURL(json)
                    continue
                }
                let extract = json["extract"] as? String ?? ""
                let description = json["description"] as? String
                guard !extract.isEmpty || description != nil else { continue }
                let original = Self.image(json["originalimage"])
                let thumbnail = Self.image(json["thumbnail"])
                let file = (original ?? thumbnail).flatMap { Self.imageFileName($0.source) }
                let credit: ImageCredit? = if let file { await imageCredit(file) } else { nil }
                let title = json["title"] as? String ?? ""
                let result = SummaryResult.ok(Summary(
                    title: title, displayTitle: WikiText.htmlToText(json["displaytitle"] as? String) ?? title,
                    description: description, extract: extract, thumbnail: thumbnail,
                    pageURL: Self.pageURL(json) ?? WikiText.pageURL(for: title), lookedUpBy: by, image: credit, fetchedAt: .now))
                writeCache(key, result)
                return result
            }
        }
        if sawNetworkError { return readCache(key) ?? .offline }
        let search = "https://en.wikipedia.org/w/index.php?search=" + WikiText.encodeURIComponent("\(species.common) \(species.scientific)")
        if let disambiguation { return .disambiguation(pageURL: disambiguation, searchURL: search) }
        return .notFound(searchURL: search)
    }

    /// The Commons credit for the picture (artist and licence), as `fetchImageInfo`.
    private func imageCredit(_ fileName: String) async -> ImageCredit {
        let filePage = "https://commons.wikimedia.org/wiki/File:" + WikiText.encodeURIComponent(fileName.replacingOccurrences(of: " ", with: "_"))
        var c = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        c.queryItems = [
            .init(name: "action", value: "query"), .init(name: "titles", value: "File:\(fileName)"),
            .init(name: "prop", value: "imageinfo"), .init(name: "iiprop", value: "extmetadata"),
            .init(name: "iiextmetadatafilter", value: "Artist|LicenseShortName|LicenseUrl|Credit"),
            .init(name: "format", value: "json"), .init(name: "formatversion", value: "2"),
        ]
        guard case .json(let json) = await getJSON(c.url!),
              let pages = (json["query"] as? [String: Any])?["pages"] as? [[String: Any]],
              let info = (pages.first?["imageinfo"] as? [[String: Any]])?.first,
              let meta = info["extmetadata"] as? [String: [String: Any]] else {
            return ImageCredit(fileName: fileName, filePageURL: filePage, artist: nil, license: nil, licenseURL: nil)
        }
        let value = { (k: String) in WikiText.htmlToText(meta[k]?["value"] as? String) }
        return ImageCredit(fileName: fileName, filePageURL: filePage, artist: value("Artist"),
                           license: value("LicenseShortName"), licenseURL: value("LicenseUrl"))
    }

    // MARK: Sections

    func sections(for species: Species, force: Bool = false) async -> SectionsResult {
        let key = "sections-en-\(species.scientific)"
        if !force, let cached: SectionsResult = readCache(key) { return cached }
        var sawNetworkError = false
        var empty: Sections?
        for name in [species.scientific, species.common] {
            switch await getJSON(Self.extractRequestURL(name)) {
            case .network:
                sawNetworkError = true
            case .status(let code):
                return .error("Wikipedia returned \(code)")
            case .json(let json):
                guard let page = ((json["query"] as? [String: Any])?["pages"] as? [[String: Any]])?.first,
                      page["missing"] as? Bool != true,
                      let extract = page["extract"] as? String, !extract.isEmpty,
                      let title = page["title"] as? String else { continue }
                if (extract.prefix(400) as Substring).range(of: "may refer to:", options: .caseInsensitive) != nil { continue }
                let pageURL = WikiText.pageURL(for: title)
                let result = Sections(title: title, pageURL: pageURL,
                                      sections: WikiText.pickSections(WikiText.parseSections(extract), pageURL: pageURL),
                                      fetchedAt: .now)
                if result.sections.isEmpty {
                    if empty == nil { empty = result }
                    continue
                }
                writeCache(key, SectionsResult.ok(result))
                return .ok(result)
            }
        }
        if let empty {
            writeCache(key, SectionsResult.ok(empty))
            return .ok(empty)
        }
        if sawNetworkError { return readCache(key) ?? .offline }
        return .notFound
    }

    /// The TextExtracts request the web app and server use (`extractRequestUrl`, without the browser's `origin=*`).
    static func extractRequestURL(_ title: String) -> URL {
        var c = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        c.queryItems = [
            .init(name: "action", value: "query"), .init(name: "prop", value: "extracts"),
            .init(name: "explaintext", value: "1"), .init(name: "exsectionformat", value: "wiki"),
            .init(name: "redirects", value: "1"), .init(name: "titles", value: title),
            .init(name: "format", value: "json"), .init(name: "formatversion", value: "2"),
        ]
        return c.url!
    }

    // MARK: Helpers

    /// The Commons file name from an image URL (`imageFileName`): `/thumb/a/ab/Name.jpg/320px-Name.jpg` → Name.jpg.
    static func imageFileName(_ url: String) -> String? {
        guard let path = URL(string: url)?.path(percentEncoded: true) else { return nil }
        let parts = path.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return nil }
        let name = parts.firstIndex(of: "thumb").flatMap { i in parts.count > i + 3 ? parts[i + 3] : nil } ?? parts[parts.count - 1]
        return name.removingPercentEncoding ?? name
    }

    private static func image(_ any: Any?) -> Image? {
        guard let d = any as? [String: Any], let s = d["source"] as? String else { return nil }
        return Image(source: s, width: d["width"] as? Int ?? 0, height: d["height"] as? Int ?? 0)
    }

    private static func pageURL(_ json: [String: Any]) -> String? {
        let urls = json["content_urls"] as? [String: [String: Any]]
        return urls?["mobile"]?["page"] as? String ?? urls?["desktop"]?["page"] as? String
    }

    private enum Fetched { case json([String: Any]), status(Int), network }

    private func getJSON(_ url: URL) async -> Fetched {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.userAgent, forHTTPHeaderField: "Api-User-Agent")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { return .status(code) }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .status(0) }
            return .json(json)
        } catch {
            return .network
        }
    }

    private func cacheURL(_ key: String) -> URL {
        cacheFolder.appendingPathComponent(key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key)
            .appendingPathExtension("json")
    }

    private func readCache<T: Decodable>(_ key: String) -> T? {
        guard let data = try? Data(contentsOf: cacheURL(key)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func writeCache<T: Encodable>(_ key: String, _ value: T) {
        try? FileManager.default.createDirectory(at: cacheFolder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: cacheURL(key))
    }
}
