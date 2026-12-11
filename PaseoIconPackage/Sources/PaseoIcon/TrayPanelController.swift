import AppKit
import PaseoIconCore
import SwiftUI

/// The tray: a status item and the panel beneath it, owned outright.
///
/// This replaced `MenuBarExtra`, whose window grows with its content and
/// never shrinks — a shape at war with a panel whose height tracks its rows,
/// and which three imperative fixes lost to. Here one object writes the
/// window's frame from one number: the height SwiftUI measured for the rows,
/// clamped to the cap. The system is never asked to size this window, so
/// there is no second writer to race.
@MainActor
final class TrayPanelController: NSObject, NSWindowDelegate {
    private let coordinator: AppCoordinator
    private let statusItem: NSStatusItem
    private let panel: NSPanel
    private var eventMonitors: [Any] = []
    private var activeObservers: [NSObjectProtocol] = []
    /// The rows' measured height, as last reported by the content.
    private var contentHeight: CGFloat = 0

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = statusItem

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: MenuMetrics.width, height: 80),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.hasShadow = true
        panel.becomesKeyOnlyIfNeeded = false
        self.panel = panel

        super.init()

        panel.delegate = self

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePanel)
            button.sendAction(on: [.leftMouseUp])
        }

        let hosting = NSHostingView(rootView: PanelRootView(coordinator: coordinator) { [weak self] height in
            self?.applyContentHeight(height)
        })
        hosting.autoresizingMask = [.width, .height]
        hosting.setFrameSize(NSSize(width: MenuMetrics.width, height: 80))
        // The material background SwiftUI draws is translucent over a clear
        // window, so the rounding has to come from the layer — a borderless
        // panel has no chrome of its own to inherit the shape from, and a
        // square one reads as a defect next to every other menu bar panel.
        hosting.wantsLayer = true
        hosting.layer?.cornerRadius = 12
        hosting.layer?.masksToBounds = true
        panel.contentView = hosting

        coordinator.menuBarDisplay.onUpdate = { [weak self] in self?.refreshStatusItem() }
        refreshStatusItem()
        coordinator.requestHidePanel = { [weak self] in self?.hidePanel() }

        // Debug affordance for headless verification: PASEO_DEBUG_AUTOPEN
        // opens the panel without a click, so a build can be exercised from
        // a terminal.
        if ProcessInfo.processInfo.environment["PASEO_DEBUG_AUTOPEN"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.showPanel() }
        }
    }

    // MARK: - Status item

    private func refreshStatusItem() {
        let display = coordinator.menuBarDisplay
        guard let button = statusItem.button else { return }
        button.image = display.image
        button.setAccessibilityLabel(display.accessibilityLabel)
        button.setAccessibilityValue(display.accessibilityValue)
        button.toolTip = display.helpText
    }

    @objc private func togglePanel() {
        if panel.isVisible { hidePanel() } else { showPanel() }
    }

    // MARK: - Panel

    private func showPanel() {
        positionPanel()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        coordinator.setPanelVisible(true)
        startMonitors()
    }

    func hidePanel() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        coordinator.setPanelVisible(false)
        stopMonitors()
    }

    /// The measured rows' height has changed. The panel is the only writer of
    /// its own frame, so this is a plain assignment — no clamp dance, no
    /// second writer to race, top edge pinned under the status item.
    private func applyContentHeight(_ height: CGFloat) {
        guard abs(contentHeight - height) > 0.5 else { return }
        contentHeight = height
        if panel.isVisible { positionPanel() }
    }

    /// Pins the panel's top edge just below the status item, centred on it,
    /// sized to the measured height clamped to the cap.
    private func positionPanel() {
        guard let button = statusItem.button, let buttonWindow = button.window,
              let screen = buttonWindow.screen ?? NSScreen.main else { return }
        let buttonFrame = buttonWindow.convertToScreen(button.bounds)
        let height = max(min(contentHeight, MenuMetrics.maxHeight), 1)
        let size = NSSize(width: MenuMetrics.width, height: height)
        let visible = screen.visibleFrame
        var x = buttonFrame.midX - size.width / 2
        x = max(visible.minX + 4, min(x, visible.maxX - size.width - 4))
        let y = max(buttonFrame.minY - 6 - size.height, visible.minY + 4)
        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
    }

    // MARK: - Dismissal

    private func startMonitors() {
        // Clicks outside the panel and its status item close it, the way a
        // menu closes. The global monitor only sees other apps' clicks — the
        // status item belongs to this app, so its own action toggles.
        let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp]) { [weak self] _ in
            self?.hidePanel()
        }
        let key = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event } // Escape closes, as menus do.
            self?.hidePanel()
            return nil
        }
        let deactivated = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.hidePanel()
        }
        eventMonitors = [outside, key]
        activeObservers = [deactivated]
    }

    private func stopMonitors() {
        eventMonitors.forEach { NSEvent.removeMonitor($0) }
        eventMonitors = []
        activeObservers.forEach { NotificationCenter.default.removeObserver($0) }
        activeObservers = []
    }

    func windowDidResignKey(_ notification: Notification) {
        hidePanel()
    }
}

/// The panel's content, wired to the height the controller sizes the window
/// with. Measurement and window share one number, so the scroll view never
/// proposes a size the window disagrees with.
private struct PanelRootView: View {
    let coordinator: AppCoordinator
    let onHeightChange: (CGFloat) -> Void

    var body: some View {
        MenuContent(coordinator: coordinator)
            .onPreferenceChange(ContentHeightKey.self) { onHeightChange($0) }
    }
}
