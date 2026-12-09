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

@Test func policyDeletesAdsAtNinetyPercentOnly() throws {
    let mails = MockService.fixture(now: .now)
    let ad = try #require(mails.first { $0.id == "m11" })         // ad, 0.92 / 0.90
    let work = try #require(mails.first { $0.id == "m1" })        // work, flagged
    let deleteAd = Approval(id: 1, mailID: "m11", kind: .delete, reasons: [], createdAt: .now)
    let deleteWork = Approval(id: 2, mailID: "m1", kind: .delete, reasons: [], createdAt: .now)

    #expect(AutonomyPolicy.assisted.verdict(for: deleteAd, mail: ad) == .act(confidence: 0.9))
    var strict = AutonomyPolicy.assisted
    strict.deleteThreshold = 0.95
    #expect(strict.verdict(for: deleteAd, mail: ad) != .act(confidence: 0.9))
    #expect(AutonomyPolicy.assisted.verdict(for: deleteWork, mail: work) == .ask("Catégorie protégée : Travail"))
    #expect(AutonomyPolicy.manual.verdict(for: deleteAd, mail: ad) == .ask("Action automatique désactivée"))
    var dryRun = AutonomyPolicy.assisted
    dryRun.applyToGmail = false
    #expect(dryRun.verdict(for: deleteAd, mail: ad) == .ask("Tri à blanc : Gmail n'est pas modifié"))
}

@MainActor @Test func autopilotApprovesOnlyWhatPolicyAllows() async {
    let model = AppModel(service: MockService(), policy: .assisted)
    await model.autopilot()
    // m11 delete (0.90) is auto-approved; unsubscribes stay (autoUnsubscribe off).
    #expect(model.autoLog.map(\.mailID) == ["m11"])
    #expect(model.approvals.map(\.kind) == [.unsubscribe, .unsubscribe])
}
