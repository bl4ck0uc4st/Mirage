import AppKit
import SwiftUI

// Run as a separate macOS process. This only tests the final Quit request.
// No installed app, file operation, login item or privacy reset is involved.
@MainActor
private struct ProgressHost: View {
    private final class Presentation: ObservableObject {
        @Published var visible = false
    }
    @ObservedObject private var sheet = Presentation()

    var body: some View {
        Text("Test window")
            .frame(width: 640, height: 520)
            .onAppear { sheet.visible = true }
            .sheet(isPresented: $sheet.visible) {
                ProgressView("Uninstalling Mirage…")
                    .frame(width: 572, height: 492)
                    .interactiveDismissDisabled()
                    .task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(800))
                        guard NSApp.windows.contains(where: { $0.attachedSheet != nil }) else {
                            print("Failed to present the test sheet.")
                            exit(2)
                        }
                        UninstallExit.finish()
                    }
            }
    }
}

@main @MainActor
private final class UninstallExitCheck: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = UninstallExitCheck()
        app.delegate = delegate
        DispatchQueue.global().asyncAfter(deadline: .now() + 6) {
            print("The progress sheet blocked Quit.")
            exit(1)
        }
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window = host
        host.contentView = NSHostingView(rootView: ProgressHost())
        host.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 3)
        host.isReleasedWhenClosed = false
        host.ignoresMouseEvents = true
        host.orderBack(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard sender.windows.allSatisfy({ $0.attachedSheet == nil }) else { exit(3) }
        print("Progress sheet closed before Quit.")
        return .terminateNow
    }
}
