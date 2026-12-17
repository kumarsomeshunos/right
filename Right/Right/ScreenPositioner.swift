import CoreGraphics

/// Pure frame maths for placing the overlay. No AppKit, no window — so it unit-tests directly.
///
/// All rectangles are Cocoa screen coordinates: origin bottom-left, y increasing upward.
/// Callers must pass a screen's `visibleFrame`, never its `frame` — `frame` ignores the menu
/// bar and the Dock, which would push the overlay underneath them.
enum ScreenPositioner {

    /// Gap between the overlay and the edges of the visible area.
    static let margin: CGFloat = 16

    /// Origin that places `size` in the top-right corner of `visibleFrame`, inset by `margin`.
    static func topRightOrigin(
        for size: CGSize,
        in visibleFrame: CGRect,
        margin: CGFloat = margin
    ) -> CGPoint {
        CGPoint(
            x: visibleFrame.maxX - size.width - margin,
            y: visibleFrame.maxY - size.height - margin
        )
    }

    /// Smallest the overlay may be resized to. Driven by the top bar in its widest state:
    /// Listen, screenshot, the model menu, the click-through pill showing "Pass-through ⌥⌘T",
    /// and quit — plus room for a couple of lines of answer beneath.
    static let minimumSize = CGSize(width: 300, height: 130)

    /// Constrains a requested size to the minimum and to what the screen can show.
    static func clampedSize(_ size: CGSize, in visibleFrame: CGRect) -> CGSize {
        CGSize(
            width: min(max(size.width, minimumSize.width), visibleFrame.width),
            height: min(max(size.height, minimumSize.height), visibleFrame.height)
        )
    }

    /// Nudges `origin` so a window of `size` stays fully inside `visibleFrame`.
    ///
    /// Used after a drag and whenever the screen layout changes — a monitor being unplugged
    /// can otherwise strand the overlay off-screen, where an app with no Dock icon offers no
    /// way to retrieve it.
    static func clamped(origin: CGPoint, size: CGSize, in visibleFrame: CGRect) -> CGPoint {
        // When the window is larger than the visible area the lower and upper bounds cross.
        // Pin to the bottom-left of the visible area rather than producing an inverted range.
        let maxX = max(visibleFrame.minX, visibleFrame.maxX - size.width)
        let maxY = max(visibleFrame.minY, visibleFrame.maxY - size.height)

        return CGPoint(
            x: min(max(origin.x, visibleFrame.minX), maxX),
            y: min(max(origin.y, visibleFrame.minY), maxY)
        )
    }
}
