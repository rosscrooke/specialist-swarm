import Foundation
import Testing
import PigeonCore
@testable import PigeonAPI

/// Runs raw stream bytes through splitter + parser, as `ManagedAgentsBackend.send` does.
private func messages(_ raw: String) -> [SSEMessage] {
    var splitter = SSELineSplitter()
    var parser = SSEParser()
    var out: [SSEMessage] = []
    for byte in Array(raw.utf8) {
        if let line = splitter.feed(byte), let message = parser.feed(line: line) { out.append(message) }
    }
    if let line = splitter.flush(), let message = parser.feed(line: line) { out.append(message) }
    if let message = parser.finish() { out.append(message) }
    return out
}

@Test func splitterKeepsEmptyLinesAndStripsCR() {
    var splitter = SSELineSplitter()
    var lines: [String] = []
    for byte in Array("a\r\n\nb\n".utf8) {
        if let line = splitter.feed(byte) { lines.append(line) }
    }
    #expect(lines == ["a", "", "b"])
}

@Test func parsesNamedEventsSeparatedByBlankLines() {
    let raw = """
    event: session.status_running
    data: {"id":"e1","type":"session.status_running","processed_at":"2026-04-10T12:00:00Z"}

    : keep-alive comment
    event: ping
    data: {"type": "ping"}

    event: agent.message
    data: {"id":"e2","type":"agent.message","content":[{"type":"text","text":"Bonjour"}],"processed_at":"2026-04-10T12:00:01Z"}


    """
    let parsed = messages(raw)
    #expect(parsed.map(\.event) == ["session.status_running", "ping", "agent.message"])
    #expect(parsed[2].data.contains("Bonjour"))
}

@Test func joinsMultiLineDataAndFlushesAtEnd() {
    let parsed = messages("data:line1\ndata: line2")
    #expect(parsed == [SSEMessage(event: nil, data: "line1\nline2", id: nil)])
}

@Test func streamEventsMapAndStopAtIdle() throws {
    let raw = """
    event: ping
    data: {"type":"ping"}

    event: session.thread_created
    data: {"id":"e1","type":"session.thread_created","agent_name":"Triage","session_thread_id":"sthr_1","processed_at":"2026-04-10T12:00:00Z"}

    event: agent.message
    data: {"id":"e2","type":"agent.message","content":[{"type":"text","text":"Fini."}],"processed_at":"2026-04-10T12:00:01Z"}

    event: session.status_idle
    data: {"id":"e3","type":"session.status_idle","stop_reason":{"type":"end_turn"},"processed_at":"2026-04-10T12:00:02Z"}


    """
    let mapped = try messages(raw).compactMap(AgentEventMapper.streamEvent(from:))
    #expect(mapped.map(\.event) == [.threadCreated(agentName: "Triage"), .agentText(id: "e2", text: "Fini."), .idle])
    #expect(mapped.map(\.endsTurn) == [false, false, true])
}

@Test func errorEventThrowsWithMessage() {
    let message = SSEMessage(
        event: "error",
        data: #"{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#,
        id: nil)
    #expect(throws: ManagedAgentsError.stream(type: "overloaded_error", message: "Overloaded")) {
        try AgentEventMapper.streamEvent(from: message)
    }
}
