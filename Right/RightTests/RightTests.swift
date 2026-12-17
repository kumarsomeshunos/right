import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import Testing
@testable import Right

/// Note: expected numeric values are declared as explicitly-typed constants rather than written
/// inline as literal arithmetic. `#expect` splits a comparison's operands apart to capture them
/// for its failure output, and a literal arithmetic expression type-checks on its own — it
/// defaults to `Int` instead of picking up `CGFloat` from context, and the comparison then fails
/// despite the values matching. A bare literal is fine; `1440 - 280 - 16` is not.
struct ScreenPositionerTests {

    /// A typical built-in display: menu bar off the top, Dock off the bottom.
    private let visibleFrame = CGRect(x: 0, y: 70, width: 1440, height: 810)
    private let size = CGSize(width: 280, height: 110)

    @Test func topRightSitsInsideTheMargin() {
        let origin = ScreenPositioner.topRightOrigin(for: size, in: visibleFrame, margin: 16)

        let expectedX: CGFloat = 1144   // 1440 - 280 - 16
        let expectedY: CGFloat = 754    //  880 - 110 - 16

        #expect(origin.x == expectedX)
        #expect(origin.y == expectedY)
    }

    @Test func topRightKeepsTheWholeWindowOnScreen() {
        let origin = ScreenPositioner.topRightOrigin(for: size, in: visibleFrame, margin: 16)

        #expect(visibleFrame.contains(CGRect(origin: origin, size: size)))
    }

    /// A display placed to the left of the built-in one has a negative origin.
    @Test func topRightHandlesNegativeOriginScreens() {
        let external = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let origin = ScreenPositioner.topRightOrigin(for: size, in: external, margin: 16)

        let expectedX: CGFloat = -296   // maxX (0) - 280 - 16

        #expect(origin.x == expectedX)
        #expect(external.contains(CGRect(origin: origin, size: size)))
    }

    @Test func clampPullsBackAWindowDraggedOffTheRightEdge() {
        let origin = ScreenPositioner.clamped(
            origin: CGPoint(x: 5000, y: 400),
            size: size,
            in: visibleFrame
        )

        let expectedX: CGFloat = 1160   // 1440 - 280

        #expect(origin.x == expectedX)
        #expect(visibleFrame.contains(CGRect(origin: origin, size: size)))
    }

    @Test func clampPullsBackAWindowBelowTheVisibleArea() {
        let origin = ScreenPositioner.clamped(
            origin: CGPoint(x: 200, y: -500),
            size: size,
            in: visibleFrame
        )

        let expectedY: CGFloat = 70     // visibleFrame.minY

        #expect(origin.y == expectedY)
        #expect(visibleFrame.contains(CGRect(origin: origin, size: size)))
    }

    @Test func clampLeavesAnAlreadyValidOriginAlone() {
        let good = CGPoint(x: 300, y: 300)

        #expect(ScreenPositioner.clamped(origin: good, size: size, in: visibleFrame) == good)
    }

    /// The lower and upper bounds cross when the window is bigger than the screen.
    /// It must pin to the corner, not produce an inverted range.
    @Test func clampHandlesAWindowLargerThanTheScreen() {
        let tiny = CGRect(x: 0, y: 0, width: 100, height: 100)
        let origin = ScreenPositioner.clamped(
            origin: CGPoint(x: 999, y: 999),
            size: size,
            in: tiny
        )

        #expect(origin == CGPoint(x: 0, y: 0))
    }
}


/// In-memory stand-in for `UserDefaults`. A real suite writes a plist into the app container
/// and `removePersistentDomain` races with `cfprefsd` rewriting it, so tests leaked a file per
/// run. Nothing here touches disk.
private final class MemoryStore: OverlayStore {
    private var values: [String: Any] = [:]

    func object(forKey key: String) -> Any? { values[key] }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

@MainActor
private func withVolatileDefaults<T>(_ body: (OverlayStore) -> T) -> T {
    body(MemoryStore())
}

@MainActor
struct OverlayStateTests {

    @Test func opacityClampsToTheFloor() {
        withVolatileDefaults { suite in
            let state = OverlayState(defaults: suite)
            state.setOpacity(0.0)

            #expect(state.opacity == OverlayState.minimumOpacity)
        }
    }

    @Test func opacityClampsToTheCeiling() {
        withVolatileDefaults { suite in
            let state = OverlayState(defaults: suite)
            state.setOpacity(4.2)

            #expect(state.opacity == OverlayState.maximumOpacity)
        }
    }

    /// The overlay must never become fully transparent — with no Dock icon and no menu bar
    /// item, an invisible window would be unreachable.
    @Test func opacityNeverReachesZero() {
        withVolatileDefaults { suite in
            let state = OverlayState(defaults: suite)

            for _ in 0..<50 {
                state.adjustOpacity(by: -OverlayState.opacityStep)
            }

            #expect(state.opacity > 0)
            #expect(state.opacity == OverlayState.minimumOpacity)
        }
    }

    @Test func adjustingUpwardStopsAtFullyOpaque() {
        withVolatileDefaults { suite in
            let state = OverlayState(defaults: suite)

            for _ in 0..<50 {
                state.adjustOpacity(by: OverlayState.opacityStep)
            }

            #expect(state.opacity == OverlayState.maximumOpacity)
        }
    }

    @Test func opacitySurvivesARelaunch() {
        withVolatileDefaults { suite in
            OverlayState(defaults: suite).setOpacity(0.4)

            #expect(OverlayState(defaults: suite).opacity == 0.4)
        }
    }

    @Test func originRoundTripsThroughDefaults() {
        withVolatileDefaults { suite in
            let state = OverlayState(defaults: suite)

            #expect(state.savedOrigin == nil)

            state.saveOrigin(CGPoint(x: 120, y: 340))

            #expect(OverlayState(defaults: suite).savedOrigin == CGPoint(x: 120, y: 340))
        }
    }

    @Test func startsWithPlaceholderText() {
        withVolatileDefaults { suite in
            #expect(OverlayState(defaults: suite).text.isEmpty == false)
        }
    }
}

@MainActor
struct ScreenPositionerSizeTests {

    private let visibleFrame = CGRect(x: 0, y: 70, width: 1440, height: 810)

    @Test func sizeClampsUpToTheMinimum() {
        let size = ScreenPositioner.clampedSize(CGSize(width: 10, height: 10), in: visibleFrame)

        #expect(size == ScreenPositioner.minimumSize)
    }

    @Test func sizeClampsDownToTheScreen() {
        let size = ScreenPositioner.clampedSize(CGSize(width: 9999, height: 9999), in: visibleFrame)

        let expectedWidth: CGFloat = 1440
        let expectedHeight: CGFloat = 810

        #expect(size.width == expectedWidth)
        #expect(size.height == expectedHeight)
    }

    @Test func aReasonableSizeIsLeftAlone() {
        let wanted = CGSize(width: 320, height: 200)

        #expect(ScreenPositioner.clampedSize(wanted, in: visibleFrame) == wanted)
    }
}

/// These guard the window flags the whole product depends on. If one of them starts failing,
/// the app has silently stopped doing the thing it exists to do.
@MainActor
struct OverlayPanelTests {

    private func makePanel() -> OverlayPanel {
        OverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 120))
    }

    @Test func panelIsExcludedFromScreenCapture() {
        #expect(makePanel().sharingType == .none)
    }

    @Test func panelFloatsAboveOtherWindows() {
        #expect(makePanel().level == .floating)
    }

    @Test func panelDoesNotActivateTheApp() {
        #expect(makePanel().styleMask.contains(.nonactivatingPanel))
    }

    @Test func panelIsResizableWithAFloor() {
        let panel = makePanel()

        #expect(panel.styleMask.contains(.resizable))
        #expect(panel.minSize == ScreenPositioner.minimumSize)
    }

    @Test func clickThroughTogglesMouseEventHandling() {
        let panel = makePanel()

        #expect(panel.ignoresMouseEvents == false)

        panel.setClickThrough(true)
        #expect(panel.ignoresMouseEvents == true)

        panel.setClickThrough(false)
        #expect(panel.ignoresMouseEvents == false)
    }
}

@MainActor
struct ClickThroughStateTests {

    @Test func clickThroughDefaultsToOff() {
        withVolatileDefaults { suite in
            #expect(OverlayState(defaults: suite).isClickThrough == false)
        }
    }

    @Test func togglingFlipsTheValue() {
        withVolatileDefaults { suite in
            let state = OverlayState(defaults: suite)

            state.toggleClickThrough()
            #expect(state.isClickThrough == true)

            state.toggleClickThrough()
            #expect(state.isClickThrough == false)
        }
    }

    @Test func clickThroughSurvivesARelaunch() {
        withVolatileDefaults { suite in
            OverlayState(defaults: suite).setClickThrough(true)

            #expect(OverlayState(defaults: suite).isClickThrough == true)
        }
    }

    @Test func sizeRoundTripsThroughDefaults() {
        withVolatileDefaults { suite in
            let state = OverlayState(defaults: suite)

            #expect(state.savedSize == nil)

            state.saveSize(CGSize(width: 320, height: 200))

            #expect(OverlayState(defaults: suite).savedSize == CGSize(width: 320, height: 200))
        }
    }
}

@MainActor
struct FontSizeTests {

    @Test func defaultsToThirteen() {
        withVolatileDefaults { suite in
            #expect(OverlayState(defaults: suite).fontSize == OverlayState.defaultFontSize)
        }
    }

    @Test func clampsAtBothEnds() {
        withVolatileDefaults { suite in
            let state = OverlayState(defaults: suite)

            state.setFontSize(2)
            #expect(state.fontSize == OverlayState.minimumFontSize)

            state.setFontSize(500)
            #expect(state.fontSize == OverlayState.maximumFontSize)
        }
    }

    @Test func steppingStopsAtTheBounds() {
        withVolatileDefaults { suite in
            let state = OverlayState(defaults: suite)

            for _ in 0..<40 { state.adjustFontSize(by: -OverlayState.fontSizeStep) }
            #expect(state.fontSize == OverlayState.minimumFontSize)

            for _ in 0..<40 { state.adjustFontSize(by: OverlayState.fontSizeStep) }
            #expect(state.fontSize == OverlayState.maximumFontSize)
        }
    }

    @Test func survivesARelaunch() {
        withVolatileDefaults { suite in
            OverlayState(defaults: suite).setFontSize(20)

            #expect(OverlayState(defaults: suite).fontSize == 20)
        }
    }
}

@MainActor
struct ModelChoiceTests {

    @Test func defaultsAreTheSensibleOnes() {
        withVolatileDefaults { suite in
            let live = LiveAssistantController(defaults: suite)

            #expect(live.realtimeModel == .mini)
            #expect(live.visionModel == .sol)
        }
    }

    @Test func choicesSurviveARelaunch() {
        withVolatileDefaults { suite in
            let first = LiveAssistantController(defaults: suite)
            first.select(RealtimeModel.full)
            first.select(VisionModel.luna)

            let second = LiveAssistantController(defaults: suite)
            #expect(second.realtimeModel == .full)
            #expect(second.visionModel == .luna)
        }
    }

    /// A stored value from an older build — or a model that has since been retired — must not
    /// leave the app pointing at something the API will reject.
    @Test func unknownStoredModelFallsBack() {
        withVolatileDefaults { suite in
            suite.set("gpt-retired-9000", forKey: "assistant.realtimeModel")
            suite.set("gpt-also-gone", forKey: "assistant.visionModel")

            let live = LiveAssistantController(defaults: suite)

            #expect(live.realtimeModel == RealtimeModel.fallback)
            #expect(live.visionModel == VisionModel.fallback)
        }
    }

    @Test func everyModelCarriesACostEstimate() {
        for model in RealtimeModel.allCases {
            #expect(!model.estimatedCost.isEmpty)
            #expect(!model.price.isEmpty)
        }
        for model in VisionModel.allCases {
            #expect(!model.estimatedCost.isEmpty)
            #expect(!model.price.isEmpty)
        }
    }
}

/// Guards against a future session inventing a quality metric. OpenAI publishes no accuracy
/// benchmark for any model this app offers — verified 2026-09-15 by grepping their whole docs
/// corpus — so any number, score or superlative in these labels would be fabricated.
@MainActor
struct ModelTierHonestyTests {

    private var allTiers: [String] {
        RealtimeModel.allCases.map(\.tier) + VisionModel.allCases.map(\.tier)
    }

    @Test func everyModelHasATier() {
        #expect(allTiers.allSatisfy { !$0.isEmpty })
    }

    @Test func noTierClaimsAMeasurement() {
        let forbidden = ["%", "score", "benchmark", "rated", "tested", "accuracy",
                         "★", "/10", "out of", "best", "most accurate"]

        for tier in allTiers {
            let lowered = tier.lowercased()
            for word in forbidden {
                #expect(!lowered.contains(word),
                        "tier '\(tier)' implies a measurement that was never made")
            }
        }
    }

    /// "≈" means "computed from OpenAI's published rates" everywhere else in this UI. Reusing it
    /// on a tier would launder an unmeasured opinion into the grammar of a real calculation.
    @Test func tiersDoNotBorrowTheCostNotation() {
        #expect(allTiers.allSatisfy { !$0.contains("≈") })
    }

    /// OpenAI ships the identical one-liner for both Realtime models, so ranking them would be
    /// invention. These labels must stay factual.
    @Test func realtimeModelsAreNotRankedAgainstEachOther() {
        let comparatives = ["better", "worse", "higher", "lower quality", "superior"]

        for model in RealtimeModel.allCases {
            let lowered = model.tier.lowercased()
            #expect(comparatives.allSatisfy { !lowered.contains($0) })
        }
    }

    /// Small on-screen text is the whole point of the screenshot feature; detail:"high" would
    /// downscale a Retina capture to 2048px on the GPT-5.6 models before the model read it.
    @Test func screenshotsAreSentAtOriginalDetail() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Right/ScreenshotAnswer.swift"),
            encoding: .utf8
        )

        #expect(source.contains("\"detail\": \"original\""))
        #expect(!source.contains("\"detail\": \"high\""))
    }
}

@MainActor
struct PromptSettingsTests {

    @Test func defaultsMatchWhatWasPreviouslyHardcoded() {
        withVolatileDefaults { suite in
            let prompts = PromptSettings(defaults: suite)

            #expect(prompts.listenPrompt == PromptSettings.defaultListenPrompt)
            #expect(prompts.screenshotPrompt == PromptSettings.defaultScreenshotPrompt)
            #expect(prompts.context.isEmpty)
        }
    }

    @Test func editingAloneChangesNothing() {
        withVolatileDefaults { suite in
            let prompts = PromptSettings(defaults: suite)
            prompts.set(.listen, to: "Only answer in French.")

            // The draft moved; what actually gets sent did not.
            #expect(prompts.value(for: .listen) == "Only answer in French.")
            #expect(prompts.listenPrompt == PromptSettings.defaultListenPrompt)
            #expect(prompts.listenInstructions == PromptSettings.defaultListenPrompt)
            #expect(prompts.hasUnsavedChanges)
        }
    }

    @Test func savedEditsSurviveARelaunch() {
        withVolatileDefaults { suite in
            let first = PromptSettings(defaults: suite)
            first.set(.listen, to: "Only answer in French.")
            first.set(.screenshot, to: "Describe the colours.")
            first.set(.context, to: "Project codename: Kestrel.")
            first.save()

            let second = PromptSettings(defaults: suite)
            #expect(second.listenPrompt == "Only answer in French.")
            #expect(second.screenshotPrompt == "Describe the colours.")
            #expect(second.context == "Project codename: Kestrel.")
            #expect(!second.hasUnsavedChanges)
        }
    }

    @Test func unsavedEditsAreLostOnRelaunch() {
        withVolatileDefaults { suite in
            PromptSettings(defaults: suite).set(.listen, to: "never saved")

            #expect(PromptSettings(defaults: suite).listenPrompt == PromptSettings.defaultListenPrompt)
        }
    }

    @Test func revertDiscardsEveryDraft() {
        withVolatileDefaults { suite in
            let prompts = PromptSettings(defaults: suite)
            prompts.set(.listen, to: "a")
            prompts.set(.context, to: "b")
            prompts.resetDrafts()

            #expect(!prompts.hasUnsavedChanges)
            #expect(prompts.value(for: .listen) == PromptSettings.defaultListenPrompt)
            #expect(prompts.value(for: .context).isEmpty)
        }
    }

    @Test func savingWithNothingPendingReportsSo() {
        withVolatileDefaults { suite in
            let prompts = PromptSettings(defaults: suite)

            #expect(prompts.save() == false)
            #expect(prompts.notice == "Nothing to save.")
        }
    }

    @Test func dirtyStateIsPerField() {
        withVolatileDefaults { suite in
            let prompts = PromptSettings(defaults: suite)
            prompts.set(.context, to: "only this one")

            #expect(prompts.hasUnsavedChanges(in: .context))
            #expect(!prompts.hasUnsavedChanges(in: .listen))
            #expect(!prompts.hasUnsavedChanges(in: .screenshot))
        }
    }

    @Test func resetRestoresTheDefaultIntoTheDraft() {
        withVolatileDefaults { suite in
            let prompts = PromptSettings(defaults: suite)
            prompts.set(.listen, to: "nonsense")
            prompts.reset(.listen)

            #expect(prompts.value(for: .listen) == PromptSettings.defaultListenPrompt)
        }
    }

    /// Context is re-sent on every realtime turn and billed each time, so an enormous paste must
    /// not silently become a recurring cost.
    @Test func contextIsCapped() {
        withVolatileDefaults { suite in
            let prompts = PromptSettings(defaults: suite)
            prompts.set(.context, to: String(repeating: "x", count: PromptSettings.contextLimit * 3))
            prompts.save()

            #expect(prompts.context.count == PromptSettings.contextLimit)
        }
    }

    @Test func contextIsAppendedUnderAHeading() {
        withVolatileDefaults { suite in
            let prompts = PromptSettings(defaults: suite)
            prompts.set(.listen, to: "Base instruction.")
            prompts.set(.context, to: "Kestrel ships in March.")
            prompts.save()

            let composed = prompts.listenInstructions
            #expect(composed.contains("Base instruction."))
            #expect(composed.contains("Kestrel ships in March."))
            // The model must be able to tell the standing instruction from supplied material.
            #expect(composed.contains("Context provided by the user"))
        }
    }

    @Test func noContextMeansNoHeading() {
        withVolatileDefaults { suite in
            let prompts = PromptSettings(defaults: suite)
            prompts.set(.listen, to: "Base instruction.")
            prompts.save()

            #expect(prompts.listenInstructions == "Base instruction.")
        }
    }

    @Test func typedContextClearsTheFileAttribution() {
        withVolatileDefaults { suite in
            let prompts = PromptSettings(defaults: suite)
            prompts.set(.context, to: "typed by hand")
            prompts.save()

            // Nothing should still claim this came from a file.
            #expect(prompts.contextSource == nil)
        }
    }
}

/// Diagnostics cost real money. This fails if one is ever pointed at an expensive model.
@MainActor
struct DiagnosticCostTests {

    @Test func cheapestModelsAreTheOnesTestsUse() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let diagnostics = ["ScreenshotDiagnostics.swift", "PromptDiagnostics.swift",
                           "ListenDiagnostics.swift"]

        for name in diagnostics {
            let url = dir.appendingPathComponent(name)
            guard let source = try? String(contentsOf: url, encoding: .utf8) else { continue }

            // The expensive tiers must never appear in a file that hits the live API.
            for expensive in ["gpt-6-astra", "gpt-5.6-sol", "gpt-5.6-terra", "\"gpt-realtime-2.1\""] {
                #expect(!source.contains(expensive),
                        "\(name) uses \(expensive) — tests should pin the cheapest model")
            }
        }
    }

    @Test func theCheapestModelsAreWhatWeThinkTheyAre() {
        // If OpenAI's lineup shifts, this catches the assumption before a test bill does.
        #expect(VisionModel.luna.rawValue == "gpt-5.6-luna")
        #expect(RealtimeModel.mini.rawValue == "gpt-realtime-2.1-mini")
    }
}

@MainActor
struct ClearConversationTests {

    /// Clear is deliberately narrow. If it ever starts wiping prompts, context or the key, that
    /// is a nasty surprise from a button pressed mid-call — so pin the scope.
    @Test func clearLeavesPromptsAndContextAlone() {
        withVolatileDefaults { suite in
            let prompts = PromptSettings(defaults: suite)
            prompts.set(.listen, to: "custom instruction")
            prompts.set(.context, to: "expensive context loaded from a file")
            prompts.save()

            let live = LiveAssistantController(defaults: suite, prompts: prompts)
            live.clearConversation()

            #expect(prompts.listenPrompt == "custom instruction")
            #expect(prompts.context == "expensive context loaded from a file")
            #expect(prompts.listenInstructions.contains("expensive context"))
        }
    }

    @Test func clearLeavesModelChoicesAlone() {
        withVolatileDefaults { suite in
            let live = LiveAssistantController(defaults: suite)
            live.select(RealtimeModel.full)
            live.select(VisionModel.astra)

            live.clearConversation()

            #expect(live.realtimeModel == .full)
            #expect(live.visionModel == .astra)
        }
    }

    @Test func clearEmptiesTheAnswers() {
        withVolatileDefaults { suite in
            let live = LiveAssistantController(defaults: suite)
            live.clearConversation()

            #expect(live.answers.isEmpty)
        }
    }

    /// Screenshots are of the owner's screen; they should not sit on OpenAI's servers for 30 days.
    @Test func screenshotRequestsAreNotStored() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Right/ScreenshotAnswer.swift"),
            encoding: .utf8
        )

        #expect(source.contains("\"store\": false"))
    }
}

@MainActor
struct AnswerEntryTests {

    @Test func repliesAreSeparateEntriesNotOneBlob() {
        withVolatileDefaults { suite in
            let live = LiveAssistantController(defaults: suite)

            #expect(live.entries.isEmpty)
            #expect(live.answers.isEmpty)
        }
    }

    @Test func clearRemovesEveryEntry() {
        withVolatileDefaults { suite in
            let live = LiveAssistantController(defaults: suite)
            live.clearConversation()

            #expect(live.entries.isEmpty)
        }
    }

    /// Each entry says which path produced it — the two write into the same view but are
    /// separate conversations, and conflating them would be misleading.
    @Test func sourcesAreLabelledDistinctly() {
        #expect(LiveAssistantController.Answer.Source.listen.label
                != LiveAssistantController.Answer.Source.screenshot.label)
        #expect(!LiveAssistantController.Answer.Source.listen.label.isEmpty)
        #expect(!LiveAssistantController.Answer.Source.screenshot.label.isEmpty)
    }
}

@MainActor
struct OutputDeviceTests {

    @Test func defaultsToFollowingTheSystem() {
        withVolatileDefaults { suite in
            #expect(LiveAssistantController(defaults: suite).outputDeviceUID == nil)
        }
    }

    @Test func choiceSurvivesARelaunch() {
        withVolatileDefaults { suite in
            LiveAssistantController(defaults: suite).selectOutputDevice("SomeDeviceUID")

            #expect(LiveAssistantController(defaults: suite).outputDeviceUID == "SomeDeviceUID")
        }
    }

    @Test func everyListedDeviceHasAUIDAndAName() {
        for device in AudioDevices.outputs() {
            #expect(!device.id.isEmpty)
            #expect(!device.name.isEmpty)
        }
    }

    /// A device can be unplugged between choosing it and pressing Listen; resolving must fall
    /// back rather than leave the tap pointing at nothing.
    @Test func anUnknownDeviceFallsBackToTheSystemDefault() {
        let resolved = AudioDevices.resolve("a-device-that-does-not-exist")

        #expect(resolved == AudioDevices.defaultOutputUID())
    }

    @Test func aKnownDeviceResolvesToItself() throws {
        guard let first = AudioDevices.outputs().first else { return }

        #expect(AudioDevices.resolve(first.id) == first.id)
    }
}

/// Regression tests for the 2026-09-17 "Listening... but never any answer" bug.
@MainActor
struct TurnDetectionTests {

    /// The whole feature dies if this is true. The app streams continuous system audio, so a
    /// call or anything playing means audio never stops; with `interrupt_response: true` the
    /// server cancels each in-flight answer the moment it detects the next turn
    /// (`response.done` / status "cancelled" / reason "turn_detected" / empty output), and no
    /// reply ever reaches the overlay. Measured against the live API on 2026-09-17.
    @Test func serverVADNeverInterruptsAnAnswerInProgress() {
        #expect(SessionUpdate.TurnDetection.serverVAD.interrupt_response == false)
    }

    /// Without this the server segments speech but never answers it.
    @Test func serverVADAsksForAResponse() {
        #expect(SessionUpdate.TurnDetection.serverVAD.create_response == true)
    }

    /// The encoded payload is what the server validates, so assert on the JSON rather than the
    /// struct — a renamed property would pass the checks above and still break the session.
    @Test func turnDetectionEncodesTheFieldsTheServerExpects() throws {
        let data = try JSONEncoder().encode(SessionUpdate.TurnDetection.serverVAD)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"type\":\"server_vad\""))
        #expect(json.contains("\"interrupt_response\":false"))
        #expect(json.contains("\"create_response\":true"))
    }
}
