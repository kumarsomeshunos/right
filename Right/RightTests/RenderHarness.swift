import AppKit
import SwiftUI
import Testing
@testable import Right

/// Visual-inspection harness. Writes PNGs of `OverlayView` to `tmp/render/` in the app
/// container.
///
/// This exists because the overlay cannot be screenshotted: `sharingType = .none` means any
/// screen capture of it comes back empty, which is the feature working as intended.
/// `ImageRenderer` rasterises the view directly and bypasses the window server, so it is the
/// only way to actually look at the layout.
///
/// It asserts nothing beyond "rendering succeeded" — it is a diagnostic, not a test.
///
/// Known limitation: `ImageRenderer` cannot rasterise an interactive `Menu`, so the model picker
/// shows as a yellow missing-symbol placeholder in these PNGs. That is the renderer, not a broken
/// icon — every symbol used was checked against `NSImage(systemSymbolName:)`.
private final class RenderStore: OverlayStore {
    private var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

@MainActor
struct RenderHarness {

    /// A controller carrying a couple of presets, so the editor renders with chips present.
    static func assistant(showingEditor: Bool) -> LiveAssistantController {
        let store = RenderStore()
        let live = LiveAssistantController(defaults: store)
        if showingEditor {
            live.prompts.set(.listen, to: "Answer in one short sentence.")
            live.prompts.savePreset(named: "Terse", for: .listen)
            live.prompts.savePreset(named: "Detailed", for: .listen)
        }
        return live
    }

    @Test func renderOverlayStates() throws {
        let short = "Nothing to see on the other side."
        let long = "Nothing to see on the other side. This is a considerably longer placeholder line that wraps across several lines, so we can see whether it collides with the bar above it."

        let cases: [(name: String, size: CGSize, opacity: Double, through: Bool, light: Bool, editor: Bool, keyEditor: Bool, text: String, backdrop: NSColor)] = [
            ("1-light",        CGSize(width: 380, height: 180), 0.90, false, true,  false, false, short, .systemTeal),
            ("2-dark",         CGSize(width: 380, height: 180), 0.90, false, false, false, false, short, .systemTeal),
            ("3-minimum",      CGSize(width: 300, height: 130), 0.90, false, true,  false, false, short, .white),
            ("4-editor",       CGSize(width: 420, height: 260), 0.95, false, true,  true,  false, short, .systemTeal),
            ("5-key",          CGSize(width: 420, height: 200), 0.95, false, true,  false, true,  short, .systemTeal),
            ("6-key-minimum",  CGSize(width: 300, height: 130), 0.95, false, true,  false, true,  short, .systemTeal),
            ("7-key-dark",     CGSize(width: 420, height: 200), 0.95, false, false, false, true,  short, .systemTeal),
        ]

        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("render")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        for c in cases {
            let state = OverlayState(defaults: RenderStore())
            state.text = c.text
            state.setOpacity(c.opacity)
            state.setClickThrough(c.through)
            state.setLightTheme(c.light)

            let view = ZStack {
                Color(nsColor: c.backdrop)
                OverlayView(
                    state: state,
                    live: RenderHarness.assistant(showingEditor: c.editor),
                    actions: OverlayActions(quit: {}, currentSize: { c.size }, resize: { _ in }),
                    showsPromptEditorInitially: c.editor,
                    showsKeyEditorInitially: c.keyEditor
                )
                .frame(width: c.size.width, height: c.size.height)
            }
            .frame(width: c.size.width + 40, height: c.size.height + 40)

            let renderer = ImageRenderer(content: view)
            renderer.scale = 2

            guard let image = renderer.nsImage,
                  let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else {
                Issue.record("failed to rasterise \(c.name)")
                continue
            }
            try png.write(to: dir.appendingPathComponent("\(c.name).png"))
        }

        #expect(FileManager.default.fileExists(atPath: dir.path))
    }
}
