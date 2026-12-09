import Foundation
import Testing
@testable import PigeonCore

@Test func extractsLastDraftBlock() {
    let text = "a <draft>first</draft> b <draft>\n second \n</draft> c"
    #expect(DraftExtractor.lastDraft(in: text) == "second")
    #expect(DraftExtractor.stripDrafts(from: text) == "a  b  c")
}

@Test func noDraftReturnsNil() {
    #expect(DraftExtractor.lastDraft(in: "pas de brouillon") == nil)
}

@Test func mockFiltersAndSortsByPriority() async throws {
    let service = MockService()
    let flagged = try await service.mails(flagged: true, category: nil)
    #expect(flagged.map(\.id) == ["m1", "m2", "m3"])
    #expect(flagged.allSatisfy { $0.body == nil })
    let ads = try await service.mails(flagged: nil, category: .ad)
    #expect(ads.count == 4)
}

@MainActor @Test func resolvingApprovalRemovesIt() async {
    let model = AppModel(service: MockService())
    await model.open(.approvals)
    #expect(model.approvals.count == 3)
    await model.resolve(model.approvals[0], approve: true)
    #expect(model.approvals.count == 2)
    #expect(model.counts[.approvals] == 2)
}

@MainActor @Test func batchApprovalClearsAllPendingOfAKind() async {
    let model = AppModel(service: MockService())
    await model.open(.approvals)
    let unsubscribes = model.approvals.filter { $0.kind == .unsubscribe }
    await model.resolve(batch: unsubscribes, approve: true)
    #expect(model.approvals.map(\.kind) == [.delete])
    #expect(model.lastError == nil)
}
