import AppKit

@MainActor
enum UninstallExit {
    /// Only called after removal succeeds. A SwiftUI sheet with interactive
    /// dismissal disabled can veto Quit before AppKit asks the app delegate.
    static func finish() {
        let app = NSApplication.shared
        for window in app.windows {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
        }
        app.terminate(nil)
    }
}
