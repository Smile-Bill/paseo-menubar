import AppKit
import PaseoIconCore
import SwiftUI

enum SessionDisplayMode: String, CaseIterable {
    case counts
    case all
    case selected

    var label: String {
        switch self {
        case .counts: L10n.text("Counts only")
        case .all: L10n.text("All running sessions")
        case .selected: L10n.text("Selected sessions")
        }
    }

    var shortLabel: String {
        switch self {
        case .counts: L10n.text("Counts")
        case .all: L10n.text("All")
        case .selected: L10n.text("Selected")
        }
    }
}

struct SessionPanel: View {
    let coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    private var runningCount: Int { coordinator.model.runningSessions.count }
    private var unreadCount: Int { coordinator.model.unreadCompletionCount }
    private var currentSessionID: String? {
        coordinator.sessionDisplayMode == .counts ? nil : coordinator.menuBarDisplay.currentSessionID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Summary badges mirroring the menu bar iconography.
            HStack(spacing: 8) {
                SummaryBadge(
                    label: L10n.text("Running"),
                    count: runningCount,
                    activeTint: .accentColor
                ) {
                    runningGlyph
                }

                SummaryBadge(
                    label: L10n.text("Completed unread"),
                    count: unreadCount,
                    activeTint: .green
                ) {
                    Image(systemName: unreadCount > 0 ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.system(size: 12, weight: .semibold))
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, MenuMetrics.rowInset + MenuMetrics.outerPadding)

            if coordinator.model.sessionCountsIncomplete {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text(L10n.text("Session counts are incomplete. See host status below."))
                        .font(MenuMetrics.hostFont)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, MenuMetrics.rowInset + MenuMetrics.outerPadding)
            }

            // Menu bar ticker display mode selector.
            HStack(spacing: 10) {
                Text(L10n.text("Menu bar display"))
                    .font(MenuMetrics.font)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Picker(L10n.text("Menu bar display"), selection: Binding(
                    get: { coordinator.sessionDisplayMode },
                    set: { coordinator.sessionDisplayMode = $0 }
                )) {
                    ForEach(SessionDisplayMode.allCases, id: \.self) { mode in
                        Text(mode.shortLabel).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 210)
            }
            .padding(.horizontal, MenuMetrics.rowInset + MenuMetrics.outerPadding)

            // Running sessions quick list (for jumping directly to a session or
            // picking which sessions appear in the menu bar ticker).
            if !coordinator.model.runningSessions.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(coordinator.model.runningSessions) { session in
                        RunningSessionRow(
                            session: session,
                            showCheckbox: coordinator.sessionDisplayMode == .selected,
                            isSelected: coordinator.selectedSessionIDs.contains(session.id),
                            isDisplayedInMenuBar: session.id == currentSessionID,
                            onToggleSelected: { coordinator.setSessionSelected(session.id, selected: $0) },
                            onOpen: {
                                dismiss()
                                Task { @MainActor in coordinator.openWorkspace(session.target) }
                            }
                        )
                    }
                }
            } else if coordinator.sessionDisplayMode == .selected {
                Text(L10n.text("No running sessions to pin"))
                    .font(MenuMetrics.hostFont)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, MenuMetrics.rowInset + MenuMetrics.outerPadding)
            }

            // Completed unread conversations: shown directly so users can jump
            // straight to finished sessions even when multiple agents share a
            // workspace or other sections are collapsed.
            if !coordinator.model.unreadCompletedSessions.isEmpty {
                let unreadSessions = coordinator.model.unreadCompletedSessions
                let visibleLimit = 15
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.green)
                        Text(L10n.text("Completed unread"))
                            .font(MenuMetrics.hostFont.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, MenuMetrics.rowInset + MenuMetrics.outerPadding)
                    .padding(.top, coordinator.model.runningSessions.isEmpty ? 0 : 4)
                    .padding(.bottom, 1)

                    ForEach(Array(unreadSessions.prefix(visibleLimit))) { session in
                        UnreadSessionRow(
                            session: session,
                            onOpen: {
                                dismiss()
                                Task { @MainActor in coordinator.openWorkspace(session.target) }
                            }
                        )
                    }

                    if unreadSessions.count > visibleLimit {
                        Button {
                            dismiss()
                            Task { @MainActor in coordinator.openApp() }
                        } label: {
                            Text(L10n.format("…and %@ more", unreadSessions.count - visibleLimit))
                                .font(MenuMetrics.hostFont)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, MenuMetrics.rowInset + MenuMetrics.outerPadding)
                                .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var runningGlyph: some View {
        if let image = try? TrayIcons.image(for: .running) {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .frame(width: 13, height: 13)
        } else {
            Image(systemName: "bolt.fill")
                .font(.system(size: 11, weight: .semibold))
        }
    }
}

private struct SummaryBadge<Icon: View>: View {
    let label: String
    let count: Int
    let activeTint: Color
    @ViewBuilder let icon: () -> Icon

    private var isActive: Bool { count > 0 }

    var body: some View {
        HStack(spacing: 5) {
            icon()
                .foregroundStyle(isActive ? AnyShapeStyle(activeTint) : AnyShapeStyle(.secondary))
            Text(label)
                .font(MenuMetrics.hostFont)
                .foregroundStyle(isActive ? .primary : .secondary)
            Text(count, format: .number)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(isActive ? .primary : .secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isActive ? activeTint.opacity(0.12) : Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(isActive ? activeTint.opacity(0.22) : Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }
}

private struct RunningSessionRow: View {
    let session: TrayRunningSession
    let showCheckbox: Bool
    let isSelected: Bool
    let isDisplayedInMenuBar: Bool
    let onToggleSelected: (Bool) -> Void
    let onOpen: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            if showCheckbox {
                Toggle(isOn: Binding(get: { isSelected }, set: { onToggleSelected($0) })) {
                    Text(L10n.format("Show %@ in the menu bar", session.title))
                }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .controlSize(.small)
            }

            Button(action: onOpen) {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(session.title)
                                .font(MenuMetrics.font)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            if let host = session.target.hostLabel {
                                Text(host)
                                    .font(MenuMetrics.hostFont)
                                    .foregroundStyle(hovering
                                        ? AnyShapeStyle(Color(nsColor: .selectedMenuItemTextColor).opacity(0.75))
                                        : AnyShapeStyle(.secondary))
                                    .lineLimit(1)
                            }
                        }

                        if let live = session.liveActivity, !live.isEmpty, live != session.title {
                            Text(live)
                                .font(MenuMetrics.hostFont)
                                .foregroundStyle(hovering
                                    ? AnyShapeStyle(Color(nsColor: .selectedMenuItemTextColor).opacity(0.82))
                                    : AnyShapeStyle(.secondary))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }

                    Spacer(minLength: 4)

                    if isDisplayedInMenuBar {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(hovering
                                ? AnyShapeStyle(Color(nsColor: .selectedMenuItemTextColor))
                                : AnyShapeStyle(Color.accentColor))
                            .help(L10n.text("Shown in menu bar"))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, MenuMetrics.rowSpacing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(session.liveActivity.map { $0 == session.title ? session.title : "\(session.title)\n\($0)" } ?? session.title)
        }
        .padding(.horizontal, MenuMetrics.rowInset)
        .foregroundStyle(hovering ? AnyShapeStyle(Color(nsColor: .selectedMenuItemTextColor)) : AnyShapeStyle(.primary))
        .background(
            RoundedRectangle(cornerRadius: MenuMetrics.cornerRadius)
                .fill(hovering ? Color(nsColor: .selectedContentBackgroundColor) : .clear)
        )
        .padding(.horizontal, MenuMetrics.outerPadding)
        .onHover { hovering = $0 }
    }
}

private struct UnreadSessionRow: View {
    let session: TrayCompletedSession
    let onOpen: () -> Void
    @State private var hovering = false

    private var subtitleSuffix: String? {
        var parts: [String] = []
        if let workspace = session.workspaceName, !workspace.isEmpty, workspace != session.title {
            parts.append(workspace)
        }
        if let host = session.target.hostLabel, !host.isEmpty {
            parts.append(host)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hovering
                        ? AnyShapeStyle(Color(nsColor: .selectedMenuItemTextColor))
                        : AnyShapeStyle(Color.green))

                Text(session.title)
                    .font(MenuMetrics.font)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let suffix = subtitleSuffix {
                    Text("· \(suffix)")
                        .font(MenuMetrics.hostFont)
                        .foregroundStyle(hovering
                            ? AnyShapeStyle(Color(nsColor: .selectedMenuItemTextColor).opacity(0.75))
                            : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MenuMetrics.rowInset)
            .padding(.vertical, MenuMetrics.rowSpacing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(subtitleSuffix.map { "\(session.title)\n\($0)" } ?? session.title)
        .foregroundStyle(hovering ? AnyShapeStyle(Color(nsColor: .selectedMenuItemTextColor)) : AnyShapeStyle(.primary))
        .background(
            RoundedRectangle(cornerRadius: MenuMetrics.cornerRadius)
                .fill(hovering ? Color(nsColor: .selectedContentBackgroundColor) : .clear)
        )
        .padding(.horizontal, MenuMetrics.outerPadding)
        .onHover { hovering = $0 }
    }
}
