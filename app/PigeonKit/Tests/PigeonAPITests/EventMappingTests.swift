import Foundation
import Testing
import PigeonCore
@testable import PigeonAPI

// Fixtures follow the shapes in anthropic SDK 2.18.0 `types/beta/sessions/beta_managed_agents_*.py`.

private func map(_ json: String) throws -> AgentEvent {
    try AgentEventMapper.event(fromJSON: Data(json.utf8))
}

@Test func mapsUserMessage() throws {
    let event = try map("""
    {"id":"sevt_01","type":"user.message","processed_at":"2026-04-10T12:00:00.123456Z",
     "content":[{"type":"text","text":"Trie ma boîte "},{"type":"text","text":"de réception"}]}
    """)
    #expect(event == .userMessage(id: "sevt_01", text: "Trie ma boîte de réception"))
}

@Test func mapsAgentMessageKeepingOnlyTextBlocks() throws {
    let event = try map("""
    {"id":"sevt_02","type":"agent.message","processed_at":"2026-04-10T12:00:01Z",
     "content":[{"type":"text","text":"Voici le tri."},{"type":"redacted"}]}
    """)
    #expect(event == .agentText(id: "sevt_02", text: "Voici le tri."))
}

@Test(arguments: ["agent.tool_use", "agent.mcp_tool_use", "agent.custom_tool_use"])
func mapsToolUses(type: String) throws {
    let event = try map("""
    {"id":"sevt_03","type":"\(type)","name":"read_inbox","input":{"limit":20},
     "mcp_server_name":"gmail","processed_at":"2026-04-10T12:00:02Z"}
    """)
    #expect(event == .toolUse(name: "read_inbox"))
}

@Test func mapsThreadEvents() throws {
    #expect(try map("""
    {"id":"sevt_04","type":"session.thread_created","agent_name":"Triage Specialist",
     "session_thread_id":"sthr_1","processed_at":"2026-04-10T12:00:03Z","workflow_run_id":null}
    """) == .threadCreated(agentName: "Triage Specialist"))
    #expect(try map("""
    {"id":"sevt_05","type":"agent.thread_message_sent","to_agent_name":"Triage Specialist",
     "to_session_thread_id":"sthr_1","content":[{"type":"text","text":"go"}],"processed_at":"2026-04-10T12:00:04Z"}
    """) == .delegated(toAgent: "Triage Specialist"))
    #expect(try map("""
    {"id":"sevt_06","type":"agent.thread_message_received","from_agent_name":"Triage Specialist",
     "from_session_thread_id":"sthr_1","content":[{"type":"text","text":"done"}],"processed_at":"2026-04-10T12:00:05Z"}
    """) == .replied(fromAgent: "Triage Specialist"))
}

@Test func missingPeerNameMeansPrimaryAgent() throws {
    let event = try map("""
    {"id":"sevt_07","type":"agent.thread_message_sent","to_session_thread_id":"sthr_0",
     "content":[],"processed_at":"2026-04-10T12:00:06Z"}
    """)
    #expect(event == .delegated(toAgent: "coordinator"))
}

@Test func mapsStatusEvents() throws {
    #expect(try map(#"{"id":"e","type":"session.status_running","processed_at":"2026-04-10T12:00:00Z"}"#) == .running)
    #expect(try map("""
    {"id":"e","type":"session.status_idle","processed_at":"2026-04-10T12:00:00Z",
     "stop_reason":{"type":"end_turn"},"stop_details":null}
    """) == .idle)
}

@Test func unknownTypeBecomesOther() throws {
    #expect(try map(#"{"id":"e","type":"session.thread_status_running","processed_at":"2026-04-10T12:00:00Z"}"#)
        == .other(type: "session.thread_status_running"))
    #expect(try map(#"{"type":"span.model_request_start","content":"not-an-array"}"#)
        == .other(type: "span.model_request_start"))
}

@Test func decodesSessionsPage() throws {
    let json = """
    {"data":[{"id":"sesn_01","type":"session","title":"Tri du matin","status":"idle",
              "created_at":"2026-04-10T08:00:00.123456Z","updated_at":"2026-04-10T08:05:00Z",
              "agent":{"id":"agent_01"},"environment_id":"env_01","metadata":{},"resources":[],
              "outcome_evaluations":[],"stats":{},"usage":{},"vault_ids":[]},
             {"id":"sesn_02","type":"session","title":null,
              "created_at":"2026-04-09T08:00:00Z","updated_at":"2026-04-09T08:00:00Z"}],
     "next_page":"cursor_abc","prev_page":null}
    """
    let page = try WireCoding.decoder().decode(WirePage<WireSession>.self, from: Data(json.utf8))
    #expect(page.nextPage == "cursor_abc")
    let conversations = page.data.map(\.conversation)
    #expect(conversations.map(\.id) == ["sesn_01", "sesn_02"])
    #expect(conversations[0].title == "Tri du matin")
    #expect(conversations[1].title == "Untitled conversation")
    let expected = try Date("2026-04-10T08:00:00.123Z", strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    #expect(abs(conversations[0].createdAt.timeIntervalSince(expected)) < 0.001)
}

@Test func parsesRFC3339Variants() {
    #expect(WireCoding.parseRFC3339("2026-04-10T08:00:00Z") != nil)
    #expect(WireCoding.parseRFC3339("2026-04-10T08:00:00.5Z") != nil)
    #expect(WireCoding.parseRFC3339("2026-04-10T08:00:00.123456789+02:00") != nil)
    #expect(WireCoding.parseRFC3339("yesterday") == nil)
}

@Test func extractsAPIErrorMessage() {
    let body = Data(#"{"type":"error","error":{"type":"not_found_error","message":"session not found"},"request_id":"req_1"}"#.utf8)
    let detail = WireCoding.errorDetail(from: body)
    #expect(detail.type == "not_found_error")
    #expect(detail.message == "session not found")
    #expect(WireCoding.errorDetail(from: Data("Bad Gateway".utf8)).message == "Bad Gateway")
}

@Test func mapsSessionErrorToErrorEvent() throws {
    let json = #"{"type":"session.error","id":"e1","error":{"type":"model_overloaded_error","message":"Overloaded","retry_status":{"type":"retrying"}}}"#
    #expect(try AgentEventMapper.event(fromJSON: Data(json.utf8)) == .error(message: "Overloaded"))
}
