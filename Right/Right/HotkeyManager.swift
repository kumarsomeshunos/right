import AppKit
import Carbon.HIToolbox

/// Registers system-wide hotkeys through Carbon.
///
/// Carbon rather than `NSEvent.addGlobalMonitorForEvents` because global NSEvent monitors
/// require Accessibility (TCC) permission — a system prompt at first launch and a permanent
/// entry in System Settings → Privacy & Security. `RegisterEventHotKey` needs no permission
/// and works inside the App Sandbox, which keeps this app's footprint at zero.
@MainActor
final class HotkeyManager {

    enum Action: UInt32, CaseIterable {
        case increaseOpacity = 1
        case decreaseOpacity = 2
        case toggleVisibility = 3
        case quit = 4
        case toggleClickThrough = 5
        case toggleListening = 6
        case askAboutScreen = 7
        case increaseFontSize = 8
        case decreaseFontSize = 9
        case clearConversation = 10

        var keyCode: UInt32 {
            switch self {
            case .increaseOpacity: return UInt32(kVK_ANSI_Equal)
            case .decreaseOpacity: return UInt32(kVK_ANSI_Minus)
            case .toggleVisibility: return UInt32(kVK_ANSI_Backslash)
            case .quit: return UInt32(kVK_ANSI_Q)
            case .toggleClickThrough: return UInt32(kVK_ANSI_T)
            case .toggleListening: return UInt32(kVK_ANSI_L)
            case .askAboutScreen: return UInt32(kVK_ANSI_S)
            case .increaseFontSize: return UInt32(kVK_ANSI_RightBracket)
            case .decreaseFontSize: return UInt32(kVK_ANSI_LeftBracket)
            case .clearConversation: return UInt32(kVK_ANSI_K)
            }
        }

        var shortcutDescription: String {
            switch self {
            case .increaseOpacity: return "⌥⌘="
            case .decreaseOpacity: return "⌥⌘-"
            case .toggleVisibility: return "⌥⌘\\"
            case .quit: return "⌥⌘Q"
            case .toggleClickThrough: return "⌥⌘T"
            case .toggleListening: return "⌥⌘L"
            case .askAboutScreen: return "⌥⌘S"
            case .increaseFontSize: return "⌥⌘]"
            case .decreaseFontSize: return "⌥⌘["
            case .clearConversation: return "⌥⌘K"
            }
        }
    }

    /// Actions whose hotkey could not be registered — almost always a conflict with a shortcut
    /// another app or the system already owns.
    private(set) var failedRegistrations: [Action] = []

    private let onAction: (Action) -> Void
    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?

    /// 'RGHT' — distinguishes this app's hotkeys from any other app's.
    private static let signature: OSType = 0x5247_4854
    private static let modifiers = UInt32(optionKey | cmdKey)

    init(onAction: @escaping (Action) -> Void) {
        self.onAction = onAction
        installEventHandler()
        registerAll()
    }

    deinit {
        for ref in hotKeyRefs {
            UnregisterEventHotKey(ref)
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    /// Called from the Carbon callback below, which the application event target delivers on
    /// the main thread.
    fileprivate func dispatch(_ action: Action) {
        onAction(action)
    }

    // MARK: - Setup

    private func installEventHandler() {
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        InstallEventHandler(
            GetApplicationEventTarget(),
            hotKeyEventHandler,
            1,
            &spec,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
    }

    private func registerAll() {
        for action in Action.allCases {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)

            let status = RegisterEventHotKey(
                action.keyCode,
                Self.modifiers,
                id,
                GetApplicationEventTarget(),
                0,
                &ref
            )

            if status == noErr, let ref {
                hotKeyRefs.append(ref)
            } else {
                failedRegistrations.append(action)
            }
        }
    }
}

/// C callback for Carbon hotkey events. Captures nothing, so it converts to a function
/// pointer; the manager arrives through `userData`.
private let hotKeyEventHandler: EventHandlerUPP = { _, event, userData in
    guard let event, let userData else {
        return OSStatus(eventNotHandledErr)
    }

    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )

    guard status == noErr, let action = HotkeyManager.Action(rawValue: hotKeyID.id) else {
        return OSStatus(eventNotHandledErr)
    }

    // The application event target delivers on the main thread, so this is an assertion of an
    // existing fact rather than a hop.
    MainActor.assumeIsolated {
        Unmanaged<HotkeyManager>.fromOpaque(userData)
            .takeUnretainedValue()
            .dispatch(action)
    }

    return noErr
}
