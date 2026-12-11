import Foundation
import Testing
@testable import PaseoIconCore

struct AgentLiveActivityTests {
    @Test
    func prioritizesRunningToolOverAssistantAndTodo() {
        var state = AgentLiveActivityState()
        state.apply(.timeline(.assistantMessage(text: "Checking configuration", messageId: "m1")))
        #expect(state.summaryText == "Checking configuration")

        state.apply(.timeline(.todo(items: [
            AgentTodoItem(text: "Inspect daemon", completed: false, status: "in_progress", activeForm: "Inspecting daemon"),
        ])))
        #expect(state.summaryText == "Inspecting daemon")

        state.apply(.timeline(.toolCall(AgentToolCall(
            callId: "c1",
            name: "read_file",
            status: "running",
            detail: .read(filePath: "/Users/smile/git/paseo-menubar/MenuBarLabel.swift")
        ))))
        #expect(state.summaryText == L10n.format("Reading %@", "MenuBarLabel.swift"))

        // An unknown detail update for the same callId must not erase the richer label.
        state.apply(.timeline(.toolCall(AgentToolCall(
            callId: "c1",
            name: "read_file",
            status: "running",
            detail: .unknown
        ))))
        #expect(state.summaryText == L10n.format("Reading %@", "MenuBarLabel.swift"))

        // Once the tool completes, active in_progress todo takes over.
        state.apply(.timeline(.toolCall(AgentToolCall(
            callId: "c1",
            name: "read_file",
            status: "completed",
            detail: .unknown
        ))))
        #expect(state.summaryText == "Inspecting daemon")
    }

    @Test
    func mergesStreamingAssistantChunksAndIgnoresReasoning() {
        var state = AgentLiveActivityState()
        state.apply(.timeline(.assistantMessage(text: "### Status\n- ", messageId: "m1")))
        state.apply(.timeline(.assistantMessage(text: "Updating **MenuBarLabel.swift** ", messageId: "m1")))
        state.apply(.timeline(.assistantMessage(text: "with live stream", messageId: "m1")))
        #expect(state.summaryText == "Updating MenuBarLabel.swift with live stream")

        // Reasoning must be ignored and must not displace the live output.
        state.apply(.timeline(.reasoning))
        #expect(state.summaryText == "Updating MenuBarLabel.swift with live stream")
    }

    @Test
    func seedOnlyUsesCurrentTurnAfterLatestUserMessage() {
        var state = AgentLiveActivityState()
        state.seed(from: [
            .userMessage(text: "Turn 1"),
            .assistantMessage(text: "Old reply from turn 1", messageId: "old"),
            .userMessage(text: "Turn 2"),
        ])
        #expect(state.summaryText == nil)

        state.seed(from: [
            .userMessage(text: "Turn 1"),
            .assistantMessage(text: "Old reply", messageId: "old"),
            .userMessage(text: "Turn 2"),
            .toolCall(AgentToolCall(
                callId: "c2",
                name: "shell",
                status: "running",
                detail: .shell(command: "npm test\necho done")
            )),
        ])
        #expect(state.summaryText == L10n.format("Running %@", "npm test"))
    }

    @Test
    func parsesDotResponseAndAgentStream() throws {
        let subResp = #"{"type":"session","message":{"type":"agent.timeline.set_subscription.response","payload":{"requestId":"r1","agentIds":["a1"]}}}"#
        let parsedResp = try InboundParser.parse(subResp)
        guard case .response(let reqId, let type, _) = parsedResp else {
            Issue.record("Expected .response for dotted response type")
            return
        }
        #expect(reqId == "r1")
        #expect(type == "agent.timeline.set_subscription.response")

        let streamMsg = #"{"type":"session","message":{"type":"agent_stream","payload":{"agentId":"a1","timestamp":"2026-01-01T00:00:00Z","event":{"type":"timeline","provider":"claude","item":{"type":"tool_call","callId":"tc1","name":"Bash","status":"running","detail":{"type":"shell","command":"swift build"}}}}}}"#
        let parsedStream = try InboundParser.parse(streamMsg)
        guard case .agentStream(let msg) = parsedStream else {
            Issue.record("Expected .agentStream")
            return
        }
        #expect(msg.agentId == "a1")
        #expect(msg.event == .timeline(.toolCall(AgentToolCall(
            callId: "tc1",
            name: "Bash",
            status: "running",
            detail: .shell(command: "swift build")
        ))))
    }
}
