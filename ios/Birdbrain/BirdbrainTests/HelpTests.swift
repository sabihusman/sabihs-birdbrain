import Foundation
import Testing
@testable import Birdbrain

/// The Help page (#189): BirdNET's seven steps are the web app's word for word, without V2.4 (`help.json` from
/// scripts/export-ios-fixtures.mts), and the AI services are named as `describeAiServices` names them.
struct HelpTests {
    @Test func stepsAreTheWebApps() throws {
        struct Web: Decodable { struct Step: Decodable { let title: String; let text: String }; let steps: [Step] }
        let url = try #require(Bundle(for: Fixture.Token.self).url(forResource: "help", withExtension: "json"))
        let web = try JSONDecoder().decode(Web.self, from: Data(contentsOf: url))
        #expect(Help.steps.map(\.title) == web.steps.map(\.title))
        #expect(Help.steps.map(\.text) == web.steps.map { $0.text.replacing(", 6,522 in V2.4", with: "") })
    }

    @Test func aiServicesNamedAsTheWebApp() {
        #expect(Help.aiServices(nil) == "an AI service")
        #expect(Help.aiServices([]) == "an AI service")
        #expect(Help.aiServices(["Ollama Cloud"]) == "Ollama Cloud")
        #expect(Help.aiServices(["Ollama Cloud", "Google Gemini"]) == "Ollama Cloud, or Google Gemini as backup")
        #expect(Help.aiServices(["Anthropic Claude", "Ollama Cloud", "Google Gemini"])
                == "Anthropic Claude, with Ollama Cloud then Google Gemini as backups")
    }
}
