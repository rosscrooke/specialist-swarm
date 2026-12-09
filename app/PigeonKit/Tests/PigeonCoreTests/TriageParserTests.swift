import Testing
@testable import PigeonCore

@Test func parsesTriageBlockFromSampleReply() {
    let items = TriageParser.mailItems(in: MockBackend.sampleReply)
    #expect(items.count == 8)
    #expect(items.first?.action == .reply)
    #expect(items.first?.priority == .urgent)
}

@Test func reducerAppendsStreamedChunksToSameMessage() {
    var r = EventReducer()
    r.apply(.agentText(id: "a", text: "Bon"))
    r.apply(.agentText(id: "a", text: "jour"))
    #expect(r.messages.count == 1)
    #expect(r.messages[0].text == "Bonjour")
}
