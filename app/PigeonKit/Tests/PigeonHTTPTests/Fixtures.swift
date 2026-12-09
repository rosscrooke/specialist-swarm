import Foundation

/// JSON shaped like the pydantic v2 output of the V0 plan (snake_case, microseconds,
/// naive and aware datetimes, nulls, fields the Swift models ignore).
enum Fixtures {
    static let decision = """
    {"mail_id": "18c1", "category": "work", "priority": 92, "flag_today": true, "needs_reply": true,
     "priority_reason": "Client VIP, échéance demain", "summary": "Relance sur le devis Q4",
     "triage_ad_confidence": 0.02, "verifier_ad_confidence": null, "delete_candidate": false, "delete_reason": null}
    """

    static let mailOut = """
    {"id": "18c1", "thread_id": "18c0", "from_name": "Alice Martin", "from_addr": "alice@acme.com",
     "to": ["me@example.com"], "cc": [], "subject": "Devis Q4", "date": "2026-12-09T07:12:03.123456Z",
     "snippet": "Bonjour, pouvez-vous…", "labels": ["INBOX", "UNREAD"],
     "message_id_header": "<abc@acme.com>", "list_unsubscribe": null,
     "signals": {"user_has_sent_to_sender": true, "user_in_to": true, "thread_started_by_user": false,
                 "has_list_unsubscribe": false, "one_click": false},
     "decision": \(decision)}
    """

    static let undecidedMailOut = """
    {"id": "18c2", "thread_id": "18c2", "from_name": "", "from_addr": "promo@shop.fr", "to": ["me@example.com"],
     "cc": ["x@example.com"], "subject": "-50%", "date": "2026-12-09T06:00:00", "snippet": "Soldes",
     "labels": [], "message_id_header": null,
     "list_unsubscribe": {"https_url": "https://shop.fr/u", "mailto": null, "one_click": true},
     "signals": {"user_has_sent_to_sender": false, "user_in_to": true, "thread_started_by_user": false,
                 "has_list_unsubscribe": true, "one_click": true},
     "decision": null}
    """

    static let mailDetail = """
    {"id": "18c1", "thread_id": "18c0", "from_name": "Alice Martin", "from_addr": "alice@acme.com",
     "to": ["me@example.com"], "cc": [], "subject": "Devis Q4", "date": "2026-12-09T08:12:03.5+01:00",
     "snippet": "Bonjour", "labels": [], "body": "Bonjour,\\nvoici le devis.", "decision": \(decision)}
    """

    static let digest = """
    {"run_id": "run_20261209_0700", "finished_at": "2026-12-09T07:04:59.000123",
     "digest": "## Aujourd'hui\\n- 1 mail important", "flagged": [\(mailOut)]}
    """

    static let approvals = """
    [{"id": 3, "mail_id": "18c2", "kind": "unsubscribe", "reasons": ["GET-only List-Unsubscribe"],
      "status": "pending", "created_at": "2026-12-09T07:05:00.654321", "resolved_at": null},
     {"id": 4, "mail_id": "18c3", "kind": "delete", "reasons": ["Vieille notification"],
      "status": "done", "created_at": "2026-12-09T07:05:01+00:00", "resolved_at": "2026-12-09T09:00:00Z"}]
    """

    static let actions = """
    [{"id": 10, "mail_id": "18c1", "action": "flag_important", "status": "ok", "detail": "",
      "created_at": "2026-12-09T07:05:02.1"},
     {"mail_id": null, "action": "unsubscribe", "status": "skipped", "at": "2026-12-09T07:05:03"},
     {"action": "trash", "status": "failed", "detail": "HttpError 404", "timestamp": "2026-12-09T07:05:04Z"}]
    """

    static let runSummary = """
    {"run_id": "run_x", "processed": 40, "flagged": 3, "auto_unsubscribed": 2, "approvals_added": 4,
     "undecided": 1, "digest": "## Digest"}
    """

    static func data(_ string: String) -> Data { Data(string.utf8) }
}
