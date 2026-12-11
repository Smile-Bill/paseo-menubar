import Foundation

/// Tracks the live execution state of a single running agent turn from
/// `fetch_agent_timeline_response` and `agent_stream` events.
///
/// Surfaces the currently running tool call / active step / latest assistant
/// output text while ignoring internal reasoning traces.
public struct AgentLiveActivityState: Equatable, Sendable {
    private struct ActiveTool: Equatable, Sendable {
        let callId: String
        var label: String
        var hasDetail: Bool
    }

    private enum Focus: Equatable, Sendable {
        case tool
        case todo
        case assistant
    }

    private static let maxAssistantBufferChars = 4000

    private var activeTools: [ActiveTool] = []
    private var lastToolLabel: String?
    private var activeTodo: String?
    private var assistantMessageId: String?
    private var assistantBuffer: String = ""
    private var latestAssistantSnippet: String?
    private var lastItemWasAssistant = false
    private var lastFocus: Focus?
    private var compacting = false

    public init() {}

    /// The single-line live execution text to show in the menu bar, or nil
    /// when nothing from the current turn has arrived yet (caller falls back
    /// to the session title).
    public var summaryText: String? {
        if let running = activeTools.last?.label, !running.isEmpty {
            return running
        }
        if compacting {
            return L10n.text("Compacting context…")
        }
        if lastFocus == .assistant, let snippet = latestAssistantSnippet, !snippet.isEmpty {
            return snippet
        }
        if let todo = activeTodo, !todo.isEmpty {
            return todo
        }
        if lastFocus == .tool, let lastTool = lastToolLabel, !lastTool.isEmpty {
            return lastTool
        }
        if let snippet = latestAssistantSnippet, !snippet.isEmpty {
            return snippet
        }
        if let lastTool = lastToolLabel, !lastTool.isEmpty {
            return lastTool
        }
        return nil
    }

    /// Seeds state from a projected timeline tail, considering only items from
    /// the current turn (after the latest `user_message`).
    public mutating func seed(from items: [AgentTimelineItem]) {
        resetTurn()
        let startIndex: Int
        if let lastUserIndex = items.lastIndex(where: {
            if case .userMessage = $0 { return true }
            return false
        }) {
            startIndex = items.index(after: lastUserIndex)
        } else {
            startIndex = items.startIndex
        }
        guard startIndex < items.endIndex else { return }
        for item in items[startIndex...] {
            apply(.timeline(item))
        }
    }

    public mutating func apply(_ event: AgentStreamEvent) {
        switch event {
        case .turnStarted:
            resetTurn()
        case .turnCompleted, .turnCanceled, .turnFailed:
            activeTools.removeAll()
            compacting = false
        case .timeline(let item):
            applyTimelineItem(item)
        case .other:
            break
        }
    }

    private mutating func resetTurn() {
        activeTools.removeAll()
        lastToolLabel = nil
        activeTodo = nil
        assistantMessageId = nil
        assistantBuffer = ""
        latestAssistantSnippet = nil
        lastItemWasAssistant = false
        lastFocus = nil
        compacting = false
    }

    private mutating func applyTimelineItem(_ item: AgentTimelineItem) {
        switch item {
        case .userMessage:
            resetTurn()
        case .reasoning, .other:
            break
        case .compaction(let status):
            lastItemWasAssistant = false
            compacting = (status == "loading")
        case .error(let message):
            lastItemWasAssistant = false
            activeTools.removeAll()
            if let cleaned = AgentLiveActivityFormatter.cleanSingleLine(message) {
                lastToolLabel = cleaned
                lastFocus = .tool
            }
        case .todo(let items):
            lastItemWasAssistant = false
            if let inProgress = items.first(where: { $0.status == "in_progress" }) {
                let raw = inProgress.activeForm ?? inProgress.text
                activeTodo = AgentLiveActivityFormatter.cleanSingleLine(raw)
                    ?? AgentLiveActivityFormatter.cleanSingleLine(inProgress.text)
                if activeTodo != nil {
                    lastFocus = .todo
                }
            } else {
                activeTodo = nil
            }
        case .toolCall(let call):
            lastItemWasAssistant = false
            compacting = false
            let formatted = AgentLiveActivityFormatter.formatToolCall(call)
            let isRunning = call.status == "running"
            if let index = activeTools.firstIndex(where: { !call.callId.isEmpty && $0.callId == call.callId }) {
                let resolvedLabel = (formatted.hasDetail || !activeTools[index].hasDetail)
                    ? formatted.label
                    : activeTools[index].label
                let resolvedHasDetail = formatted.hasDetail || activeTools[index].hasDetail
                if isRunning {
                    activeTools[index].label = resolvedLabel
                    activeTools[index].hasDetail = resolvedHasDetail
                    lastToolLabel = resolvedLabel
                    lastFocus = .tool
                } else {
                    activeTools.remove(at: index)
                    if !resolvedLabel.isEmpty {
                        lastToolLabel = resolvedLabel
                        lastFocus = .tool
                    }
                }
            } else if isRunning {
                if !formatted.label.isEmpty {
                    activeTools.append(ActiveTool(callId: call.callId, label: formatted.label, hasDetail: formatted.hasDetail))
                    lastToolLabel = formatted.label
                    lastFocus = .tool
                }
            } else if !formatted.label.isEmpty {
                lastToolLabel = formatted.label
                lastFocus = .tool
            }
        case .assistantMessage(let text, let messageId):
            compacting = false
            let continuesCurrent = lastItemWasAssistant &&
                (messageId == nil || messageId == assistantMessageId)
            if continuesCurrent {
                assistantBuffer.append(text)
            } else {
                assistantMessageId = messageId
                assistantBuffer = text
            }
            if assistantBuffer.count > Self.maxAssistantBufferChars {
                assistantBuffer = String(assistantBuffer.suffix(Self.maxAssistantBufferChars))
            }
            lastItemWasAssistant = true
            if let snippet = AgentLiveActivityFormatter.cleanAssistantSnippet(assistantBuffer) {
                latestAssistantSnippet = snippet
                lastFocus = .assistant
            }
        }
    }
}

public enum AgentLiveActivityFormatter {
    private static let maxSnippetChars = 180

    static func formatToolCall(_ call: AgentToolCall) -> (label: String, hasDetail: Bool) {
        switch call.detail {
        case .shell(let command):
            if let cmd = firstMeaningfulLine(command) {
                return (L10n.format("Running %@", truncate(cmd, limit: 120)), true)
            }
            return (L10n.text("Running command"), false)
        case .read(let filePath):
            if let name = displayFileName(filePath) {
                return (L10n.format("Reading %@", name), true)
            }
            return (L10n.text("Reading file"), false)
        case .edit(let filePath):
            if let name = displayFileName(filePath) {
                return (L10n.format("Editing %@", name), true)
            }
            return (L10n.text("Editing file"), false)
        case .write(let filePath):
            if let name = displayFileName(filePath) {
                return (L10n.format("Writing %@", name), true)
            }
            return (L10n.text("Writing file"), false)
        case .search(let query, _):
            if let q = cleanSingleLine(query) {
                return (L10n.format("Searching %@", truncate(q, limit: 100)), true)
            }
            return (L10n.text("Searching"), false)
        case .fetch(let url):
            if let target = displayURL(url) {
                return (L10n.format("Fetching %@", target), true)
            }
            return (L10n.text("Fetching"), false)
        case .subAgent(let subAgentType, let description):
            if let desc = cleanSingleLine(description ?? "") {
                return (L10n.format("Subagent: %@", truncate(desc, limit: 100)), true)
            }
            if let kind = cleanSingleLine(subAgentType ?? "") {
                return (L10n.format("Subagent: %@", kind), true)
            }
            return (L10n.text("Running subagent"), false)
        case .worktreeSetup(let branchName, let runningCommand):
            if let cmd = firstMeaningfulLine(runningCommand ?? "") {
                return (L10n.format("Running %@", truncate(cmd, limit: 100)), true)
            }
            if let branch = cleanSingleLine(branchName) {
                return (L10n.format("Setting up %@", branch), true)
            }
            return (L10n.text("Setting up workspace"), false)
        case .plainText(let label, let text):
            let cleanLabel = cleanSingleLine(label ?? "")
            let cleanText = firstMeaningfulLine(text ?? "")
            if let cleanLabel, let cleanText, !cleanText.hasPrefix(cleanLabel) {
                return (truncate("\(cleanLabel): \(cleanText)", limit: 120), true)
            }
            if let cleanLabel {
                return (truncate(cleanLabel, limit: 120), true)
            }
            if let cleanText {
                return (truncate(cleanText, limit: 120), true)
            }
            return fallbackToolName(call.name)
        case .plan(let text):
            if let line = cleanAssistantSnippet(text) {
                return (truncate(line, limit: 120), true)
            }
            return (L10n.text("Updating plan"), false)
        case .unknown:
            return fallbackToolName(call.name)
        }
    }

    private static func fallbackToolName(_ name: String) -> (label: String, hasDetail: Bool) {
        if let cleaned = cleanSingleLine(name) {
            return (L10n.format("Using %@", cleaned), false)
        }
        return ("", false)
    }

    /// Extracts the latest meaningful single-line snippet from streaming
    /// assistant markdown text, skipping blank lines, fences, and dividers.
    public static func cleanAssistantSnippet(_ raw: String) -> String? {
        let lines = raw.components(separatedBy: .newlines)
        for line in lines.reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { continue }
            if isHorizontalRuleOrTableDivider(trimmed) { continue }
            if let cleaned = stripMarkdown(trimmed), !cleaned.isEmpty {
                return truncate(cleaned, limit: maxSnippetChars)
            }
        }
        return nil
    }

    static func cleanSingleLine(_ raw: String) -> String? {
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
    }

    private static func firstMeaningfulLine(_ raw: String) -> String? {
        for line in raw.components(separatedBy: .newlines) {
            if let cleaned = cleanSingleLine(line) {
                return cleaned
            }
        }
        return nil
    }

    private static func displayFileName(_ filePath: String) -> String? {
        let trimmed = filePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let name = (trimmed as NSString).lastPathComponent
        return name.isEmpty ? trimmed : name
    }

    private static func displayURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), let host = url.host, !host.isEmpty {
            let path = url.path
            if path.isEmpty || path == "/" { return host }
            return truncate("\(host)\(path)", limit: 90)
        }
        return truncate(trimmed, limit: 90)
    }

    private static func isHorizontalRuleOrTableDivider(_ line: String) -> Bool {
        let stripped = line.replacingOccurrences(of: " ", with: "")
        guard !stripped.isEmpty else { return true }
        return stripped.allSatisfy { $0 == "-" || $0 == "*" || $0 == "_" || $0 == "|" || $0 == ":" }
    }

    private static func stripMarkdown(_ line: String) -> String? {
        var text = line
        // Strip leading headings, blockquotes, and list markers.
        while true {
            let before = text
            text = text.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("#") {
                let afterHashes = text.drop(while: { $0 == "#" })
                if afterHashes.first == " " || afterHashes.isEmpty {
                    text = String(afterHashes).trimmingCharacters(in: .whitespaces)
                }
            } else if text.hasPrefix(">") {
                text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
            } else if text.hasPrefix("- ") || text.hasPrefix("* ") || text.hasPrefix("+ ") {
                text = String(text.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else if let range = text.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) {
                text.removeSubrange(range)
            }
            if text == before { break }
        }
        // Simplify markdown links `[label](url)` -> `label`.
        text = text.replacingOccurrences(
            of: #"\[([^\]]+)\]\([^)]+\)"#,
            with: "$1",
            options: .regularExpression
        )
        // Strip inline emphasis and code backticks.
        text = text.replacingOccurrences(of: "**", with: "")
        text = text.replacingOccurrences(of: "__", with: "")
        text = text.replacingOccurrences(of: "`", with: "")
        return cleanSingleLine(text)
    }

    private static func truncate(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(max(limit - 1, 1))) + "…"
    }
}
