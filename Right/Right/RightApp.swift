import SwiftUI

@main
struct RightApp: App {

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The overlay is an AppKit panel built by AppDelegate, because SwiftUI scenes cannot
        // set sharingType, window level, or the non-activating style this app depends on.
        // `Settings` is used here only because it is the one scene type that opens no window
        // at launch — an empty WindowGroup would put a stray, capturable window on screen.
        Settings {
            EmptyView()
        }
    }
}
