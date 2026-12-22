import Foundation
import Testing
@testable import Birdbrain

/// The Listen widget (#192): its link opens the app already listening; nothing else does.
struct WidgetTests {
    @Test func listenLinkIsKnown() throws {
        #expect(WidgetLink.isListen(try #require(URL(string: "birdbrain://listen"))))
    }

    @Test func otherLinksAreNot() throws {
        for text in ["birdbrain://map", "https://listen", "birdbrain:listen", "other://listen"] {
            #expect(!WidgetLink.isListen(try #require(URL(string: text))), "\(text)")
        }
    }

    @Test func appDeclaresTheScheme() throws {
        let types = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]])
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        #expect(schemes.contains("birdbrain"))
    }

    @Test func widgetIsInsideTheApp() {
        let appex = Bundle.main.builtInPlugInsURL?.appendingPathComponent("BirdbrainWidget.appex")
        #expect(appex.map { FileManager.default.fileExists(atPath: $0.path) } == true)
    }
}
