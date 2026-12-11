import AppKit
import PaseoIconCore
import SwiftUI

/// Renders the menu bar status item image from `MenuBarDisplayState`.
///
/// Deliberately reads only `display` — not `AppCoordinator` — so marquee scroll
/// ticks update only the status bar image and never re-evaluate the popover
/// scene or `MenuModel.build`.
struct MenuBarStatusLabel: View {
    let display: MenuBarDisplayState

    var body: some View {
        Image(nsImage: display.image)
            .accessibilityLabel(display.accessibilityLabel)
            .accessibilityValue(display.accessibilityValue)
            .help(display.helpText)
    }
}

/// Owns the menu bar's rendered `NSImage`, session carousel selection, and
/// marquee scroll timer.
///
/// Driving the ticker here and drawing directly into a 2x CoreGraphics bitmap
/// avoids placing `TimelineView` or `ImageRenderer` inside `MenuBarExtra`'s
/// label, which can freeze macOS's status item event loop when scrolling.
@MainActor
@Observable
final class MenuBarDisplayState {
    private(set) var image: NSImage
    private(set) var accessibilityLabel: String = ""
    private(set) var accessibilityValue: String = ""
    private(set) var helpText: String = ""
    private(set) var currentSessionID: String?

    @ObservationIgnored private var model: TrayViewModel = .empty
    @ObservationIgnored private var sessions: [TrayRunningSession] = []
    @ObservationIgnored private var paused = false
    @ObservationIgnored private var reduceMotion: Bool
    @ObservationIgnored private var scrollOffset: CGFloat = 0
    @ObservationIgnored private var tickerTask: Task<Void, Never>?
    @ObservationIgnored private var accessibilityObserver: NSObjectProtocol?

    private static let frameIntervalMs: Int = 50 // 20 fps during active scroll
    private static let scrollSpeedPtsPerSec: CGFloat = 32
    private static let minScrollDuration: TimeInterval = 2.0
    private static let maxScrollDuration: TimeInterval = 12.0
    private static let startPauseSeconds: TimeInterval = 1.2
    private static let endPauseSeconds: TimeInterval = 1.4
    private static let staticCycleSeconds: TimeInterval = 5.0

    init() {
        let initialReduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        self.reduceMotion = initialReduceMotion
        self.image = MenuBarRenderer.render(
            model: .empty,
            session: nil,
            scrollOffset: 0
        )
        updateAccessibility(session: nil)

        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let next = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                guard next != self.reduceMotion else { return }
                self.reduceMotion = next
                self.scrollOffset = 0
                self.restartTicker()
            }
        }
    }

    func update(model: TrayViewModel, sessions: [TrayRunningSession]) {
        let oldIds = self.sessions.map(\.id)
        let newIds = sessions.map(\.id)
        let oldSession = activeSession()

        self.model = model
        self.sessions = sessions

        if let current = currentSessionID, !newIds.contains(current) {
            currentSessionID = newIds.first
            scrollOffset = 0
        } else if currentSessionID == nil {
            currentSessionID = newIds.first
            scrollOffset = 0
        }

        let newSession = activeSession()
        let oldText = oldSession?.menuBarText
        let newText = newSession?.menuBarText
        if oldIds != newIds || oldSession?.id != newSession?.id {
            scrollOffset = 0
            restartTicker()
        } else if oldText != newText {
            if let oldText, let newText, newText.hasPrefix(oldText) {
                let travel = MenuBarRenderer.scrollTravel(for: newText)
                if !paused, !reduceMotion, travel > 1 {
                    scrollOffset = travel
                    restartTicker(initialStreamingFollow: true)
                } else {
                    renderNow()
                }
            } else {
                scrollOffset = 0
                restartTicker()
            }
        } else {
            renderNow()
        }
    }

    func setPaused(_ paused: Bool) {
        guard self.paused != paused else { return }
        self.paused = paused
        scrollOffset = 0
        restartTicker()
    }

    func stop() {
        tickerTask?.cancel()
        tickerTask = nil
        if let observer = accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            accessibilityObserver = nil
        }
    }

    private func activeSession() -> TrayRunningSession? {
        if let id = currentSessionID, let match = sessions.first(where: { $0.id == id }) {
            return match
        }
        return sessions.first
    }

    private func renderNow() {
        let session = activeSession()
        // A fixed title box whenever a session is shown. Sizing it to the text
        // made the whole status item creep wider with every streamed word and
        // jump again on each carousel step; the live text overflows the box
        // almost always anyway, so the compact sizing bought nothing.
        image = MenuBarRenderer.render(
            model: model,
            session: session,
            titleBoxWidth: session == nil ? nil : MenuBarRenderer.maxTitleWidth,
            scrollOffset: paused || reduceMotion ? 0 : scrollOffset
        )
        updateAccessibility(session: session)
    }

    private func updateAccessibility(session: TrayRunningSession?) {
        let summary = L10n.format(
            "Needs you: %@, running: %@",
            model.needsYouCount,
            model.runningSessions.count
        )
        let requiresInputOrFailed = model.needsYou.contains { $0.kind == .needsInput || $0.kind == .failed }
        let warnings = [
            model.sessionCountsIncomplete ? L10n.text("Session counts are incomplete") : nil,
            requiresInputOrFailed ? L10n.text("Some sessions need input or have failed") : nil
        ].compactMap { $0 }

        let nextLabel = ([summary] + warnings).joined(separator: " · ")
        let nextValue = session?.menuBarText ?? ""
        var helpLines = [summary]
        if let session {
            if let live = session.liveActivity, !live.isEmpty, live != session.title {
                helpLines.append(live)
                helpLines.append(session.title)
            } else {
                helpLines.append(session.title)
            }
        }
        helpLines.append(contentsOf: warnings)
        let nextHelp = helpLines.joined(separator: "\n")

        if accessibilityLabel != nextLabel { accessibilityLabel = nextLabel }
        if accessibilityValue != nextValue { accessibilityValue = nextValue }
        if helpText != nextHelp { helpText = nextHelp }
    }

    private func restartTicker(initialStreamingFollow: Bool = false) {
        tickerTask?.cancel()
        tickerTask = nil
        renderNow()

        guard !paused, !sessions.isEmpty else { return }
        let session = activeSession()
        let travel = session.map { MenuBarRenderer.scrollTravel(for: $0.menuBarText) } ?? 0
        let needsScroll = !reduceMotion && travel > 1
        guard sessions.count > 1 || needsScroll else { return }

        tickerTask = Task { @MainActor [weak self] in
            var followingTail = initialStreamingFollow
            while !Task.isCancelled {
                guard let self, !self.paused, !self.sessions.isEmpty else { return }
                let current = self.activeSession()
                let currentTravel = current.map { MenuBarRenderer.scrollTravel(for: $0.menuBarText) } ?? 0

                if followingTail {
                    followingTail = false
                    if !(await Self.sleep(seconds: Self.endPauseSeconds)) { return }
                } else if !self.reduceMotion, currentTravel > 1 {
                    self.scrollOffset = 0
                    self.renderNow()
                    if !(await Self.sleep(seconds: Self.startPauseSeconds)) { return }

                    let duration = min(
                        max(Double(currentTravel / Self.scrollSpeedPtsPerSec), Self.minScrollDuration),
                        Self.maxScrollDuration
                    )
                    let steps = max(Int((duration * 1000.0 / Double(Self.frameIntervalMs)).rounded()), 1)
                    for step in 1...steps {
                        if !(await Self.sleep(milliseconds: Self.frameIntervalMs)) { return }
                        guard !self.paused else { return }
                        let t = CGFloat(step) / CGFloat(steps)
                        // Subtle ease-in-out at the ends so motion starts and settles smoothly.
                        let eased = t * t * (3 - 2 * t)
                        self.scrollOffset = currentTravel * eased
                        self.renderNow()
                    }

                    if !(await Self.sleep(seconds: Self.endPauseSeconds)) { return }
                } else {
                    self.scrollOffset = 0
                    self.renderNow()
                    if !(await Self.sleep(seconds: Self.staticCycleSeconds)) { return }
                }

                guard !self.paused, !self.sessions.isEmpty else { return }
                if self.sessions.count > 1 {
                    let ids = self.sessions.map(\.id)
                    let nextIndex = (ids.firstIndex(where: { $0 == self.currentSessionID }).map { $0 + 1 } ?? 0) % ids.count
                    self.currentSessionID = ids[nextIndex]
                }
                self.scrollOffset = 0
                self.renderNow()
            }
        }
    }

    private static func sleep(seconds: TimeInterval) async -> Bool {
        await sleep(milliseconds: Int((seconds * 1000).rounded()))
    }

    private static func sleep(milliseconds: Int) async -> Bool {
        do {
            try await Task.sleep(for: .milliseconds(milliseconds))
            return !Task.isCancelled
        } catch {
            return false
        }
    }
}

/// Pure CoreGraphics / AppKit bitmap renderer for the menu bar status item.
///
/// Produces a concrete 2x Retina template `NSImage` in well under 1ms,
/// preserving Paseo's brand mark, running/unread counters, and a soft-faded
/// lyric-style title strip.
@MainActor
enum MenuBarRenderer {
    static let maxTitleWidth: CGFloat = 168
    private static let height: CGFloat = 18
    private static let logoSize: CGFloat = 15
    private static let runningIconSize: CGFloat = 13
    private static let unreadSymbolSize: CGFloat = 11
    private static let warningSymbolSize: CGFloat = 10.5
    private static let scale: CGFloat = 2
    private static let inactiveAlpha: CGFloat = 0.52

    private static let activeNumberFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
    private static let inactiveNumberFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
    private static let titleFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)

    static func titleWidth(for title: String) -> CGFloat {
        (title as NSString).size(withAttributes: [.font: titleFont]).width
    }

    static func scrollTravel(for title: String) -> CGFloat {
        max(titleWidth(for: title) - maxTitleWidth, 0)
    }

    static func render(
        model: TrayViewModel,
        session: TrayRunningSession?,
        titleBoxWidth: CGFloat? = nil,
        scrollOffset: CGFloat
    ) -> NSImage {
        let runningCount = model.runningSessions.count
        let needsYouCount = model.needsYouCount
        let showWarning = model.sessionCountsIncomplete ||
            model.needsYou.contains { $0.kind == .needsInput || $0.kind == .failed }

        let logoImage = (try? TrayIcons.image(for: .done)) ?? symbolImage("circle.dashed", size: 13, weight: .semibold)
        let runningImage = (try? TrayIcons.image(for: .running)) ?? symbolImage("bolt.fill", size: 11, weight: .semibold)
        let needsYouImage = symbolImage(
            needsYouCount > 0 ? "bell.fill" : "bell",
            size: unreadSymbolSize,
            weight: .semibold
        )
        let warningImage = showWarning ? symbolImage("exclamationmark.circle.fill", size: warningSymbolSize, weight: .semibold) : nil

        let runningText = "\(runningCount)" as NSString
        let runningAttrs = numberAttributes(active: runningCount > 0)
        let runningTextSize = runningText.size(withAttributes: runningAttrs)

        let needsYouText = "\(needsYouCount)" as NSString
        let needsYouAttrs = numberAttributes(active: needsYouCount > 0)
        let needsYouTextSize = needsYouText.size(withAttributes: needsYouAttrs)

        // Compute total width up front so the bitmap fits snugly. Needs-you
        // leads, the same order the panel's summary chips use.
        var totalWidth: CGFloat = 2 // leading padding
        totalWidth += logoSize
        totalWidth += 6 // gap after logo
        totalWidth += needsYouImage.size.width + 2.5 + needsYouTextSize.width
        totalWidth += 6.5 // gap between counters
        totalWidth += runningIconSize + 2.5 + runningTextSize.width
        if let warningImage {
            totalWidth += 5 + warningImage.size.width
        }
        let titleRegionWidth: CGFloat
        if let session {
            // Keep width steady across cycling sessions while staying compact
            // when all active items are short.
            titleRegionWidth = titleBoxWidth ?? min(max(ceil(titleWidth(for: session.menuBarText)), 88), maxTitleWidth)
            totalWidth += 6.5 + 1 + 6.5 + titleRegionWidth
        } else {
            titleRegionWidth = 0
        }
        totalWidth += 2 // trailing padding
        totalWidth = ceil(totalWidth)

        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(Int(totalWidth * scale), 1),
            pixelsHigh: Int(height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = NSSize(width: totalWidth, height: height)

        NSGraphicsContext.saveGraphicsState()
        if let graphicsContext = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = graphicsContext
            let cg = graphicsContext.cgContext
            cg.setAllowsAntialiasing(true)
            cg.setShouldAntialias(true)
            cg.setAllowsFontSmoothing(false)

            let midY = height / 2
            var x: CGFloat = 2

            // 1. Paseo brand mark
            logoImage.draw(
                in: NSRect(x: x, y: midY - logoSize / 2, width: logoSize, height: logoSize),
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0
            )
            x += logoSize + 6

            // 2. Needs-you counter (bell + count)
            let needsYouAlpha: CGFloat = needsYouCount > 0 ? 1.0 : inactiveAlpha
            needsYouImage.draw(
                in: NSRect(x: x, y: midY - needsYouImage.size.height / 2, width: needsYouImage.size.width, height: needsYouImage.size.height),
                from: .zero,
                operation: .sourceOver,
                fraction: needsYouAlpha
            )
            x += needsYouImage.size.width + 2.5
            needsYouText.draw(
                at: NSPoint(x: x, y: midY - needsYouTextSize.height / 2 - 0.5),
                withAttributes: needsYouAttrs
            )
            x += needsYouTextSize.width + 6.5

            // 3. Running counter (Paseo running sneaker + count)
            let runAlpha: CGFloat = runningCount > 0 ? 1.0 : inactiveAlpha
            runningImage.draw(
                in: NSRect(x: x, y: midY - runningIconSize / 2, width: runningIconSize, height: runningIconSize),
                from: .zero,
                operation: .sourceOver,
                fraction: runAlpha
            )
            x += runningIconSize + 2.5
            runningText.draw(
                at: NSPoint(x: x, y: midY - runningTextSize.height / 2 - 0.5),
                withAttributes: runningAttrs
            )
            x += runningTextSize.width

            // 4. Optional attention / incomplete indicator
            if let warningImage {
                x += 5
                warningImage.draw(
                    in: NSRect(x: x, y: midY - warningImage.size.height / 2, width: warningImage.size.width, height: warningImage.size.height),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 0.95
                )
                x += warningImage.size.width
            }

            // 5. Optional lyric-style session title with soft horizontal edge fade
            if let session {
                x += 6.5
                NSColor.black.withAlphaComponent(0.30).setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: midY - 5.5, width: 1, height: 11), xRadius: 0.5, yRadius: 0.5).fill()
                x += 1 + 6.5

                let titleRect = CGRect(x: x, y: 0, width: titleRegionWidth, height: height)
                let text = session.menuBarText as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: titleFont,
                    .foregroundColor: NSColor.black.withAlphaComponent(0.95)
                ]
                let measured = text.size(withAttributes: attrs)
                let travel = max(measured.width - titleRegionWidth, 0)
                let clampedOffset = min(max(scrollOffset, 0), travel)

                cg.saveGState()
                cg.clip(to: titleRect)
                cg.beginTransparencyLayer(in: titleRect, auxiliaryInfo: nil)

                text.draw(
                    at: NSPoint(x: titleRect.minX - clampedOffset, y: midY - measured.height / 2 - 0.5),
                    withAttributes: attrs
                )

                // Soft lyric edge fade: left edge fades only once scrolled past start,
                // right edge fades only while more text remains to the right.
                let leftFade = min(clampedOffset, 10)
                let rightFade = min(max(travel - clampedOffset, 0), 14)
                if leftFade > 0.5 || rightFade > 0.5 {
                    drawHorizontalFadeMask(in: cg, rect: titleRect, leftFade: leftFade, rightFade: rightFade)
                }

                cg.endTransparencyLayer()
                cg.restoreGState()
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: NSSize(width: totalWidth, height: height))
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }

    private static func numberAttributes(active: Bool) -> [NSAttributedString.Key: Any] {
        [
            .font: active ? activeNumberFont : inactiveNumberFont,
            .foregroundColor: NSColor.black.withAlphaComponent(active ? 1.0 : inactiveAlpha)
        ]
    }

    private static var symbolCache: [String: NSImage] = [:]

    private static func symbolImage(_ name: String, size: CGFloat, weight: NSFont.Weight) -> NSImage {
        let key = "\(name):\(size):\(weight.rawValue)"
        if let cached = symbolCache[key] { return cached }
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
            .applying(.preferringMonochrome())
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else {
            return NSImage(size: NSSize(width: size, height: size))
        }
        // Rasterize the monochrome symbol alpha mask into pure black so cutout
        // fills (e.g. `checkmark.circle.fill`) stay crisp regardless of current
        // NSAppearance when drawn into our offscreen template bitmap.
        let sz = symbol.size
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(Int(ceil(sz.width * scale)), 1),
            pixelsHigh: max(Int(ceil(sz.height * scale)), 1),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        guard let rep else { return symbol }
        rep.size = sz
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            symbol.draw(in: NSRect(origin: .zero, size: sz))
            NSColor.black.setFill()
            NSRect(origin: .zero, size: sz).fill(using: .sourceIn)
        }
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: sz)
        out.addRepresentation(rep)
        symbolCache[key] = out
        return out
    }

    private static func drawHorizontalFadeMask(in cg: CGContext, rect: CGRect, leftFade: CGFloat, rightFade: CGFloat) {
        let w = rect.width
        guard w > 0 else { return }
        let leftStop = min(max(leftFade / w, 0), 0.45)
        let rightStop = max(min(1 - rightFade / w, 1), 0.55)

        let colors: [CGColor] = [
            NSColor.black.withAlphaComponent(leftFade > 0.5 ? 0 : 1).cgColor,
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.black.withAlphaComponent(rightFade > 0.5 ? 0 : 1).cgColor
        ]
        let locations: [CGFloat] = [0, leftStop, rightStop, 1]
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: colors as CFArray,
            locations: locations
        ) else { return }

        cg.saveGState()
        cg.setBlendMode(.destinationIn)
        cg.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.midY),
            end: CGPoint(x: rect.maxX, y: rect.midY),
            options: []
        )
        cg.restoreGState()
    }
}
