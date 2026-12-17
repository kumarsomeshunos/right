import Foundation
import Testing
@testable import Right

/// In-memory store so nothing touches the app container.
private final class MemStore: OverlayStore {
    var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

@MainActor
struct PresetTests {

    private func make() -> (PromptSettings, MemStore) {
        let store = MemStore()
        return (PromptSettings(defaults: store), store)
    }

    // MARK: - Naming

    @Test func anEmptyNameIsRejected() {
        let (p, _) = make()
        p.set(.listen, to: "something")

        #expect(p.savePreset(named: "", for: .listen) == false)
        #expect(p.presets(for: .listen).isEmpty)
    }

    @Test func aWhitespaceOnlyNameIsRejected() {
        let (p, _) = make()

        #expect(p.savePreset(named: "   \n  ", for: .listen) == false)
        #expect(p.presets(for: .listen).isEmpty)
    }

    @Test func namesAreTrimmed() {
        let (p, _) = make()
        p.set(.listen, to: "x")
        p.savePreset(named: "  One word  ", for: .listen)

        #expect(p.presets(for: .listen).first?.name == "One word")
    }

    /// Saving the same name twice must update, not silently accumulate two chips that look alike.
    @Test func sameNameReplacesRatherThanDuplicating() {
        let (p, _) = make()
        p.set(.listen, to: "first")
        p.savePreset(named: "Terse", for: .listen)

        p.set(.listen, to: "second")
        p.savePreset(named: "Terse", for: .listen)

        #expect(p.presets(for: .listen).count == 1)
        #expect(p.presets(for: .listen).first?.text == "second")
    }

    @Test func nameMatchingIsCaseInsensitive() {
        let (p, _) = make()
        p.set(.listen, to: "a")
        p.savePreset(named: "Terse", for: .listen)
        p.set(.listen, to: "b")
        p.savePreset(named: "TERSE", for: .listen)

        #expect(p.presets(for: .listen).count == 1)
        #expect(p.presets(for: .listen).first?.text == "b")
    }

    // MARK: - Isolation between fields

    @Test func presetsDoNotLeakBetweenFields() {
        let (p, _) = make()
        p.set(.listen, to: "listen text")
        p.savePreset(named: "Shared name", for: .listen)
        p.set(.screenshot, to: "screenshot text")
        p.savePreset(named: "Shared name", for: .screenshot)

        #expect(p.presets(for: .listen).count == 1)
        #expect(p.presets(for: .screenshot).count == 1)
        #expect(p.presets(for: .context).isEmpty)
        #expect(p.presets(for: .listen).first?.text == "listen text")
        #expect(p.presets(for: .screenshot).first?.text == "screenshot text")
    }

    // MARK: - Applying

    /// A preset is a complete value, so clicking it goes live without a separate Save.
    @Test func applyingMakesItLiveImmediately() {
        let (p, _) = make()
        p.set(.listen, to: "one word only")
        p.savePreset(named: "Terse", for: .listen)
        p.reset(.listen)
        p.save()

        let preset = p.presets(for: .listen)[0]
        p.apply(preset, to: .listen)

        #expect(p.listenPrompt == "one word only")
        #expect(p.listenInstructions.contains("one word only"))
        #expect(!p.hasUnsavedChanges)
    }

    @Test func applyingReplacesAnUnsavedDraft() {
        let (p, _) = make()
        p.set(.listen, to: "saved version")
        p.savePreset(named: "Saved", for: .listen)
        p.save()

        p.set(.listen, to: "half-typed thing")
        #expect(p.hasUnsavedChanges)

        p.apply(p.presets(for: .listen)[0], to: .listen)

        #expect(p.value(for: .listen) == "saved version")
        #expect(!p.hasUnsavedChanges)
    }

    @Test func applyingAContextPresetClearsTheFileAttribution() {
        let (p, _) = make()
        p.set(.context, to: "typed context")
        p.savePreset(named: "Typed", for: .context)
        p.apply(p.presets(for: .context)[0], to: .context)

        #expect(p.contextSource == nil)
        #expect(p.context == "typed context")
    }

    @Test func anOversizedContextPresetIsTruncatedOnApply() {
        let (p, _) = make()
        p.set(.context, to: "x")
        p.savePreset(named: "Big", for: .context)

        // Bypass the draft cap to simulate a preset saved by an older build.
        var oversized = p.presets(for: .context)[0]
        oversized.text = String(repeating: "y", count: PromptSettings.contextLimit * 2)
        p.apply(oversized, to: .context)

        #expect(p.context.count == PromptSettings.contextLimit)
    }

    /// An empty context is a meaningful choice — "send nothing extra".
    @Test func anEmptyPresetIsAllowed() {
        let (p, _) = make()
        p.set(.context, to: "")
        p.savePreset(named: "None", for: .context)
        p.apply(p.presets(for: .context)[0], to: .context)

        #expect(p.context.isEmpty)
        #expect(p.listenInstructions == p.listenPrompt)
    }

    // MARK: - Active tracking

    @Test func theAppliedPresetReadsAsActive() {
        let (p, _) = make()
        p.set(.listen, to: "abc")
        p.savePreset(named: "One", for: .listen)
        p.apply(p.presets(for: .listen)[0], to: .listen)

        #expect(p.activePreset(for: .listen)?.name == "One")
    }

    @Test func editingAwayFromAPresetDeactivatesIt() {
        let (p, _) = make()
        p.set(.listen, to: "abc")
        p.savePreset(named: "One", for: .listen)
        p.apply(p.presets(for: .listen)[0], to: .listen)

        p.set(.listen, to: "abc changed")
        p.save()

        #expect(p.activePreset(for: .listen) == nil)
    }

    // MARK: - Deleting

    @Test func deletingTheActivePresetLeavesTheTextInPlace() {
        let (p, _) = make()
        p.set(.listen, to: "keep me")
        p.savePreset(named: "One", for: .listen)
        p.apply(p.presets(for: .listen)[0], to: .listen)

        p.deletePreset(p.presets(for: .listen)[0], from: .listen)

        #expect(p.presets(for: .listen).isEmpty)
        #expect(p.listenPrompt == "keep me")      // deleting a bookmark is not deleting the text
        #expect(p.activePreset(for: .listen) == nil)
    }

    @Test func deletingSomethingAlreadyGoneIsHarmless() {
        let (p, _) = make()
        p.set(.listen, to: "a")
        p.savePreset(named: "One", for: .listen)
        let preset = p.presets(for: .listen)[0]

        p.deletePreset(preset, from: .listen)
        p.deletePreset(preset, from: .listen)

        #expect(p.presets(for: .listen).isEmpty)
    }

    // MARK: - Persistence

    @Test func presetsSurviveARelaunch() {
        let store = MemStore()
        let first = PromptSettings(defaults: store)
        first.set(.listen, to: "one word")
        first.savePreset(named: "Terse", for: .listen)
        first.set(.context, to: "client background")
        first.savePreset(named: "Client", for: .context)

        let second = PromptSettings(defaults: store)

        #expect(second.presets(for: .listen).map(\.name) == ["Terse"])
        #expect(second.presets(for: .context).map(\.name) == ["Client"])
        #expect(second.presets(for: .listen).first?.text == "one word")
    }

    /// Storage written by a different version, or corrupted, must not stop the app launching.
    @Test func unreadableStorageStartsEmptyInsteadOfCrashing() {
        let store = MemStore()
        store.set(Data("not json at all".utf8), forKey: "prompt.presets.listen")
        store.set("a string, not Data", forKey: "prompt.presets.context")

        let p = PromptSettings(defaults: store)

        #expect(p.presets(for: .listen).isEmpty)
        #expect(p.presets(for: .context).isEmpty)
    }

    @Test func manyPresetsRoundTrip() {
        let store = MemStore()
        let first = PromptSettings(defaults: store)
        for i in 1...25 {
            first.set(.screenshot, to: "body \(i)")
            first.savePreset(named: "P\(i)", for: .screenshot)
        }

        let second = PromptSettings(defaults: store)
        #expect(second.presets(for: .screenshot).count == 25)
        #expect(second.presets(for: .screenshot).last?.text == "body 25")
    }
}
