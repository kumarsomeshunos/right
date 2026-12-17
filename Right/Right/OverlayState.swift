import Combine
import Foundation

/// The small slice of `UserDefaults` that `OverlayState` needs. `UserDefaults` already has
/// all three members, so it conforms without any implementation, and tests can substitute an
/// in-memory store instead of writing a real plist into the app container.
protocol OverlayStore: AnyObject {
    func object(forKey key: String) -> Any?
    func bool(forKey key: String) -> Bool
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: OverlayStore {}

/// Shared, observable state for the overlay window.
///
/// Persisted through an injected `OverlayStore` so the overlay returns the way it was left,
/// and so tests can run entirely in memory.
@MainActor
final class OverlayState: ObservableObject {

    /// Opacity floor. The overlay must never be fully transparent: with no Dock icon and no
    /// menu bar item, an invisible window is effectively unrecoverable — the only way back
    /// would be Activity Monitor.
    static let minimumOpacity: Double = 0.1
    static let maximumOpacity: Double = 1.0

    /// Step applied by the increase/decrease hotkeys.
    static let opacityStep: Double = 0.1

    @Published var text: String
    @Published private(set) var opacity: Double

    /// When true the overlay ignores all mouse events and clicks land on whatever is beneath
    /// it. Window-wide: while this is on, the overlay's own controls are unreachable too, so
    /// the click-through hotkey is the only way back.
    @Published private(set) var isClickThrough: Bool

    /// Inverts the overlay: white surfaces with black text instead of the reverse.
    @Published private(set) var isLightTheme: Bool

    /// Text size for the overlay body. Clamped so the controls always have room.
    @Published private(set) var fontSize: Double

    /// Set when a global hotkey could not be registered. Surfaced in the overlay's hover
    /// controls — a silently dead hotkey on an app with no Dock icon is close to unrecoverable.
    @Published var hotkeyWarning: String?

    private let defaults: OverlayStore

    init(defaults: OverlayStore = UserDefaults.standard) {
        self.defaults = defaults
        self.text = Self.placeholders.randomElement() ?? "Right"

        let stored = defaults.object(forKey: Key.opacity) as? Double
        self.opacity = Self.clamp(stored ?? 0.85)
        self.isClickThrough = defaults.bool(forKey: Key.clickThrough)
        self.isLightTheme = (defaults.object(forKey: Key.lightTheme) as? Bool) ?? true
        let storedSize = defaults.object(forKey: Key.fontSize) as? Double
        self.fontSize = Self.clampFontSize(storedSize ?? Self.defaultFontSize)
    }

    // MARK: - Click-through

    func setClickThrough(_ enabled: Bool) {
        guard enabled != isClickThrough else { return }
        isClickThrough = enabled
        defaults.set(enabled, forKey: Key.clickThrough)
    }

    func toggleClickThrough() {
        setClickThrough(!isClickThrough)
    }

    // MARK: - Opacity

    func setOpacity(_ value: Double) {
        let clamped = Self.clamp(value)
        guard clamped != opacity else { return }
        opacity = clamped
        defaults.set(clamped, forKey: Key.opacity)
    }

    func adjustOpacity(by delta: Double) {
        setOpacity(opacity + delta)
    }

    // MARK: - Theme

    func setLightTheme(_ light: Bool) {
        guard light != isLightTheme else { return }
        isLightTheme = light
        defaults.set(light, forKey: Key.lightTheme)
    }

    func toggleTheme() {
        setLightTheme(!isLightTheme)
    }

    // MARK: - Font size

    static let minimumFontSize: Double = 10
    static let maximumFontSize: Double = 32
    static let defaultFontSize: Double = 13
    static let fontSizeStep: Double = 2

    func setFontSize(_ value: Double) {
        let clamped = Self.clampFontSize(value)
        guard clamped != fontSize else { return }
        fontSize = clamped
        defaults.set(clamped, forKey: Key.fontSize)
    }

    func adjustFontSize(by delta: Double) {
        setFontSize(fontSize + delta)
    }

    static func clampFontSize(_ value: Double) -> Double {
        min(max(value, minimumFontSize), maximumFontSize)
    }

    /// Pure and testable without a window.
    static func clamp(_ value: Double) -> Double {
        min(max(value, minimumOpacity), maximumOpacity)
    }

    // MARK: - Position

    /// Last position the overlay was dragged to, if any.
    var savedOrigin: CGPoint? {
        guard
            let x = defaults.object(forKey: Key.originX) as? Double,
            let y = defaults.object(forKey: Key.originY) as? Double
        else { return nil }
        return CGPoint(x: x, y: y)
    }

    func saveOrigin(_ origin: CGPoint) {
        defaults.set(Double(origin.x), forKey: Key.originX)
        defaults.set(Double(origin.y), forKey: Key.originY)
    }

    // MARK: - Size

    /// Size the overlay was last resized to, if any.
    var savedSize: CGSize? {
        guard
            let w = defaults.object(forKey: Key.width) as? Double,
            let h = defaults.object(forKey: Key.height) as? Double
        else { return nil }
        return CGSize(width: w, height: h)
    }

    func saveSize(_ size: CGSize) {
        defaults.set(Double(size.width), forKey: Key.width)
        defaults.set(Double(size.height), forKey: Key.height)
    }

    // MARK: - Private

    private enum Key {
        static let opacity = "overlay.opacity"
        static let originX = "overlay.originX"
        static let originY = "overlay.originY"
        static let width = "overlay.width"
        static let height = "overlay.height"
        static let clickThrough = "overlay.clickThrough"
        static let fontSize = "overlay.fontSize"
        static let lightTheme = "overlay.lightTheme"
    }

    /// Placeholder content. The window behaviour is the product; the text is a stand-in.
    private static let placeholders = [
        "The quiet part stays quiet.",
        "Visible here. Absent there.",
        "Nothing to see on the other side.",
        "This line never leaves the glass.",
        "Present on the display, missing from the stream."
    ]
}
