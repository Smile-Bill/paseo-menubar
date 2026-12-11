import Foundation

/// The tray icon is always one bucket's icon: the highest-priority non-empty
/// one, or `done` (the Paseo mark) when there are no workspaces at all.
public typealias TrayIconState = WorkspaceStateBucket

public struct TrayWorkspaceRow: Equatable, Sendable, Identifiable {
    public let hostId: String
    public let serverId: String?
    public let workspaceId: String
    /// The agent a click opens, or nil when this workspace has none. There is
    /// no workspace deep link, so a row without an agent has no in-app target.
    public let agentId: String?
    /// The workspace's resolved display name, the same one the sidebar shows.
    public let label: String
    public let projectName: String
    /// Nil when only one host is configured.
    public let hostLabel: String?

    // A NUL separator rather than a slash. `hostId` is the daemon's `serverId`
    // and `workspaceId` is its own id, both copied verbatim out of another
    // app's storage and never character-checked, so a slash in either would
    // make ("a/b", "c") and ("a", "b/c") the same row — and a row-identity
    // collision is the silent cap this project has already fixed twice.
    //
    // This narrows the class rather than closing it: JSON can encode a NUL
    // inside a string, so it is an assumption about Paseo's ids, not an
    // invariant enforced here. Closing it entirely means a composite `Hashable`
    // id, which `MenuItem` would have to adopt too — worth doing if a real id
    // ever carries a separator, and not worth the churn before then.
    public var id: String { "\(hostId)\u{0}\(workspaceId)" }
}

public struct TrayRunningSession: Equatable, Sendable, Identifiable {
    public let target: TrayWorkspaceRow
    public let title: String
    /// Current live execution summary (active tool / step / latest output),
    /// or nil when not yet available for the current turn.
    public let liveActivity: String?

    public init(target: TrayWorkspaceRow, title: String, liveActivity: String? = nil) {
        self.target = target
        self.title = title
        self.liveActivity = liveActivity
    }

    /// Pure live execution content for the menu bar ticker, falling back to
    /// the session title before any live content arrives.
    public var menuBarText: String {
        if let liveActivity, !liveActivity.isEmpty {
            return liveActivity
        }
        return title
    }

    public var id: String { "\(target.hostId.count):\(target.hostId)\(target.agentId ?? "")" }
}

/// Why a row sits in the unified "Needs you" list. The raw states come from
/// two different surfaces — the daemon's workspace buckets and the agent's
/// own attention flag — but they ask the user for the same three things, and
/// the list is ordered by this ranking: a workspace waiting on your input
/// outranks one that blew up, and both outrank one that merely finished.
public enum TrayNeedsYouKind: Int, CaseIterable, Comparable, Sendable {
    case needsInput = 0
    case failed = 1
    case finished = 2

    public static func < (lhs: TrayNeedsYouKind, rhs: TrayNeedsYouKind) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One row of the unified "Needs you" list: a workspace bucket entry or a
/// finished-but-unread session, already deduplicated by the builder so the
/// same fact never appears twice.
public struct TrayNeedsYouEntry: Equatable, Sendable, Identifiable {
    public let target: TrayWorkspaceRow
    public let kind: TrayNeedsYouKind
    public let title: String
    /// The workspace's own name, when it differs from the title.
    public let workspaceName: String?
    public let updatedAt: String

    public init(
        target: TrayWorkspaceRow,
        kind: TrayNeedsYouKind,
        title: String,
        workspaceName: String? = nil,
        updatedAt: String = ""
    ) {
        self.target = target
        self.kind = kind
        self.title = title
        self.workspaceName = workspaceName
        self.updatedAt = updatedAt
    }

    /// Session entries are the agent they open; workspace entries are the
    /// workspace they open when it has no agent to name.
    public var id: String { "\(target.hostId.count):\(target.hostId)\(target.agentId ?? target.workspaceId)" }
}

public struct TrayMenuSection: Equatable, Sendable, Identifiable {
    public let bucket: WorkspaceStateBucket
    public let rows: [TrayWorkspaceRow]
    /// Rows dropped by the cap. Always rendered, never silent.
    public let overflow: Int

    public var id: String { bucket.rawValue }
}

public struct TrayHostStatus: Equatable, Sendable, Identifiable {
    public let hostId: String
    public let label: String
    public let status: HostStatus

    public var id: String { hostId }
}

public struct TrayViewModel: Equatable, Sendable {
    public let icon: TrayIconState
    public let runningSessions: [TrayRunningSession]
    /// The unified list: workspace buckets that need the user plus
    /// finished-but-unread sessions, deduplicated and ranked by urgency.
    public let needsYou: [TrayNeedsYouEntry]

    public var needsYouCount: Int { needsYou.count }

    public var sessionCountsIncomplete: Bool {
        configError != nil || !agentIndexTruncatedHosts.isEmpty ||
            hostStatuses.contains { $0.status != .connected }
    }
    public let count: Int
    public let sections: [TrayMenuSection]
    public let hostStatuses: [TrayHostStatus]
    /// Labels of connected hosts with more workspaces than the seed page
    /// carried. The rows below them are a subset, and the menu says so.
    public let truncatedHosts: [String]
    /// Labels of connected hosts whose agent page was capped. The rows are all
    /// there, but a click may not find its agent and falls back to the browser.
    public let agentIndexTruncatedHosts: [String]
    /// Set when the registry cannot be used; the last known-good fleet keeps running.
    public let configError: String?
    /// Workspaces whose `status` this build does not recognise, counted by the
    /// string the daemon sent. A newer daemon can add a bucket, and the spec is
    /// explicit that one this build does not know "renders as an unknown row,
    /// never a crash and never a guess" — dropping them would make a fleet of
    /// live workspaces read as an empty one. Nothing here decides which bucket
    /// they belong in; that decision lives in the daemon.
    public let unknownStates: [String: Int]

    /// True when at least one entry sits in the "Needs you" list — the same
    /// fact `count` states. The menu bar item draws itself red on this, so the
    /// rule lives here rather than in the label, where no test could reach it.
    public var needsAttention: Bool { !needsYou.isEmpty }

    init(
        icon: TrayIconState,
        count: Int,
        sections: [TrayMenuSection],
        hostStatuses: [TrayHostStatus],
        truncatedHosts: [String],
        agentIndexTruncatedHosts: [String],
        configError: String?,
        unknownStates: [String: Int] = [:],
        runningSessions: [TrayRunningSession] = [],
        needsYou: [TrayNeedsYouEntry] = []
    ) {
        self.icon = icon
        self.runningSessions = runningSessions
        self.needsYou = needsYou
        self.count = count
        self.sections = sections
        self.hostStatuses = hostStatuses
        self.truncatedHosts = truncatedHosts
        self.agentIndexTruncatedHosts = agentIndexTruncatedHosts
        self.configError = configError
        self.unknownStates = unknownStates
    }

    public static let empty = TrayViewModel(
        icon: .done, count: 0, sections: [], hostStatuses: [],
        truncatedHosts: [], agentIndexTruncatedHosts: [], configError: nil
    )
}

public enum TrayViewModelBuilder {
    /// Section order and labels, copied verbatim from `STATUS_BUCKET_ORDER`
    /// and `STATUS_BUCKET_LABELS` in the Paseo app's
    /// `sidebar-status-view-model.ts`. They are copied rather than invented
    /// because Paseo's glossary rule is "UI label wins, no synonyms": the tray
    /// and the sidebar describe the same workspaces. "Idle" in particular is
    /// not a Paseo state at all; a quiet workspace is `done`.
    public static let sectionOrder: [WorkspaceStateBucket] = [.needsInput, .failed, .attention, .running, .done]

    public static let sectionLabels: [WorkspaceStateBucket: String] = [
        .needsInput: L10n.text("Needs input"),
        .failed: L10n.text("Failed"),
        .attention: L10n.text("Ready to review"),
        .running: L10n.text("Working"),
        .done: L10n.text("Done"),
    ]

    /// The asset name for each bucket's icon.
    public static let iconNames: [WorkspaceStateBucket: String] = [
        .needsInput: "needsInput",
        .failed: "failed",
        .attention: "attention",
        .running: "running",
        .done: "done",
    ]

    /// The bucket each "Needs you" kind paints the icon with. Parallel to the
    /// kind ranking, so the icon is the first kind's bucket, in the same order
    /// the list itself sorts by. `done` is never one of them: it is the
    /// resting state, and `running` is reached only when nothing needs the
    /// user at all.
    static let iconBucket: [TrayNeedsYouKind: WorkspaceStateBucket] = [
        .needsInput: .needsInput,
        .failed: .failed,
        .finished: .attention,
    ]

    /// Rows in a section cap here; the rest become an explicit overflow row.
    static let sectionRowCap = 15

    public static func build(hosts: [HostSnapshot], configError: String? = nil) -> TrayViewModel {
        let showHostLabel = hosts.count > 1
        // A disconnected host's workspaces are data we cannot vouch for, so
        // they never reach the icon, the count, or the menu.
        let live = hosts.filter { $0.status == .connected }

        var doneRows: [(row: TrayWorkspaceRow, completedAt: Date?)] = []
        let statusDateFormat = DateFormatter()
        let fractionalStatusDateFormat = DateFormatter()
        for formatter in [statusDateFormat, fractionalStatusDateFormat] {
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .iso8601)
            formatter.isLenient = false
        }
        statusDateFormat.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXXXX"
        fractionalStatusDateFormat.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX"
        var unknownStates: [String: Int] = [:]
        var running: [TrayRunningSession] = []
        var needsYou: [TrayNeedsYouEntry] = []

        for host in live {
            let agents = agentsByWorkspace(host.agents)
            let hostName = resolveHostName(host)
            let workspaces = Dictionary(host.workspaces.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })

            // Pass one: the agents. Their lifecycle and unread flags are the
            // session truth the workspace buckets can only point at.
            var runningWorkspaces = Set<String>()
            var finishedWorkspaces = Set<String>()
            for agent in host.agents where agent.archivedAt == nil {
                let workspace = agent.workspaceId.flatMap { workspaces[$0] }
                guard workspace?.archivingAt == nil else { continue }
                let title = agent.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                let label = title.flatMap { $0.isEmpty ? nil : $0 } ?? workspace?.name ?? L10n.text("Untitled session")
                func target() -> TrayWorkspaceRow {
                    TrayWorkspaceRow(
                        hostId: host.hostId, serverId: host.serverId, workspaceId: agent.workspaceId ?? "",
                        agentId: agent.id, label: label, projectName: workspace?.projectDisplayName ?? "",
                        hostLabel: showHostLabel ? hostName : nil
                    )
                }
                if agent.status == "running" {
                    if let workspaceId = agent.workspaceId { runningWorkspaces.insert(workspaceId) }
                    running.append(TrayRunningSession(
                        target: target(),
                        title: label,
                        liveActivity: host.agentLiveActivities[agent.id]
                    ))
                } else if agent.status == "idle", agent.requiresAttention == true, agent.attentionReason == "finished" {
                    if let workspaceId = agent.workspaceId { finishedWorkspaces.insert(workspaceId) }
                    needsYou.append(TrayNeedsYouEntry(
                        target: target(),
                        kind: .finished,
                        title: label,
                        workspaceName: workspace?.name,
                        updatedAt: agent.updatedAt
                    ))
                }
            }

            // Pass two: the workspaces. `status` is the daemon's own bucket.
            // Nothing here recomputes it: the sidebar renders the same field,
            // and a second derivation is a second answer. A bucket this build
            // does not know is dropped rather than guessed at.
            for workspace in host.workspaces {
                guard workspace.archivingAt == nil else { continue }
                guard let bucket = workspace.bucket else {
                    // A bucket this build does not know. Counted so the menu
                    // can say so, because a silent drop turns a busy fleet into
                    // an apparently empty one, and never sorted into a bucket
                    // here — that would be the guess the rule forbids.
                    unknownStates[workspace.status, default: 0] += 1
                    continue
                }
                let row = TrayWorkspaceRow(
                    hostId: host.hostId,
                    serverId: host.serverId,
                    workspaceId: workspace.id,
                    agentId: agents[workspace.id]?.first?.id,
                    label: workspace.name,
                    projectName: workspace.projectDisplayName,
                    hostLabel: showHostLabel ? hostName : nil
                )
                switch bucket {
                case .needsInput, .failed:
                    needsYou.append(TrayNeedsYouEntry(
                        target: row,
                        kind: bucket == .needsInput ? .needsInput : .failed,
                        title: workspace.name,
                        workspaceName: nil,
                        updatedAt: workspace.activityAt ?? ""
                    ))
                case .attention:
                    // The session list already carries this workspace's
                    // finished conversation — the deeper of the two links,
                    // the only one that clears the unread flag. Adding the
                    // workspace row as well would say the same thing twice.
                    guard !finishedWorkspaces.contains(workspace.id) else { continue }
                    needsYou.append(TrayNeedsYouEntry(
                        target: row,
                        kind: .finished,
                        title: workspace.name,
                        workspaceName: nil,
                        updatedAt: workspace.activityAt ?? ""
                    ))
                case .running:
                    // The running list is the one place "working" appears. A
                    // workspace whose agent rows fell off a capped page would
                    // otherwise be invisible, so it stands in with its own
                    // name; the workspace deep link still opens it.
                    guard !runningWorkspaces.contains(workspace.id) else { continue }
                    running.append(TrayRunningSession(target: row, title: workspace.name))
                case .done:
                    let completedAt = workspace.statusEnteredAt.flatMap { timestamp -> Date? in
                        // Foundation accepts partial ISO fields and named time zones.
                        guard timestamp.wholeMatch(of: /[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})/) != nil else {
                            return nil
                        }
                        return fractionalStatusDateFormat.date(from: timestamp) ?? statusDateFormat.date(from: timestamp)
                    }
                    doneRows.append((row, completedAt))
                }
            }
        }

        let section = doneRows.isEmpty ? nil : TrayMenuSection(
            bucket: .done,
            rows: doneRows.sorted {
                switch ($0.completedAt, $1.completedAt) {
                case (let lhs?, let rhs?): lhs > rhs
                case (nil, _): false
                case (_, nil): true
                }
            }.prefix(sectionRowCap).map(\.row),
            overflow: max(doneRows.count - sectionRowCap, 0)
        )

        // Needs-you first by kind, then newest first, then id, so the same
        // fleet always sorts the same way.
        let rankedNeedsYou = needsYou.sorted {
            if $0.kind != $1.kind { return $0.kind < $1.kind }
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.id < $1.id
        }

        return TrayViewModel(
            // The icon is the most urgent kind's bucket; with nothing needing
            // the user it is `running` while anything still works, and `done`
            // — the resting state — when the fleet is quiet.
            icon: rankedNeedsYou.first.flatMap { TrayViewModelBuilder.iconBucket[$0.kind] }
                ?? (running.isEmpty ? .done : .running),
            count: rankedNeedsYou.count,
            sections: section.map { [$0] } ?? [],
            hostStatuses: hosts.map { TrayHostStatus(hostId: $0.hostId, label: resolveHostName($0), status: $0.status) },
            truncatedHosts: live.filter(\.workspacesTruncated).map(resolveHostName),
            agentIndexTruncatedHosts: live.filter(\.agentsTruncated).map(resolveHostName),
            configError: configError,
            // Left out of `icon` and `count` on purpose: whether an unknown
            // state needs attention is exactly what this build cannot know.
            unknownStates: unknownStates,
            runningSessions: running.sorted { $0.id < $1.id },
            needsYou: rankedNeedsYou
        )
    }

    /// Groups a host's agents by workspace, most relevant first, so a click
    /// lands on the agent Paseo itself would call the reason the workspace is
    /// in the bucket it is in. `updatedAt` then `id` break ties, so the same
    /// fleet always resolves to the same agent.
    private static func agentsByWorkspace(_ agents: [AgentSnapshot]) -> [String: [AgentSnapshot]] {
        var grouped: [String: [AgentSnapshot]] = [:]
        for agent in agents {
            guard agent.archivedAt == nil, let workspaceId = agent.workspaceId else { continue }
            grouped[workspaceId, default: []].append(agent)
        }
        for (workspaceId, bucket) in grouped {
            grouped[workspaceId] = bucket.sorted(by: isMoreRelevant)
        }
        return grouped
    }

    private static func isMoreRelevant(_ a: AgentSnapshot, _ b: AgentSnapshot) -> Bool {
        if a.statusPriority != b.statusPriority { return a.statusPriority < b.statusPriority }
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
        return a.id < b.id
    }
}

/// The display name for a host: the user's explicit label if they set one,
/// else the daemon's own hostname, else its serverId, else the entry's own
/// connection endpoint as a last resort. Matches Paseo's own precedence for
/// the same decision, so a host paired here reads the way it would in Paseo.
public func resolveHostName(_ host: HostSnapshot) -> String {
    resolveHostName(label: host.label, hostname: host.hostname, serverId: host.serverId, endpointHint: host.endpointHint)
}

public func resolveHostName(label: String?, hostname: String?, serverId: String?, endpointHint: String) -> String {
    // The label is shortened like the hostname. Labels are not typed here:
    // they are the Paseo desktop app's profile names, and Paseo's own default
    // is the machine's mDNS name, so leaving them verbatim put `.local` back on
    // the rows the shortening exists to clean. A label that is nothing but a
    // suffix falls through to the next tier rather than rendering empty, the
    // same way a hostname does.
    shortenHostname(label) ?? shortenHostname(hostname) ?? serverId ?? endpointHint
}

/// mDNS and default-domain suffixes, longest first so `.localdomain` wins.
private let hostnameSuffixes = [".localdomain", ".local"]

/// Drops the trailing `.local` / `.localdomain` a machine reports over mDNS:
/// `build-box.local` is the same machine as `build-box`, and the suffix is an
/// artifact of how the name is announced. Both display tiers go through here,
/// the registry's label and the daemon's hostname, so one machine reads the
/// same whichever one the row happens to be using. The endpoint is left alone:
/// it is an address that was dialed, not a name that is shown. Returns nil when
/// stripping would leave nothing, so a name of exactly `.local` falls through
/// to the next tier.
func shortenHostname(_ hostname: String?) -> String? {
    guard let hostname else { return nil }
    // A fully-qualified name may carry the DNS root dot; it is not part of the label.
    let trimmed = hostname.hasSuffix(".") ? String(hostname.dropLast()) : hostname
    let lowered = trimmed.lowercased()
    for suffix in hostnameSuffixes where lowered.hasSuffix(suffix) {
        let shortened = String(trimmed.dropLast(suffix.count))
        return shortened.isEmpty ? nil : shortened
    }
    return trimmed.isEmpty ? nil : trimmed
}
