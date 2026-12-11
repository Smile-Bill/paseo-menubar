import AppKit
import PaseoIconCore
import SwiftUI

private final class TrayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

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
    /// Lazy because its root's height callback closes over `self`, which does
    /// not exist until `super.init` has run; first touch is in `init`'s body,
    /// after that point.
    private lazy var hosting: NSHostingView<PanelRootView> = NSHostingView(rootView: PanelRootView(
        coordinator: coordinator,
        openGeneration: openGeneration,
        onHeightChange: { [weak self] height in
            self?.applyContentHeight(height)
        }
    ))
    private var eventMonitors: [Any] = []
    private var appActivationObserver: NSObjectProtocol?
    /// The rows' measured height, as last reported by the content.
    private var contentHeight: CGFloat = 0
    /// Bumped on every open. The content carries it as its identity, so each
    /// open starts from fresh row state — hiding the window delivers no
    /// `mouseExited`, and without this the last row the pointer touched would
    /// keep its highlight into the next open, wherever the rows now sit.
    private var openGeneration: UInt = 0

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = statusItem

        let panel = TrayPanel(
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

        let hosting = self.hosting
        // The controller owns the frame, including its top edge, as the rows resize.
        hosting.sizingOptions = []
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
        // Fresh content identity: row state (hover highlight, scroll offset)
        // is per-open, not carried over from the previous open.
        openGeneration &+= 1
        hosting.rootView = PanelRootView(
            coordinator: coordinator,
            openGeneration: openGeneration,
            onHeightChange: { [weak self] height in
                self?.applyContentHeight(height)
            }
        )
        positionPanel()
        panel.makeKeyAndOrderFront(nil)
        coordinator.setPanelVisible(true)
        startMonitors()
    }

    func hidePanel() {
        guard panel.isVisible else { return }
        stopMonitors()
        panel.orderOut(nil)
        coordinator.setPanelVisible(false)
    }

    /// The measured rows' height has changed. The panel is the only writer of
    /// its own frame, so this is a plain assignment — no clamp dance, no
    /// second writer to race, top edge pinned under the status item.
    private func applyContentHeight(_ height: CGFloat) {
        guard abs(contentHeight - height) > 0.5 else { return }
        contentHeight = height
        if panel.isVisible { positionPanel() }
    }

    /// Pins the panel's top edge below the status item and limits its height
    /// to the available room below that edge.
    private func positionPanel() {
        guard let button = statusItem.button, let buttonWindow = button.window,
              let screen = buttonWindow.screen ?? NSScreen.main else { return }
        let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = screen.visibleFrame
        let top = min(buttonFrame.minY - 6, visible.maxY)
        let availableHeight = top - (visible.minY + 4)
        let height = max(min(contentHeight, MenuMetrics.maxHeight, availableHeight), 1)
        let width = MenuMetrics.width
        let x = max(visible.minX + 4, min(buttonFrame.midX - width / 2, visible.maxX - width - 4))
        panel.setFrame(NSRect(x: x, y: top - height, width: width, height: height), display: true)
    }

    // MARK: - Dismissal

    private func startMonitors() {
        // A mouse-up can belong to the gesture that opened the panel.
        let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let global = NSEvent.addGlobalMonitorForEvents(matching: presses) { [weak self] event in
            self?.dismissForOutsidePress(event)
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: [presses, .keyDown]) { [weak self] event in
            if event.type == .keyDown {
                guard event.keyCode == 53 else { return event } // Escape closes, as menus do.
                self?.hidePanel()
                return nil
            }
            self?.dismissForOutsidePress(event)
            return event
        }
        eventMonitors = [global, local].compactMap { $0 }
        appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            MainActor.assumeIsolated { self?.hidePanel() }
        }
    }

    private func dismissForOutsidePress(_ event: NSEvent) {
        guard event.window !== panel else { return }
        // Leave the status item's click to its own action, which toggles the panel.
        if let button = statusItem.button, let window = button.window {
            let buttonFrame = window.convertToScreen(button.convert(button.bounds, to: nil))
            let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
            if buttonFrame.contains(point) { return }
        }
        hidePanel()
    }

    private func stopMonitors() {
        eventMonitors.forEach { NSEvent.removeMonitor($0) }
        eventMonitors = []
        if let appActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appActivationObserver)
            self.appActivationObserver = nil
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        hidePanel()
    }
}

/// The panel's content, wired to the height the controller sizes the window
/// with. Measurement and window share one number, so the scroll view never
/// proposes a size the window disagrees with.
///
/// The open generation is the content's identity: the controller bumps it on
/// every open, and SwiftUI rebuilds the subtree from scratch — row state does
/// not survive a close, because a window that is ordered out never tells its
/// views the pointer left.
private struct PanelRootView: View {
    let coordinator: AppCoordinator
    let openGeneration: UInt
    let onHeightChange: (CGFloat) -> Void

    var body: some View {
        MenuContent(coordinator: coordinator)
            .id(openGeneration)
            .onPreferenceChange(ContentHeightKey.self) { onHeightChange($0) }
    }
}
