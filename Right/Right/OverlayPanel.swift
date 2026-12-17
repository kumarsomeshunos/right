import AppKit

/// The overlay window: always on top, invisible to screen capture, draggable, and unable to
/// steal focus from whatever app is being shared.
///
/// Every flag below is load-bearing. Each one has a comment because removing any of them
/// breaks a behaviour that is not obvious from the code alone.
final class OverlayPanel: NSPanel {

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            // .borderless removes the title bar so only the SwiftUI content is drawn.
            // .nonactivatingPanel is what keeps the frontmost app frontmost when the overlay
            // is clicked. A normal window would deactivate the app being demonstrated — the
            // exact tell this app exists to avoid.
            // .resizable lets the edges be dragged even though the panel is borderless; the
            // SwiftUI grip in the bottom-right corner is the discoverable version of the same.
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )

        // THE feature. Tells the WindowServer this window's backing store may not be read by
        // another process. Enforcement is in the compositor, below the app layer, so one
        // property covers ScreenCaptureKit (Zoom/Meet/Teams), the legacy CGWindowList path,
        // and screencapture / Cmd-Shift-5 alike.
        //
        // Never remove this, never make it conditional. Without it the app has no purpose.
        sharingType = .none

        // Above normal windows, below system UI like the menu bar.
        level = .floating

        collectionBehavior = [
            .canJoinAllSpaces,      // follows the user across Spaces instead of staying behind
            .stationary,            // does not slide around during Mission Control
            .fullScreenAuxiliary,   // can sit above a full-screen app
            .ignoresCycle           // stays out of Cmd-` window cycling
        ]

        // A clear, shadowless window so the SwiftUI view draws the entire visible shape.
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false

        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true   // only takes key status when a control actually needs it
        hidesOnDeactivate = false       // stays put when another app comes forward
        isMovableByWindowBackground = true  // drag from anywhere on the overlay
        isReleasedWhenClosed = false    // the panel is ordered out, never deallocated
        animationBehavior = .none       // no fade on show/hide

        minSize = ScreenPositioner.minimumSize
    }

    /// Click-through is window-wide: AppKit offers no way to keep part of a window live while
    /// the rest passes events through. While this is on the overlay's own controls are
    /// unreachable, which is why `⌥⌘T` exists and why the shortcut is shown on the overlay.
    func setClickThrough(_ enabled: Bool) {
        ignoresMouseEvents = enabled
    }

    /// A borderless panel refuses key status by default, which would stop the opacity slider
    /// from receiving input. Because the style mask is non-activating, becoming key here still
    /// does not activate the app or disturb the frontmost one.
    override var canBecomeKey: Bool { true }
}
