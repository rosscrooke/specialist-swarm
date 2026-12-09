import Foundation
import Testing
import PigeonCore
@testable import PigeonHTTP

private func utc(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int, _ frac: Double = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let base = calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    return base.addingTimeInterval(frac)
}

@Suite struct WireDateTests {
    @Test(arguments: [
        ("2026-12-09T07:12:03", utc(2026, 12, 9, 7, 12, 3)),
        ("2026-12-09 07:12:03", utc(2026, 12, 9, 7, 12, 3)),
        ("2026-12-09T07:12:03Z", utc(2026, 12, 9, 7, 12, 3)),
        ("2026-12-09T07:12:03.123456", utc(2026, 12, 9, 7, 12, 3, 0.123456)),
        ("2026-12-09T07:12:03.123456Z", utc(2026, 12, 9, 7, 12, 3, 0.123456)),
        ("2026-12-09T08:12:03.5+01:00", utc(2026, 12, 9, 7, 12, 3, 0.5)),
        ("2026-12-09T02:12:03-0500", utc(2026, 12, 9, 7, 12, 3)),
        ("2026-12-09T07:12:03+00:00", utc(2026, 12, 9, 7, 12, 3)),
    ])
    func parses(input: String, expected: Date) throws {
        let date = try #require(WireDate.parse(input))
        #expect(abs(date.timeIntervalSince(expected)) < 0.000_001)
    }

    @Test(arguments: ["", "2026-12-09", "not a date", "2026-12-09T07:12:03+1", "2026-12-09T07:12:03.Z", "2026-12-09T07:12:03 trailing"])
    func rejects(input: String) {
        #expect(WireDate.parse(input) == nil)
    }
}

@Suite struct DecodingTests {
    @Test func mailOutWithDecisionIgnoresExtraFields() throws {
        let mails = try Wire.decodeMails(Fixtures.data("[\(Fixtures.mailOut), \(Fixtures.undecidedMailOut)]"))
        #expect(mails.count == 2)
        let mail = mails[0]
        #expect(mail.id == "18c1")
        #expect(mail.threadID == "18c0")
        #expect(mail.fromName == "Alice Martin")
        #expect(mail.fromAddr == "alice@acme.com")
        #expect(mail.to == ["me@example.com"])
        #expect(mail.labels == ["INBOX", "UNREAD"])
        #expect(mail.body == nil)
        #expect(abs(mail.date.timeIntervalSince(utc(2026, 12, 9, 7, 12, 3, 0.123456))) < 0.000_001)
        let decision = try #require(mail.decision)
        #expect(decision == Decision(mailID: "18c1", category: .work, priority: 92, flagToday: true, needsReply: true,
                                     priorityReason: "Client VIP, échéance demain", summary: "Relance sur le devis Q4",
                                     triageAdConfidence: 0.02, verifierAdConfidence: nil, deleteCandidate: false,
                                     deleteReason: nil))

        #expect(mails[1].decision == nil)
        #expect(mails[1].cc == ["x@example.com"])
        #expect(mails[1].displaySender == "promo@shop.fr")
        #expect(mails[1].date == utc(2026, 12, 9, 6, 0, 0)) // naive → UTC
    }

    @Test func mailDetailHasBodyAndOffsetDate() throws {
        let mail = try Wire.decodeMail(Fixtures.data(Fixtures.mailDetail))
        #expect(mail.body == "Bonjour,\nvoici le devis.")
        #expect(abs(mail.date.timeIntervalSince(utc(2026, 12, 9, 7, 12, 3, 0.5))) < 0.000_001)
    }

    @Test func unknownCategoryFallsBackToOther() throws {
        let json = Fixtures.decision.replacingOccurrences(of: "\"work\"", with: "\"spam\"")
        let mail = Fixtures.mailOut.replacingOccurrences(of: Fixtures.decision, with: json)
        #expect(try Wire.decodeMail(Fixtures.data(mail)).decision?.category == .other)
    }

    @Test func digest() throws {
        let digest = try Wire.decodeDigest(Fixtures.data(Fixtures.digest))
        #expect(digest.runID == "run_20261209_0700")
        #expect(digest.digest.hasPrefix("## Aujourd'hui"))
        #expect(digest.flagged.map(\.id) == ["18c1"])
        let finished = try #require(digest.finishedAt)
        #expect(abs(finished.timeIntervalSince(utc(2026, 12, 9, 7, 4, 59, 0.000123))) < 0.000_001)
    }

    @Test func digestWithNullFinishedAtAndIntRunID() throws {
        let digest = try Wire.decodeDigest(Fixtures.data(#"{"run_id": 7, "finished_at": null, "digest": "", "flagged": []}"#))
        #expect(digest.runID == "7")
        #expect(digest.finishedAt == nil)
    }

    @Test func approvals() throws {
        let approvals = try Wire.decodeApprovals(Fixtures.data(Fixtures.approvals))
        #expect(approvals.count == 2)
        #expect(approvals[0].id == 3)
        #expect(approvals[0].mailID == "18c2")
        #expect(approvals[0].kind == .unsubscribe)
        #expect(approvals[0].reasons == ["GET-only List-Unsubscribe"])
        #expect(approvals[0].status == .pending)
        #expect(abs(approvals[0].createdAt.timeIntervalSince(utc(2026, 12, 9, 7, 5, 0, 0.654321))) < 0.000_001)
        #expect(approvals[0].resolvedAt == nil)
        #expect(approvals[1].kind == .delete)
        #expect(approvals[1].status == .done)
        #expect(approvals[1].resolvedAt == utc(2026, 12, 9, 9, 0, 0))
    }

    @Test func actionsAreLenient() throws {
        let actions = try Wire.decodeActions(Fixtures.data(Fixtures.actions))
        #expect(actions.map(\.id) == [10, 1, 2]) // missing id → index
        #expect(actions.map(\.mailID) == ["18c1", nil, nil])
        #expect(actions.map(\.status) == [.ok, .skipped, .failed])
        #expect(actions.map(\.detail) == ["", "", "HttpError 404"])
        #expect(actions[1].createdAt == utc(2026, 12, 9, 7, 5, 3)) // from `at`
        #expect(actions[2].createdAt == utc(2026, 12, 9, 7, 5, 4)) // from `timestamp`
    }

    @Test func runSummary() throws {
        let summary = try Wire.decodeRunSummary(Fixtures.data(Fixtures.runSummary))
        #expect(summary == RunSummary(runID: "run_x", processed: 40, flagged: 3, autoUnsubscribed: 2,
                                      approvalsAdded: 4, undecided: 1, digest: "## Digest"))
    }

    @Test func draftID() throws {
        #expect(try Wire.decodeDraftID(Fixtures.data(#"{"draft_id": "r-123"}"#)) == "r-123")
    }

    @Test func requestBodiesAreSnakeCase() throws {
        func object(_ data: Data) throws -> NSDictionary {
            try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
        }
        #expect(try object(Wire.encode(RunIn(dryRun: true))) == ["dry_run": true])
        #expect(try object(Wire.encode(ApproveIn(approve: false))) == ["approve": false])
        #expect(try object(Wire.encode(ChatIn(message: "Réponds"))) == ["message": "Réponds"])
        #expect(try object(Wire.encode(DraftIn(body: "Merci"))) == ["body": "Merci"])
    }
}

@Suite struct RequestBuilderTests {
    let builder = RequestBuilder(baseURL: URL(string: "http://127.0.0.1:8000")!)

    @Test func paths() throws {
        #expect(builder.digestToday().url?.absoluteString == "http://127.0.0.1:8000/digest/today")
        #expect(builder.mail(id: "18c1").url?.absoluteString == "http://127.0.0.1:8000/mails/18c1")
        #expect(builder.approvals().url?.absoluteString == "http://127.0.0.1:8000/approvals")
        #expect(builder.actions(limit: 50).url?.absoluteString == "http://127.0.0.1:8000/actions?limit=50")
        let approve = try builder.resolveApproval(id: 3, approve: true)
        #expect(approve.url?.absoluteString == "http://127.0.0.1:8000/approvals/3")
        #expect(approve.httpMethod == "POST")
        #expect(approve.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(try builder.chat(mailID: "18c1", message: "x").url?.absoluteString == "http://127.0.0.1:8000/mails/18c1/chat")
        #expect(try builder.saveDraft(mailID: "18c1", body: "x").url?.absoluteString == "http://127.0.0.1:8000/mails/18c1/draft")
    }

    @Test func mailsQueryOmitsNilParameters() {
        #expect(builder.mails(flagged: nil, category: nil).url?.absoluteString == "http://127.0.0.1:8000/mails")
        #expect(builder.mails(flagged: true, category: nil).url?.absoluteString == "http://127.0.0.1:8000/mails?flagged=true")
        #expect(builder.mails(flagged: false, category: .ad).url?.absoluteString
                == "http://127.0.0.1:8000/mails?flagged=false&category=ad")
        #expect(builder.mails(flagged: nil, category: .newsletter).url?.absoluteString
                == "http://127.0.0.1:8000/mails?category=newsletter")
    }

    @Test func baseURLWithTrailingSlashAndPathPrefix() {
        let prefixed = RequestBuilder(baseURL: URL(string: "http://localhost:8000/api/")!)
        #expect(prefixed.digestToday().url?.absoluteString == "http://localhost:8000/api/digest/today")
    }

    @Test func idIsEscapedAsOnePathComponent() {
        #expect(builder.mail(id: "a/b c").url?.absoluteString == "http://127.0.0.1:8000/mails/a%2Fb%20c")
    }

    @Test func runUsesLongTimeoutOnly() throws {
        #expect(try builder.startRun(dryRun: true).timeoutInterval == 15 * 60)
        #expect(builder.approvals().timeoutInterval < 15 * 60)
    }
}

@Suite struct ErrorTests {
    @Test func stringDetail() {
        let error = PigeonHTTPError.fromStatus(409, body: Fixtures.data(#"{"detail": "Approval 3 is not pending"}"#))
        #expect(error == .status(code: 409, detail: "Approval 3 is not pending"))
        #expect(error.statusCode == 409)
        #expect(error.errorDescription == "Erreur 409 : Approval 3 is not pending")
    }

    @Test func validationErrorList() {
        let body = #"{"detail": [{"type": "missing", "loc": ["body", "approve"], "msg": "Field required", "input": {}}]}"#
        #expect(PigeonHTTPError.fromStatus(422, body: Fixtures.data(body)).detail == "body.approve: Field required")
    }

    @Test func plainTextAndEmptyBodies() {
        #expect(PigeonHTTPError.fromStatus(500, body: Fixtures.data("Internal Server Error")).detail == "Internal Server Error")
        let empty = PigeonHTTPError.fromStatus(404, body: Data())
        #expect(empty.detail == nil)
        #expect(empty.errorDescription == "Erreur 404 : Élément introuvable.")
    }

    @Test func connectionRefusedIsFriendly() {
        let base = URL(string: "http://127.0.0.1:8000")!
        let mapped = PigeonHTTPError.mapTransport(URLError(.cannotConnectToHost), baseURL: base)
        #expect(mapped as? PigeonHTTPError == .unreachable(baseURL: base))
        #expect((mapped as? LocalizedError)?.errorDescription
                == "Serveur Pigeon injoignable à http://127.0.0.1:8000. Lancez `uv run pigeon serve`.")
        #expect(PigeonHTTPError.mapTransport(URLError(.cancelled), baseURL: base) is URLError)
    }
}
