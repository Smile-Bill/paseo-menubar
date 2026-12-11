import AppKit
import PaseoIconCore
import SwiftUI

/// Renders the menu `MenuModel` decided on. Nothing here chooses what the menu
/// contains: every row, label, and ordering rule lives in the core, which is
/// what lets the whole menu be tested without a menu bar.
///
/// This is a panel rather than an `NSMenu`: the rows are real SwiftUI views,
/// where an `NSMenu` row is an `NSMenuItem`, which drops the view modifiers on
/// the way in and draws a non-clickable row in the disabled grey no matter
/// what colour the title asks for — which is what the section headings ran
/// into.
struct MenuContent: View {
    let coordinator: AppCoordinator
    @State private var scrollContentFrame: CGRect = .zero
    @State private var heightAboveDone: CGFloat = 0
    @State private var heightBelowDone: CGFloat = 0

    var body: some View {
        let items = MenuModel.build(
            coordinator.model,
            loginItemEnabled: coordinator.loginItemEnabled,
            hostsExpanded: coordinator.hostsExpanded,
            doneExpanded: coordinator.doneExpanded
        )
        let doneHeading = items.firstIndex {
            if case .collapsibleSectionHeading(bucket: .done, label: _, count: _, expanded: true) = $0 {
                return true
            }
            return false
        }
        let listStart = doneHeading.map { $0 + 1 } ?? items.endIndex
        let doneItems = items[listStart...].prefix {
            switch $0 {
            case .workspace, .overflow(bucket: .done, label: _): true
            default: false
            }
        }
        return GeometryReader { viewport in
            // This outer view has no overflow in the usual layout. It keeps
            // controls reachable if the other sections alone fill the screen.
            ScrollView {
                menuRows(items, listStart: listStart, doneItems: doneItems, viewportHeight: viewport.size.height)
            }
            .scrollIndicators(.never, axes: .vertical)
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: MenuMetrics.width)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func menuRows(
        _ items: [MenuItem],
        listStart: Int,
        doneItems: ArraySlice<MenuItem>,
        viewportHeight: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                SessionPanel(coordinator: coordinator)
                Divider().padding(.horizontal, MenuMetrics.dividerInset).padding(.vertical, 2)
                ForEach(items[..<listStart]) { item in
                    row(item)
                }
            }
            .padding(.top, MenuMetrics.outerPadding)
            .reportMenuHeight()
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { heightAboveDone = $0 }

            if !doneItems.isEmpty {
                let available = viewportHeight - heightAboveDone - heightBelowDone
                doneList(doneItems)
                    .frame(height: min(max(1, scrollContentFrame.height), max(72, available)))
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(items[doneItems.endIndex...]) { item in
                    row(item)
                }
            }
            .padding(.bottom, MenuMetrics.outerPadding)
            .reportMenuHeight()
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { heightBelowDone = $0 }
        }
    }

    private func doneList(_ items: ArraySlice<MenuItem>) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(items) { item in
                    row(item)
                }
            }
            .reportMenuHeight()
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .scrollView(axis: .vertical))
            } action: { frame in
                scrollContentFrame = frame
            }
        }
        // The system's persistent scroller can reserve width even with .hidden.
        .scrollIndicators(.never, axes: .vertical)
        .overlay(alignment: .topTrailing) {
            GeometryReader { viewport in
                scrollIndicator(viewportHeight: viewport.size.height)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder
    private func scrollIndicator(viewportHeight: CGFloat) -> some View {
        let overflow = scrollContentFrame.height - viewportHeight
        let inset = MenuMetrics.outerPadding
        let trackHeight = viewportHeight - 2 * inset
        if overflow > 0.5, trackHeight > 0 {
            let thumbHeight = min(trackHeight, max(18, trackHeight * (viewportHeight / scrollContentFrame.height)))
            let progress = min(max(-scrollContentFrame.minY / overflow, 0), 1)
            Capsule()
                .fill(.primary.opacity(0.32))
                .frame(width: 3, height: thumbHeight)
                .padding(.trailing, 2)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .offset(y: inset + progress * (trackHeight - thumbHeight))
        }
    }

    @ViewBuilder
    private func row(_ item: MenuItem) -> some View {
        switch item {
        case .sectionHeading(let bucket, let label):
            // The heading the menu could not draw: full-strength label colour
            // and the menu font at bold weight, matching the sidebar, which
            // shows one glyph per section.
            MenuStaticRow {
                HStack(spacing: MenuMetrics.iconSpacing) {
                    glyph(bucket)
                    Text(label)
                        .font(MenuMetrics.boldFont)
                        .foregroundStyle(.primary)
                }
            }

        case .collapsibleSectionHeading(let bucket, let label, let count, let expanded):
            MenuActionRow(action: { coordinator.doneExpanded.toggle() }) { hovering in
                HStack(spacing: MenuMetrics.iconSpacing) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 10, alignment: .center)
                    glyph(bucket)
                    Text(label)
                        .font(MenuMetrics.boldFont)
                    Text(count, format: .number)
                        .font(MenuMetrics.hostFont.monospacedDigit())
                        .foregroundStyle(hovering
                            ? AnyShapeStyle(Color(nsColor: .selectedMenuItemTextColor).opacity(0.8))
                            : AnyShapeStyle(.secondary))
                }
            }
            .accessibilityValue(expanded ? L10n.text("Expanded") : L10n.text("Collapsed"))
            .accessibilityHint(expanded ? L10n.text("Hides completed workspaces") : L10n.text("Shows completed workspaces"))

        case .workspace(let row, let label):
            MenuActionRow {
                coordinator.hidePanel()
                Task { @MainActor in coordinator.openWorkspace(row) }
            } label: { hovering in
                Self.workspaceText(label: label, host: MenuModel.rowHostSuffix(row), hovering: hovering)
            }

        case .overflow(_, let label):
            // The capped rows are only reachable in the app.
            MenuActionRow {
                coordinator.hidePanel()
                Task { @MainActor in coordinator.openApp() }
            } label: { _ in
                Text(label).font(MenuMetrics.font)
            }

        case .separator:
            Divider().padding(.horizontal, MenuMetrics.dividerInset).padding(.vertical, 4)

        case .note(_, let text):
            MenuStaticRow {
                Text(text).font(MenuMetrics.font).foregroundStyle(.secondary)
            }

        case .configError(let detail):
            // The fix for every one of these is in the Paseo app.
            //
            // Closed first, and the alert raised on the next turn. The alert is
            // modal and runs its own loop, so raising it inline would spin that
            // loop with this panel still open and key — and the panel would
            // then only close once the alert was dismissed. Under menu style
            // the `NSMenu` had already closed by the time an action ran, so
            // ordering did not matter; here it does.
            MenuActionRow {
                coordinator.hidePanel()
                Task { @MainActor in coordinator.showConfigError(detail) }
            } label: { _ in
                Text(L10n.text("Configuration error")).font(MenuMetrics.font)
            }

        case .hostsSummary(let label, let expanded):
            // The one row that changes the menu instead of leaving it: no
            // `hidePanel()`, because the result is the rows it just revealed.
            MenuActionRow(action: { coordinator.hostsExpanded.toggle() }) { _ in
                HStack(spacing: MenuMetrics.iconSpacing) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        // A fixed width, so the label does not shift sideways
                        // by a point when the chevron turns.
                        .frame(width: 10, alignment: .center)
                    Text(label).font(MenuMetrics.font)
                }
            }
            // The state is the row's value; the hint says what activating it
            // does. It is already a button, so it does not need to say so.
            .accessibilityValue(expanded ? L10n.text("Expanded") : L10n.text("Collapsed"))
            .accessibilityHint(expanded ? L10n.text("Hides the list of hosts") : L10n.text("Shows the list of hosts"))

        case .hostStatus(let hostId, let label, let retryable):
            if retryable {
                MenuActionRow { coordinator.hidePanel(); coordinator.retryHost(hostId) } label: { _ in
                    Text(label).font(MenuMetrics.font).padding(.leading, MenuMetrics.hostIndent)
                }
            } else {
                MenuStaticRow {
                    Text(label).font(MenuMetrics.font).foregroundStyle(.secondary)
                        .padding(.leading, MenuMetrics.hostIndent)
                }
            }

            if coordinator.canSetDaemonPassword(hostId) {
                MenuActionRow {
                    coordinator.hidePanel()
                    Task { @MainActor in coordinator.editDaemonPassword(hostId) }
                } label: { _ in
                    Label(L10n.text("Daemon password…"), systemImage: "key")
                        .font(MenuMetrics.font)
                        .padding(.leading, MenuMetrics.hostIndent)
                }
            }

        case .openApp:
            MenuActionRow {
                coordinator.hidePanel()
                Task { @MainActor in coordinator.openApp() }
            } label: { _ in
                Text(L10n.text("Open Paseo")).font(MenuMetrics.font)
            }

        case .loginItem(let enabled):
            // A Toggle, not a row with a tick in its title: it reports a
            // checked state to VoiceOver where a prefixed character reports
            // none, which is the same reason the menu used one. The panel stays
            // open, because the switch is the result and there is nowhere to go.
            MenuStaticRow {
                Toggle(L10n.text("Start at login"), isOn: Binding(
                    get: { enabled },
                    set: { coordinator.setLoginItem($0) }
                ))
                .toggleStyle(.checkbox)
                .font(MenuMetrics.font)
            }

        case .versionLabel(let text):
            MenuStaticRow {
                Text(text).font(MenuMetrics.hostFont).foregroundStyle(.secondary)
            }

        case .quit:
            MenuActionRow { coordinator.quit() } label: { _ in
                Text(L10n.text("Quit Paseo Icon")).font(MenuMetrics.font)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    /// A workspace row: the workspace and its project at full strength, then
    /// the host that it is on, smaller and quieter. One `Text` rather than an
    /// `HStack` of two, so the row wraps as one sentence and reads to VoiceOver
    /// as one string.
    private static func workspaceText(label: String, host: String?, hovering: Bool) -> Text {
        let workspace = Text(label).font(MenuMetrics.font)
        guard let host else { return workspace }
        // The highlight paints the row white. A secondary grey run on top of
        // the accent colour reads as unreadable rather than as quiet, so under
        // the pointer the host stays the row's own colour, just weaker.
        let quiet: AnyShapeStyle = hovering
            ? AnyShapeStyle(Color(nsColor: .selectedMenuItemTextColor).opacity(0.75))
            : AnyShapeStyle(.secondary)
        return workspace + Text(host).font(MenuMetrics.hostFont).foregroundStyle(quiet)
    }

    @ViewBuilder
    private func glyph(_ bucket: WorkspaceStateBucket) -> some View {
        if let image = try? TrayIcons.image(for: bucket) {
            // Template, so it takes the row's own colour: the label colour
            // normally, white while the row is highlighted.
            Image(nsImage: image).renderingMode(.template)
        }
    }
}

/// How tall the rows are, reported up from inside the scroll view and
/// handed to the panel controller, which sizes the window with it.
struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

private extension View {
    func reportMenuHeight() -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height)
        })
    }
}

/// The measurements every row shares. The font is the menu's own rather than
/// `NSFont.systemFontSize`, which is a different size — this panel replaced a
/// menu and should not quietly change type size along with it.
enum MenuMetrics {
    /// Wide enough for a real row rather than a guess: the longest row in the
    /// author's own menu — workspace, project, and host — measures 437pt in the
    /// menu font, and the insets add 32. A row longer than this wraps rather
    /// than truncating, because a clipped workspace name is information the
    /// menu used to widen itself to show.
    static let width: CGFloat = 480
    static let maxHeight: CGFloat = 560
    static let outerPadding: CGFloat = 6
    static let rowInset: CGFloat = 10
    static let rowSpacing: CGFloat = 4
    static let iconSpacing: CGFloat = 6
    static let dividerInset: CGFloat = 12
    /// Lines a host row up with the summary's label rather than its chevron, so
    /// the rows read as belonging to the row that revealed them.
    static let hostIndent: CGFloat = 16
    static let cornerRadius: CGFloat = 5

    static let font = Font(NSFont.menuFont(ofSize: 0))
    /// Two points under the menu font, for the host a workspace row ends with.
    static let hostFont = Font(NSFont.menuFont(ofSize: NSFont.menuFont(ofSize: 0).pointSize - 2))
    static let boldFont = Font(NSFont.boldSystemFont(ofSize: NSFont.menuFont(ofSize: 0).pointSize))
}

/// A row that does something. Full-width hit area and a highlight under the
/// pointer, which is what a menu row gave for free and a panel does not.
private struct MenuActionRow<Label: View>: View {
    let action: () -> Void
    /// Handed the pointer state, because a run of text that is deliberately
    /// quiet has to be quiet against the highlight too, and only this view
    /// knows whether the pointer is here.
    @ViewBuilder let label: (Bool) -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label(hovering)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, MenuMetrics.rowInset)
                .padding(.vertical, MenuMetrics.rowSpacing)
                // Without this the row is only clickable where its text is,
                // and the gap to the right of a short label does nothing.
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The system's own selection colours, not the accent colour and white.
        // These are what a menu row drew itself with, so they follow the user's
        // Highlight colour and stay legible against a light accent or graphite,
        // where white on `accentColor` does not.
        .foregroundStyle(hovering ? AnyShapeStyle(Color(nsColor: .selectedMenuItemTextColor)) : AnyShapeStyle(.primary))
        .background(
            RoundedRectangle(cornerRadius: MenuMetrics.cornerRadius)
                .fill(hovering ? Color(nsColor: .selectedContentBackgroundColor) : .clear)
        )
        .padding(.horizontal, MenuMetrics.outerPadding)
        .onHover { hovering = $0 }
    }
}

/// A row that only says something: the same metrics, no highlight, no action.
private struct MenuStaticRow<Label: View>: View {
    @ViewBuilder let label: () -> Label

    var body: some View {
        label()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MenuMetrics.rowInset)
            .padding(.vertical, MenuMetrics.rowSpacing)
            .padding(.horizontal, MenuMetrics.outerPadding)
    }
}
