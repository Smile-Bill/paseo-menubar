import AppKit
import PaseoIconCore

/// The app. The tray — a status item and the panel beneath it — is owned by
/// `TrayPanelController`; this is only the process around it. No dock icon,
/// no free-standing window: the panel belongs to the status item and closes
/// when it resigns key.
@main
enum PaseoIconMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The object graph's root: the store, the fleet, the view model.
    private let coordinator = AppCoordinator()
    /// Set up once the fleet is started; owns the status item and the panel.
    private var tray: TrayPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No dock icon; this app is the menu bar item. The bundle sets
        // LSUIElement too, but `swift run` has no Info.plist.
        NSApplication.shared.setActivationPolicy(.accessory)

        // A second copy would put a second item in the menu bar, both reading
        // the same registry. The bundle id is the lock.
        if isAlreadyRunning() {
            NSApplication.shared.terminate(nil)
            return
        }

        do {
            try TrayIcons.preflight()
        } catch {
            // No icon means no visible item at all: nothing to click, nothing
            // to quit. Say so and exit rather than running invisibly.
            let alert = NSAlert()
            alert.messageText = L10n.text("Paseo Icon — failed to start")
            alert.informativeText = errorText(error)
            // An accessory app is not frontmost, so without this the alert can
            // open behind every other window while the main thread sits in its
            // modal loop: no menu bar item, nothing to click, nothing to quit.
            NSApp.activate()
            alert.runModal()
            NSApplication.shared.terminate(nil)
        }

        coordinator.start()
        tray = TrayPanelController(coordinator: coordinator)
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.stop()
    }

    private func isAlreadyRunning() -> Bool {
        guard let bundleId = Bundle.main.bundleIdentifier else { return false }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            .contains { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    }
}
