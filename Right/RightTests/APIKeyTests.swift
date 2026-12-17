import Foundation
import Testing
@testable import Right

/// Tests for the key hint only.
///
/// Deliberately does NOT exercise `saveKey` or `forgetKey`: `OpenAIKeychain` writes to the real
/// login keychain, so a test run would overwrite or delete the owner's live API key. The
/// Keychain code itself is unchanged by this feature — it was already there, just never called
/// for deletion.
@MainActor
struct APIKeyTests {

    @Test func aRealisticKeyMasksToItsLastFour() {
        #expect(LiveAssistantController.hint(for: "sk-proj-abcdefghijklmnop1234") == "1234")
    }

    @Test func exactlyFourCharactersIsAllowed() {
        #expect(LiveAssistantController.hint(for: "abcd") == "abcd")
    }

    /// Shorter than the hint length would reveal the whole thing, so it shows nothing instead.
    @Test func anythingShorterThanTheHintIsWithheld() {
        #expect(LiveAssistantController.hint(for: "abc") == nil)
        #expect(LiveAssistantController.hint(for: "") == nil)
    }

    /// The point of the hint is telling two keys apart.
    @Test func differentKeysProduceDifferentHints() {
        let a = LiveAssistantController.hint(for: "sk-aaaaaaaaaaaa1111")
        let b = LiveAssistantController.hint(for: "sk-aaaaaaaaaaaa2222")

        #expect(a != b)
    }

    /// The hint must never be long enough to be useful to anyone who sees it.
    @Test func theHintNeverExposesMoreThanFourCharacters() {
        let key = String(repeating: "x", count: 200)

        #expect(LiveAssistantController.hint(for: key)?.count == 4)
    }
}
