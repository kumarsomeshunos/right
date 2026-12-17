import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private static let panelSize = CGSize(width: 280, height: 120)

    private let state = OverlayState()
    private let live = LiveAssistantController()
    private var panel: OverlayPanel?
    private var hotkeys: HotkeyManager?
    private var cancellables: Set<AnyCancellable> = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Accessory policy before launch finishes, so no Dock icon ever appears — not even for
        // a frame. A Dock icon and a menu bar are captured normally and would reveal the app
        // during a full-screen share even though the overlay itself stays hidden.
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let panel = makePanel()
        self.panel = panel
        panel.orderFront(nil)

        hotkeys = HotkeyManager { [weak self] action in
            self?.perform(action)
        }
        reportHotkeyFailures()

        // Mirror click-through onto the window. Driven from state so the hotkey, the top-bar
        // button, and the persisted value all go through one path.
        state.$isClickThrough
            .sink { [weak panel] enabled in panel?.setClickThrough(enabled) }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(panelMoved),
            name: NSWindow.didMoveNotification,
            object: panel
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(panelResized),
            name: NSWindow.didResizeNotification,
            object: panel
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        live.stop()
    }

    // MARK: - Panel

    private func makePanel() -> OverlayPanel {
        let visibleFrame = Self.currentVisibleFrame()
        let size = ScreenPositioner.clampedSize(
            state.savedSize ?? Self.panelSize,
            in: visibleFrame
        )

        // Reuse the last position if there is one, clamped in case the display layout changed
        // while the app was closed. Otherwise open in the top-right corner.
        let origin: CGPoint
        if let saved = state.savedOrigin {
            origin = ScreenPositioner.clamped(origin: saved, size: size, in: visibleFrame)
        } else {
            origin = ScreenPositioner.topRightOrigin(for: size, in: visibleFrame)
        }

        let panel = OverlayPanel(contentRect: NSRect(origin: origin, size: size))

        let actions = OverlayActions(
            quit: { NSApp.terminate(nil) },
            currentSize: { [weak panel] in panel?.frame.size ?? size },
            resize: { [weak self] requested in self?.resizePanel(to: requested) }
        )

        let hosting = NSHostingView(
            rootView: OverlayView(state: state, live: live, actions: actions)
        )
        // Empty sizingOptions stops SwiftUI from driving the window's size. Without this the
        // view's `maxHeight: .infinity` propagates outward and the panel adopts the view's
        // fitting height instead of the frame set above.
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        return panel
    }

    private static func currentVisibleFrame() -> CGRect {
        // NSScreen.main is the screen holding the key window, which for an accessory app may
        // be nothing at all — fall back to the first attached screen.
        (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    }

    // MARK: - Actions

    private func perform(_ action: HotkeyManager.Action) {
        switch action {
        case .increaseOpacity:
            state.adjustOpacity(by: OverlayState.opacityStep)
        case .decreaseOpacity:
            state.adjustOpacity(by: -OverlayState.opacityStep)
        case .toggleVisibility:
            toggleVisibility()
        case .toggleClickThrough:
            state.toggleClickThrough()
        case .toggleListening:
            live.toggle()
        case .askAboutScreen:
            live.askAboutScreen()
        case .increaseFontSize:
            state.adjustFontSize(by: OverlayState.fontSizeStep)
        case .decreaseFontSize:
            state.adjustFontSize(by: -OverlayState.fontSizeStep)
        case .clearConversation:
            live.clearConversation()
        case .quit:
            NSApp.terminate(nil)
        }
    }

    private func toggleVisibility() {
        guard let panel else { return }

        // Order in and out rather than creating and destroying the window. Recreating it would
        // re-run the sharingType configuration, and a bug on that path could briefly put a
        // capturable window on screen.
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.orderFront(nil)
        }
    }

    private func reportHotkeyFailures() {
        guard let failed = hotkeys?.failedRegistrations, !failed.isEmpty else { return }

        let list = failed.map(\.shortcutDescription).joined(separator: " ")
        state.hotkeyWarning = "Unavailable: \(list)"
    }

    // MARK: - Screen changes

    /// Resizes the panel while keeping its top-left corner fixed, which is what a bottom-right
    /// grip should do. Cocoa's origin is bottom-left, so the origin has to move as height grows.
    private func resizePanel(to requested: CGSize) {
        guard let panel else { return }

        let size = ScreenPositioner.clampedSize(requested, in: Self.currentVisibleFrame())
        let top = panel.frame.maxY

        panel.setFrame(
            NSRect(
                x: panel.frame.minX,
                y: top - size.height,
                width: size.width,
                height: size.height
            ),
            display: true
        )
    }

    @objc private func panelResized() {
        guard let panel else { return }
        state.saveSize(panel.frame.size)
    }

    @objc private func panelMoved() {
        guard let panel else { return }
        state.saveOrigin(panel.frame.origin)
    }

    @objc private func screenParametersChanged() {
        guard let panel else { return }

        // A monitor being unplugged or a resolution change can leave the overlay off-screen,
        // where an app with no Dock icon gives no way to retrieve it.
        let corrected = ScreenPositioner.clamped(
            origin: panel.frame.origin,
            size: panel.frame.size,
            in: Self.currentVisibleFrame()
        )

        guard corrected != panel.frame.origin else { return }
        panel.setFrameOrigin(corrected)
        state.saveOrigin(corrected)
    }
}
