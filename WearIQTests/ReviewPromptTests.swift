import Foundation
import Testing
@testable import WearIQ

@Suite struct ReviewPromptTests {
    @Test func asksOnTheThirdResultOncePerVersion() throws {
        let name = "ReviewPromptTests"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        #expect(!ReviewPrompt.countResult(version: "1.1", defaults: defaults))
        #expect(!ReviewPrompt.countResult(version: "1.1", defaults: defaults))
        #expect(ReviewPrompt.countResult(version: "1.1", defaults: defaults))
        #expect(!ReviewPrompt.countResult(version: "1.1", defaults: defaults))
        #expect(ReviewPrompt.countResult(version: "1.2", defaults: defaults))
    }
}
