import Foundation

/// Owns one host: connect, seed, subscribe, and keep the sink's view of this
/// host's status honest. A port of `src/daemon/host-connection.ts`.
///
/// Seeding doubles as the daemon's required handshake: each stream only
/// starts once its own fetch has asked for it, so `agent_update` needs
/// `fetch_agents_request` and `workspace_update` needs `fetch_workspaces_request`.
@MainActor
public final class HostConnection: HostConnecting {
    public static let agentPageLimit = 200
    public static let workspacePageLimit = 200
    public static let timelineSeedLimit = 20
    public static let seedRetryDelay: Duration = .seconds(2)
    /// The protocol series this client mirrors; sent as `appVersion` in `hello`.
    public static let advertisedAppVersion = "0.4.0"
    /// Exact close reasons the daemon sends when the bearer token is missing or
    /// wrong (`attachAuthenticatedSocket`, websocket-server.js). They surface as
    /// the `disconnected` reason, never as a thrown error.
    public static let authRejectionReasons: Set<String> = ["Password required", "Incorrect password"]

    private let entry: HostEntry
    private let sink: any HostSink
    private let clock: any Clock<Duration>
    private let session: DaemonSession
    private struct Seed {
        let id = UUID()
        var agentUpdates: [AgentUpdate] = []
        var workspaceUpdates: [WorkspaceUpdate] = []
    }

    private var pendingSeed: Seed?
    private var closed = false
    private var seedRetryTask: Task<Void, Never>?
    private var desiredTimelineAgentIds: Set<String> = []
    private var appliedTimelineAgentIds: Set<String> = []
    private var seededTimelineAgentIds: Set<String> = []
    private var pendingTimelineStreams: [String: [AgentStreamMessage]] = [:]
    private var timelineSyncTask: Task<Void, Never>?
    private var timelineFetchTasks: [String: Task<Void, Never>] = [:]
    private var unsubscribeStatus: (() -> Void)?
    private var unsubscribeAgents: (() -> Void)?
    private var unsubscribeAgentStreams: (() -> Void)?
    private var unsubscribeWorkspaces: (() -> Void)?

    /// Throws before the host is registered with the sink when the entry cannot
    /// form a URL, so a host with no connection that owns it never appears.
    public init(
        entry: HostEntry,
        sink: any HostSink,
        clock: any Clock<Duration>,
        transportFactory: @escaping TransportFactory = { URLSessionWebSocketTransport(request: $0) }
    ) throws {
        self.entry = entry
        self.sink = sink
        self.clock = clock
        self.session = try Self.makeSession(for: entry, clock: clock, transportFactory: transportFactory)
        sink.setHost(entry.id, label: entry.label, endpointHint: entry.endpointHint)

        unsubscribeAgents = session.onAgentUpdate { [weak self] update in
            guard let self else { return }
            if self.pendingSeed != nil {
                self.pendingSeed?.agentUpdates.append(update)
            } else {
                self.sink.applyAgentUpdate(self.entry.id, update)
            }
        }
        unsubscribeAgentStreams = session.onAgentStream { [weak self] message in
            guard let self, !self.closed else { return }
            if self.pendingTimelineStreams[message.agentId] != nil {
                self.pendingTimelineStreams[message.agentId]?.append(message)
            } else if self.desiredTimelineAgentIds.contains(message.agentId) {
                self.sink.applyAgentStream(self.entry.id, message)
            }
        }
        unsubscribeWorkspaces = session.onWorkspaceUpdate { [weak self] update in
            guard let self else { return }
            if self.pendingSeed != nil {
                self.pendingSeed?.workspaceUpdates.append(update)
            } else {
                self.sink.applyWorkspaceUpdate(self.entry.id, update)
            }
        }
        unsubscribeStatus = session.subscribeConnectionStatus { [weak self] state in
            self?.handleStatus(state)
        }
        session.connect()
    }

    public static func makeSession(
        for entry: HostEntry,
        clock: any Clock<Duration>,
        transportFactory: @escaping TransportFactory
    ) throws -> DaemonSession {
        // Stable across launches: the daemon keys live-session resume by clientId.
        let clientId = "paseo-menubar-\(entry.id)"
        switch entry {
        case .directTcp(_, _, let endpoint, let useTls, let password):
            let url = try DaemonEndpoints.daemonWebSocketURL(endpoint: endpoint, useTls: useTls)
            var config = DaemonSessionConfig(url: url, clientId: clientId, appVersion: advertisedAppVersion)
            config.password = password
            return DaemonSession(config: config, transportFactory: transportFactory, clock: clock)
        case .relay(_, _, let offer):
            let useTls = offer.relay.useTls ?? DaemonEndpoints.shouldUseTlsForDefaultHostedRelay(offer.relay.endpoint)
            let url = try DaemonEndpoints.relayWebSocketURL(
                endpoint: offer.relay.endpoint,
                useTls: useTls,
                serverId: offer.serverId
            )
            var config = DaemonSessionConfig(url: url, clientId: clientId, appVersion: advertisedAppVersion)
            config.e2eeDaemonPublicKeyB64 = offer.daemonPublicKeyB64
            return DaemonSession(config: config, transportFactory: transportFactory, clock: clock)
        }
    }

    /// Closes the session and removes the host from the sink.
    public func close() {
        closed = true
        pendingSeed = nil
        clearSeedRetry()
        resetTimelineState()
        unsubscribeAll()
        session.close()
        sink.removeHost(entry.id)
    }

    public func setTimelineSubscription(_ agentIds: Set<String>) {
        guard !closed else { return }
        guard desiredTimelineAgentIds != agentIds else { return }
        desiredTimelineAgentIds = agentIds
        // Cancel fetches for agents no longer desired.
        for agentId in Array(timelineFetchTasks.keys) where !agentIds.contains(agentId) {
            timelineFetchTasks.removeValue(forKey: agentId)?.cancel()
            pendingTimelineStreams.removeValue(forKey: agentId)
        }
        seededTimelineAgentIds.formIntersection(agentIds)
        scheduleTimelineSync()
    }

    // MARK: - Status

    private func handleStatus(_ state: ConnectionState) {
        guard !closed else { return }
        switch state {
        case .idle:
            return
        case .connecting:
            sink.setStatus(entry.id, .connecting)
        case .connected:
            requestSeed()
        case .disconnected(let reason):
            pendingSeed = nil
            clearSeedRetry()
            resetTimelineState()
            if let reason, Self.authRejectionReasons.contains(reason) {
                sink.setStatus(entry.id, .unauthorized)
                stopRetrying()
                return
            }
            sink.setStatus(entry.id, .disconnected)
        case .disposed:
            pendingSeed = nil
            clearSeedRetry()
            resetTimelineState()
            sink.setStatus(entry.id, .disconnected)
        }
    }

    /// A wrong password retried behind backoff forever is the failure mode to
    /// avoid. The host stays in the sink as `unauthorized` until `close()`.
    private func stopRetrying() {
        guard !closed else { return }
        closed = true
        pendingSeed = nil
        clearSeedRetry()
        unsubscribeAll()
        session.close()
    }

    // MARK: - Seeding

    /// Seeds, and keeps trying while the socket stays up. A failed seed leaves
    /// a live connection with no lists, which reports as `disconnected`
    /// because the app cannot vouch for agents it never fetched.
    private func requestSeed() {
        clearSeedRetry()
        let seed = Seed()
        pendingSeed = seed
        // Deferred so seeding never re-enters the session from inside its own listener.
        Task { [weak self] in
            guard let self, self.pendingSeed?.id == seed.id else { return }
            defer {
                if self.pendingSeed?.id == seed.id { self.pendingSeed = nil }
            }
            do {
                try await self.seed(id: seed.id)
            } catch {
                guard self.pendingSeed?.id == seed.id else { return }
                self.sink.setStatus(self.entry.id, .disconnected)
                guard self.session.connectionState == .connected else { return }
                self.seedRetryTask = Task { [weak self] in
                    guard let self else { return }
                    do {
                        try await self.clock.sleep(for: Self.seedRetryDelay)
                    } catch {
                        return
                    }
                    self.seedRetryTask = nil
                    self.requestSeed()
                }
            }
        }
    }

    private func seed(id: UUID) async throws {
        var options = FetchAgentsOptions(
            sort: [SortKey(key: "status_priority", direction: "asc"), SortKey(key: "updated_at", direction: "desc")],
            pageLimit: Self.agentPageLimit,
            subscribe: true
        )
        var page = try await session.fetchAgents(options)
        var agents = page.entries.map(\.agent)
        var seenCursors: Set<String> = []
        var agentsTruncated = false
        while page.pageInfo.hasMore {
            guard !closed, pendingSeed?.id == id else { return }
            guard let cursor = page.pageInfo.nextCursor, seenCursors.insert(cursor).inserted else {
                agentsTruncated = true
                break
            }
            options.cursor = cursor
            options.subscribe = false
            do {
                page = try await session.fetchAgents(options)
                agents.append(contentsOf: page.entries.map(\.agent))
            } catch {
                agentsTruncated = true
                break
            }
        }

        guard !closed, pendingSeed?.id == id else { return }
        let workspaces = try await session.fetchWorkspaces(FetchWorkspacesOptions(
            sort: [SortKey(key: "status_priority", direction: "asc")],
            pageLimit: Self.workspacePageLimit,
            subscribe: true
        ))
        guard !closed, let updates = pendingSeed, updates.id == id else { return }
        sink.seedAgents(entry.id, agents, truncated: agentsTruncated)
        sink.seedWorkspaces(entry.id, workspaces.entries, truncated: workspaces.pageInfo.hasMore)
        for update in updates.agentUpdates { sink.applyAgentUpdate(entry.id, update) }
        for update in updates.workspaceUpdates { sink.applyWorkspaceUpdate(entry.id, update) }
        if let info = session.lastServerInfo {
            sink.setServerId(entry.id, info.serverId)
            sink.setHostname(entry.id, info.hostname)
        }
        sink.setStatus(entry.id, .connected)
        scheduleTimelineSync(force: true)
    }

    private func scheduleTimelineSync(force: Bool = false) {
        guard !closed, session.connectionState == .connected, pendingSeed == nil else { return }
        if desiredTimelineAgentIds.isEmpty && appliedTimelineAgentIds.isEmpty { return }
        if !force, desiredTimelineAgentIds == appliedTimelineAgentIds, desiredTimelineAgentIds.isSubset(of: seededTimelineAgentIds) {
            return
        }
        timelineSyncTask?.cancel()
        let targetIds = desiredTimelineAgentIds
        timelineSyncTask = Task { [weak self] in
            guard let self, !self.closed, self.session.connectionState == .connected else { return }
            let sorted = targetIds.sorted()
            if force || targetIds != self.appliedTimelineAgentIds {
                do {
                    _ = try await self.session.setAgentTimelineSubscription(agentIds: sorted)
                    guard !Task.isCancelled, !self.closed else { return }
                    self.appliedTimelineAgentIds = targetIds
                } catch {
                    return
                }
            }
            for agentId in sorted where !self.seededTimelineAgentIds.contains(agentId) && self.timelineFetchTasks[agentId] == nil {
                self.startTimelineSeed(for: agentId)
            }
        }
    }

    private func startTimelineSeed(for agentId: String) {
        pendingTimelineStreams[agentId] = []
        timelineFetchTasks[agentId] = Task { [weak self] in
            guard let self else { return }
            defer {
                self.timelineFetchTasks.removeValue(forKey: agentId)
            }
            do {
                let response = try await self.session.fetchAgentTimeline(agentId: agentId, limit: Self.timelineSeedLimit)
                guard !Task.isCancelled, !self.closed, self.desiredTimelineAgentIds.contains(agentId) else {
                    self.pendingTimelineStreams.removeValue(forKey: agentId)
                    return
                }
                self.seededTimelineAgentIds.insert(agentId)
                let buffered = self.pendingTimelineStreams.removeValue(forKey: agentId) ?? []
                if response.error == nil {
                    self.sink.seedAgentTimeline(self.entry.id, agentId: agentId, items: response.items)
                }
                for stream in buffered {
                    self.sink.applyAgentStream(self.entry.id, stream)
                }
            } catch {
                let buffered = self.pendingTimelineStreams.removeValue(forKey: agentId) ?? []
                guard !Task.isCancelled, !self.closed, self.desiredTimelineAgentIds.contains(agentId) else { return }
                // Even if initial tail fetch fails (e.g. older daemon), still flush
                // live stream events so real-time updates work.
                for stream in buffered {
                    self.sink.applyAgentStream(self.entry.id, stream)
                }
            }
        }
    }

    private func resetTimelineState() {
        timelineSyncTask?.cancel()
        timelineSyncTask = nil
        for task in timelineFetchTasks.values { task.cancel() }
        timelineFetchTasks.removeAll()
        pendingTimelineStreams.removeAll()
        appliedTimelineAgentIds.removeAll()
        seededTimelineAgentIds.removeAll()
    }

    private func clearSeedRetry() {
        seedRetryTask?.cancel()
        seedRetryTask = nil
    }

    private func unsubscribeAll() {
        unsubscribeStatus?()
        unsubscribeAgents?()
        unsubscribeAgentStreams?()
        unsubscribeWorkspaces?()
        unsubscribeStatus = nil
        unsubscribeAgents = nil
        unsubscribeAgentStreams = nil
        unsubscribeWorkspaces = nil
    }
}
