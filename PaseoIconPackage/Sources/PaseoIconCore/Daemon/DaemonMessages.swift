import Foundation

// The slice of `@getpaseo/protocol` 0.4.0 `messages.ts` this app speaks.
// Decoding is lenient by design: unknown fields are ignored and enum-like
// strings are kept as strings, because the protocol contract is additive and
// a new daemon must not make the tray fail to parse.

public struct ServerInfo: Equatable, Sendable {
    public let serverId: String
    /// Non-string values become nil, as upstream's `ServerInfoHostnameSchema` does.
    public let hostname: String?

    public init(serverId: String, hostname: String?) {
        self.serverId = serverId
        self.hostname = hostname
    }
}

/// `WorkspaceStateBucketSchema` upstream. The daemon computes the bucket; the
/// tray renders it and never derives it.
public enum WorkspaceStateBucket: String, Codable, CaseIterable, Sendable {
    case needsInput = "needs_input"
    case failed
    case running
    case attention
    case done
}

public struct DiffStat: Codable, Equatable, Sendable {
    public let additions: Int
    public let deletions: Int
}

/// One pending permission request. Only the count matters here: it is the
/// first term of the daemon's own urgency ranking.
public struct AgentPermissionRequest: Codable, Equatable, Sendable {
    public let id: String?
}

public struct WorkspaceDescriptor: Codable, Equatable, Sendable {
    public let id: String
    public let projectId: String
    public let projectDisplayName: String
    public let name: String
    /// The raw bucket string. `bucket` is nil for a value this build does not know.
    public let status: String
    public let archivingAt: String?
    public let activityAt: String?
    public let statusEnteredAt: String?
    public let diffStat: DiffStat?

    public var bucket: WorkspaceStateBucket? { WorkspaceStateBucket(rawValue: status) }

    public init(
        id: String,
        projectId: String = "p1",
        projectDisplayName: String = "paseo",
        name: String,
        status: String,
        archivingAt: String? = nil,
        activityAt: String? = nil,
        statusEnteredAt: String? = nil,
        diffStat: DiffStat? = nil
    ) {
        self.id = id
        self.projectId = projectId
        self.projectDisplayName = projectDisplayName
        self.name = name
        self.status = status
        self.archivingAt = archivingAt
        self.activityAt = activityAt
        self.statusEnteredAt = statusEnteredAt
        self.diffStat = diffStat
    }
}

public struct AgentSnapshot: Codable, Equatable, Sendable {
    public let id: String
    public let workspaceId: String?
    public let status: String
    public let title: String?
    public let updatedAt: String
    public let requiresAttention: Bool?
    public let attentionReason: String?
    public let archivedAt: String?
    public let pendingPermissions: [AgentPermissionRequest]?

    public init(
        id: String,
        workspaceId: String? = nil,
        status: String,
        title: String? = nil,
        updatedAt: String,
        requiresAttention: Bool? = nil,
        attentionReason: String? = nil,
        archivedAt: String? = nil,
        pendingPermissions: [AgentPermissionRequest]? = nil
    ) {
        self.id = id
        self.workspaceId = workspaceId
        self.status = status
        self.title = title
        self.updatedAt = updatedAt
        self.requiresAttention = requiresAttention
        self.attentionReason = attentionReason
        self.archivedAt = archivedAt
        self.pendingPermissions = pendingPermissions
    }

    /// The daemon's own urgency ranking, lower being more urgent, copied from
    /// `getAgentStatusPriority` in `@getpaseo/protocol`'s `agent-state-bucket`.
    /// Ranks pending permission 0, error 1, running 2, initializing 3, and
    /// everything else 4.
    public var statusPriority: Int {
        if (pendingPermissions?.count ?? 0) > 0 || attentionReason == "permission" { return 0 }
        if status == "error" || attentionReason == "error" { return 1 }
        if status == "running" { return 2 }
        if status == "initializing" { return 3 }
        return 4
    }
}

public enum AgentUpdate: Equatable, Sendable {
    case upsert(AgentSnapshot)
    case remove(agentId: String)
}

public enum WorkspaceUpdate: Equatable, Sendable {
    case upsert(WorkspaceDescriptor)
    case remove(id: String)
}

public struct PageInfo: Codable, Equatable, Sendable {
    public let hasMore: Bool
    public let nextCursor: String?
}

public struct FetchAgentsResponsePayload: Decodable, Equatable, Sendable {
    public struct Entry: Decodable, Equatable, Sendable {
        public let agent: AgentSnapshot
    }

    public let requestId: String
    public let entries: [Entry]
    public let pageInfo: PageInfo
}

public struct FetchWorkspacesResponsePayload: Decodable, Equatable, Sendable {
    public let requestId: String
    public let entries: [WorkspaceDescriptor]
    public let pageInfo: PageInfo
}

// MARK: - Agent timeline & live stream

public struct AgentTodoItem: Equatable, Sendable {
    public let text: String
    public let completed: Bool
    public let status: String?
    public let activeForm: String?

    public init(text: String, completed: Bool, status: String? = nil, activeForm: String? = nil) {
        self.text = text
        self.completed = completed
        self.status = status
        self.activeForm = activeForm
    }
}

public enum AgentToolCallDetail: Equatable, Sendable {
    case shell(command: String)
    case read(filePath: String)
    case edit(filePath: String)
    case write(filePath: String)
    case search(query: String, toolName: String?)
    case fetch(url: String)
    case subAgent(subAgentType: String?, description: String?)
    case worktreeSetup(branchName: String, runningCommand: String?)
    case plainText(label: String?, text: String?)
    case plan(text: String)
    case unknown
}

public struct AgentToolCall: Equatable, Sendable {
    public let callId: String
    public let name: String
    public let status: String
    public let detail: AgentToolCallDetail

    public init(callId: String, name: String, status: String, detail: AgentToolCallDetail) {
        self.callId = callId
        self.name = name
        self.status = status
        self.detail = detail
    }
}

public enum AgentTimelineItem: Equatable, Sendable {
    case userMessage(text: String)
    case assistantMessage(text: String, messageId: String?)
    case reasoning
    case toolCall(AgentToolCall)
    case todo(items: [AgentTodoItem])
    case error(message: String)
    case compaction(status: String)
    case other

    static func parse(from object: [String: Any]) -> AgentTimelineItem {
        guard let type = object["type"] as? String else { return .other }
        switch type {
        case "user_message":
            return .userMessage(text: object["text"] as? String ?? "")
        case "assistant_message":
            return .assistantMessage(
                text: object["text"] as? String ?? "",
                messageId: object["messageId"] as? String
            )
        case "reasoning":
            return .reasoning
        case "tool_call":
            let callId = object["callId"] as? String ?? ""
            let name = object["name"] as? String ?? ""
            let status = object["status"] as? String ?? "running"
            let detail = parseToolCallDetail(object["detail"] as? [String: Any])
            return .toolCall(AgentToolCall(callId: callId, name: name, status: status, detail: detail))
        case "todo":
            let rawItems = object["items"] as? [[String: Any]] ?? []
            let items = rawItems.compactMap { raw -> AgentTodoItem? in
                guard let text = raw["text"] as? String else { return nil }
                return AgentTodoItem(
                    text: text,
                    completed: raw["completed"] as? Bool ?? false,
                    status: raw["status"] as? String,
                    activeForm: raw["activeForm"] as? String
                )
            }
            return .todo(items: items)
        case "error":
            return .error(message: object["message"] as? String ?? "")
        case "compaction":
            return .compaction(status: object["status"] as? String ?? "")
        default:
            return .other
        }
    }

    private static func parseToolCallDetail(_ detail: [String: Any]?) -> AgentToolCallDetail {
        guard let detail, let type = detail["type"] as? String else { return .unknown }
        switch type {
        case "shell":
            return .shell(command: detail["command"] as? String ?? "")
        case "read":
            return .read(filePath: detail["filePath"] as? String ?? "")
        case "edit":
            return .edit(filePath: detail["filePath"] as? String ?? "")
        case "write":
            return .write(filePath: detail["filePath"] as? String ?? "")
        case "search":
            return .search(query: detail["query"] as? String ?? "", toolName: detail["toolName"] as? String)
        case "fetch":
            return .fetch(url: detail["url"] as? String ?? "")
        case "sub_agent":
            return .subAgent(
                subAgentType: detail["subAgentType"] as? String,
                description: detail["description"] as? String
            )
        case "worktree_setup":
            let branch = detail["branchName"] as? String ?? ""
            let commands = detail["commands"] as? [[String: Any]] ?? []
            let running = commands.last(where: { ($0["status"] as? String) == "running" })?["command"] as? String
            return .worktreeSetup(branchName: branch, runningCommand: running)
        case "plain_text":
            return .plainText(label: detail["label"] as? String, text: detail["text"] as? String)
        case "plan":
            return .plan(text: detail["text"] as? String ?? "")
        default:
            return .unknown
        }
    }
}

public enum AgentStreamEvent: Equatable, Sendable {
    case turnStarted
    case turnCompleted
    case turnFailed(error: String)
    case turnCanceled
    case timeline(AgentTimelineItem)
    case other

    static func parse(from object: [String: Any]) -> AgentStreamEvent {
        guard let type = object["type"] as? String else { return .other }
        switch type {
        case "turn_started":
            return .turnStarted
        case "turn_completed":
            return .turnCompleted
        case "turn_failed":
            return .turnFailed(error: object["error"] as? String ?? "")
        case "turn_canceled":
            return .turnCanceled
        case "timeline":
            guard let item = object["item"] as? [String: Any] else { return .other }
            return .timeline(AgentTimelineItem.parse(from: item))
        default:
            return .other
        }
    }
}

public struct AgentStreamMessage: Equatable, Sendable {
    public let agentId: String
    public let event: AgentStreamEvent

    public init(agentId: String, event: AgentStreamEvent) {
        self.agentId = agentId
        self.event = event
    }
}

public struct FetchAgentTimelineResponsePayload: Equatable, Sendable {
    public let requestId: String
    public let agentId: String
    public let items: [AgentTimelineItem]
    public let error: String?

    public init(requestId: String, agentId: String, items: [AgentTimelineItem], error: String? = nil) {
        self.requestId = requestId
        self.agentId = agentId
        self.items = items
        self.error = error
    }

    static func parse(from data: Data) throws -> FetchAgentTimelineResponsePayload {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let requestId = object["requestId"] as? String,
              let agentId = object["agentId"] as? String else {
            throw InboundParseError.malformed("fetch_agent_timeline_response payload")
        }
        let entries = object["entries"] as? [[String: Any]] ?? []
        let items = entries.compactMap { entry -> AgentTimelineItem? in
            guard let item = entry["item"] as? [String: Any] else { return nil }
            return AgentTimelineItem.parse(from: item)
        }
        return FetchAgentTimelineResponsePayload(
            requestId: requestId,
            agentId: agentId,
            items: items,
            error: object["error"] as? String
        )
    }
}

public struct SetAgentTimelineSubscriptionResponsePayload: Decodable, Equatable, Sendable {
    public let requestId: String
    public let agentIds: [String]
}

public struct SortKey: Encodable, Equatable, Sendable {
    public let key: String
    public let direction: String

    public init(key: String, direction: String) {
        self.key = key
        self.direction = direction
    }
}

public struct FetchAgentsOptions: Equatable, Sendable {
    public var sort: [SortKey]
    public var pageLimit: Int
    public var subscribe: Bool
    public var cursor: String?

    public init(sort: [SortKey], pageLimit: Int, subscribe: Bool, cursor: String? = nil) {
        self.sort = sort
        self.pageLimit = pageLimit
        self.subscribe = subscribe
        self.cursor = cursor
    }
}

public typealias FetchWorkspacesOptions = FetchAgentsOptions

// MARK: - Wire encoding

struct EmptyObject: Encodable {}

struct SessionEnvelope<Message: Encodable>: Encodable {
    let type = "session"
    let message: Message
}

struct HelloMessage: Encodable {
    let type = "hello"
    let clientId: String
    let clientType: String
    let protocolVersion: Int
    let appVersion: String
    let capabilities: [String: Bool]
}

struct FetchRequestMessage: Encodable {
    struct Page: Encodable {
        let limit: Int
        let cursor: String?
    }
    let type: String
    let requestId: String
    let sort: [SortKey]
    let page: Page
    let subscribe: EmptyObject?
}

struct SetAgentTimelineSubscriptionRequestMessage: Encodable {
    let type = "agent.timeline.set_subscription.request"
    let agentIds: [String]
    let requestId: String
}

struct FetchAgentTimelineRequestMessage: Encodable {
    let type = "fetch_agent_timeline_request"
    let agentId: String
    let requestId: String
    let direction: String
    let limit: Int
    let projection: String
}

// MARK: - Wire decoding

enum InboundMessage: Equatable {
    case pong
    case serverInfo(ServerInfo)
    case agentUpdate(AgentUpdate)
    case agentStream(AgentStreamMessage)
    case workspaceUpdate(WorkspaceUpdate)
    /// A `*_response` session message; `payload` is its payload re-serialized for typed decoding.
    case response(requestId: String, type: String, payload: Data)
    case rpcError(requestId: String, error: String)
    case other(type: String)
}

enum InboundParseError: Error, Equatable {
    case notAnObject
    case missingType
    case malformed(String)
}

enum InboundParser {
    static func parse(_ text: String) throws -> InboundMessage {
        guard let root = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw InboundParseError.notAnObject
        }
        guard let envelopeType = root["type"] as? String else { throw InboundParseError.missingType }
        if envelopeType == "pong" { return .pong }
        guard envelopeType == "session", let message = root["message"] as? [String: Any] else {
            return .other(type: envelopeType)
        }
        guard let type = message["type"] as? String else { throw InboundParseError.missingType }
        let payload = message["payload"] as? [String: Any] ?? [:]
        switch type {
        case "status":
            guard payload["status"] as? String == "server_info" else { return .other(type: "status") }
            guard let serverId = (payload["serverId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !serverId.isEmpty else {
                throw InboundParseError.malformed("server_info without serverId")
            }
            return .serverInfo(ServerInfo(serverId: serverId, hostname: payload["hostname"] as? String))
        case "agent_update":
            switch payload["kind"] as? String {
            case "upsert":
                // Narrowed to a dictionary, not merely checked for presence.
                // JSON `null` decodes to `NSNull`, which is not nil, and
                // handing that to `JSONSerialization.data(withJSONObject:)`
                // raises an Objective-C exception rather than throwing — so the
                // catch in `DaemonSession.handleFrame` cannot see it and the
                // process dies. Same for a number, a string or an array.
                guard let agent = payload["agent"] as? [String: Any] else {
                    throw InboundParseError.malformed("agent upsert without an agent object")
                }
                return .agentUpdate(.upsert(try decode(AgentSnapshot.self, from: agent)))
            case "remove":
                guard let agentId = payload["agentId"] as? String else {
                    throw InboundParseError.malformed("agent remove without agentId")
                }
                return .agentUpdate(.remove(agentId: agentId))
            default:
                throw InboundParseError.malformed("agent_update kind")
            }
        case "agent_stream":
            guard let agentId = payload["agentId"] as? String,
                  let eventObject = payload["event"] as? [String: Any] else {
                return .other(type: "agent_stream")
            }
            return .agentStream(AgentStreamMessage(
                agentId: agentId,
                event: AgentStreamEvent.parse(from: eventObject)
            ))
        case "workspace_update":
            switch payload["kind"] as? String {
            case "upsert":
                // A dictionary, for the same reason as `agent` above: `null`
                // here is `NSNull`, and encoding it raises rather than throws.
                guard let workspace = payload["workspace"] as? [String: Any] else {
                    throw InboundParseError.malformed("workspace upsert without a workspace object")
                }
                return .workspaceUpdate(.upsert(try decode(WorkspaceDescriptor.self, from: workspace)))
            case "remove":
                // The removal field here is `id`; `agent_update`'s is `agentId`.
                guard let id = payload["id"] as? String else {
                    throw InboundParseError.malformed("workspace remove without id")
                }
                return .workspaceUpdate(.remove(id: id))
            default:
                throw InboundParseError.malformed("workspace_update kind")
            }
        case "rpc_error":
            guard let requestId = payload["requestId"] as? String else { return .other(type: type) }
            return .rpcError(requestId: requestId, error: payload["error"] as? String ?? "rpc_error")
        default:
            if (type.hasSuffix("_response") || type.hasSuffix(".response")), let requestId = payload["requestId"] as? String {
                let data = try JSONSerialization.data(withJSONObject: payload)
                return .response(requestId: requestId, type: type, payload: data)
            }
            return .other(type: type)
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, from object: Any) throws -> T {
        // The callers all narrow to a dictionary first, so this is the belt to
        // that braces: `data(withJSONObject:)` raises an uncatchable
        // Objective-C exception for a top-level value that is not an array or
        // an object. The other call, in the `_response` branch, is safe by
        // construction — its argument is the `[String: Any]` the frame was
        // already narrowed to — so this is the only place the raising API can
        // be reached with a value this module has not checked.
        guard JSONSerialization.isValidJSONObject(object) else {
            throw InboundParseError.malformed("\(type) payload is not a JSON object")
        }
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(type, from: data)
    }
}
