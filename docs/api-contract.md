# Pigeon HTTP API

Served by `uv run pigeon serve` on `http://127.0.0.1:8000`. JSON everywhere except the chat endpoint. No authentication and no `/api` prefix. Requests whose `Host` header is not `127.0.0.1` or `localhost` (any port) get `400`. The Gmail token and the Anthropic key stay on the server.

Conventions:

- Dates are ISO 8601 with a timezone, e.g. `2026-12-09T07:00:12.345678Z`.
- Error bodies are `{"detail": "..."}` (FastAPI). Malformed requests return `422`.
- `run_id` is a string (a 32-character hex id).
- `503` on an endpoint that needs Gmail or the swarm means setup is incomplete: `"run `pigeon auth` first"` (no Gmail token, or the token expired or was revoked and cannot be refreshed; the server never opens the sign-in itself) or `"run `pigeon provision` first"`. Read-only endpoints and rejecting an approval never need either.

## Shared shapes

`Decision`:

```json
{
  "mail_id": "m1", "category": "work", "priority": 90, "flag_today": true,
  "needs_reply": true, "priority_reason": "Boss asks for an answer by Friday",
  "summary": "Q4 budget question", "triage_ad_confidence": 0.0,
  "verifier_ad_confidence": null, "delete_candidate": false, "delete_reason": null
}
```

`category` is one of `personal, work, transactional, notification, newsletter, ad, other`.

`MailOut` (mail without `body`, plus its decision, `null` when undecided):

```json
{
  "id": "m1", "thread_id": "t1", "from_name": "Ann", "from_addr": "ann@example.com",
  "to": ["me@example.com"], "cc": [], "subject": "Q4 budget",
  "date": "2026-12-08T09:00:00Z", "snippet": "Can you confirm...", "labels": ["INBOX"],
  "message_id_header": "<abc@mail.example.com>",
  "list_unsubscribe": {"https_url": "https://example.com/u", "mailto": null, "one_click": true},
  "signals": {
    "user_has_sent_to_sender": false, "user_in_to": true, "thread_started_by_user": false,
    "has_list_unsubscribe": true, "one_click": true
  },
  "decision": { "...": "Decision, or null" }
}
```

`MailDetailOut` is `MailOut` plus `"body": "full text"`.

`Approval`:

```json
{
  "id": 7, "mail_id": "m3", "kind": "delete", "reasons": ["stale build notification"],
  "status": "pending", "created_at": "2026-12-09T07:00:12Z", "resolved_at": null
}
```

`kind` is `delete` or `unsubscribe`. `status` is `pending`, `approved`, `rejected`, `done` or `failed`. An approved action ends as `done` or `failed`.

`ActionRecord`:

```json
{
  "id": 41, "mail_id": "m3", "action": "trash", "status": "ok", "detail": "",
  "at": "2026-12-09T07:05:00Z"
}
```

`status` is `ok`, `failed` or `skipped`.

## Endpoints

### GET /digest/today

The digest of the latest run that has finished (a run still in progress is skipped), and the mails flagged for today whose date falls in the last `max(lookback_hours, 24)` hours, highest priority first. A run that found no new mail stores the digest `"No new mail since the last run."`.

```json
{
  "run_id": "9f1c...e2",
  "finished_at": "2026-12-09T07:03:41Z",
  "digest": "# Today\n- Ann needs a budget answer...",
  "flagged": [ { "...": "MailOut" } ]
}
```

Errors: `404` no finished run yet.

### GET /mails?flagged=&category=

Both query parameters are optional. `flagged` is `true` or `false`; `category` is one of the categories above. Decided mails come first by priority descending, then undecided mails, newest first. Response: `[MailOut]`. Errors: `422` for an invalid `flagged` or `category`.

### GET /mails/{id}

Response: `MailDetailOut`. Errors: `404` unknown mail.

### GET /approvals

Pending approvals, oldest first. Response: `[Approval]`.

### POST /approvals/{id}

Request: `{"approve": true}`. Approving runs the action in Gmail (trash or unsubscribe); `false` rejects without touching Gmail.

Response: the updated `Approval`, e.g. `"status": "done"`, `"rejected"` or `"failed"`.

Errors: `404` unknown approval, `409` approval is not pending, `503` Gmail not set up (approve only).

### POST /approvals/batch

Resolves many approvals in one call, sequentially in the given order. One failure never stops the rest, so the response is always `200`.

Request:

```json
{"ids": [7, 8, 999], "approve": true}
```

Response, one entry per id, same order:

```json
[
  {"id": 7, "ok": true, "approval": { "...": "Approval" }, "error": null},
  {"id": 8, "ok": false, "approval": null, "error": "not pending"},
  {"id": 999, "ok": false, "approval": null, "error": "not found"}
]
```

`error` is `"not found"`, `"not pending"`, or another message (for example the `503` detail when Gmail is not set up).

### GET /actions?limit=

Action log, newest first. `limit` defaults to 100 (1 to 1000). Response: `[ActionRecord]`. Errors: `422` for an out-of-range `limit`.

### POST /runs

Fetches mail from Gmail and triages it with the swarm. Blocks until done (up to several minutes).

Request (the body and `dry_run` are required; an empty body is `422`, never a live run):

```json
{"dry_run": true}
```

Dry run decides and records but takes no Gmail actions. Response:

```json
{
  "run_id": "9f1c...e2", "processed": 38, "flagged": 5, "auto_unsubscribed": 2,
  "approvals_added": 4, "undecided": 0, "digest": "# Today\n..."
}
```

Only one run executes at a time, including a `pigeon run` started from the CLI or cron in another process (a run still marked running that started under 2 hours ago). Errors: `409` a run is already in progress (`"run already in progress"`), `422` missing body or `dry_run`, `503` Gmail or swarm not set up, `500` unexpected failure.

### POST /mails/{id}/chat

Talks to the Reply Assistant about one mail.

Request: `{"message": "Say yes, but ask for Friday"}`

Response: `200`, `Content-Type: text/plain; charset=utf-8`, streamed. Each chunk is a piece of assistant text, as it arrives. The proposed reply, if any, is wrapped in `<draft>...</draft>`. If the assistant fails mid-way, the stream ends with a line like `[assistant unavailable: ...]`.

Errors: `404` unknown mail, `503` swarm not provisioned.

### POST /mails/{id}/draft

Saves a reply as a Gmail draft. Never sends.

Request: `{"body": "Thanks, Friday works."}`

Response: `{"draft_id": "r-123456"}`

Errors: `404` unknown mail, `502` Gmail failed to create the draft, `503` Gmail not set up.

## Answers to the app's open questions

- `MailOut`: yes, exactly the `MailItem` fields without `body`, plus `decision` (`Decision` object or `null`). It also carries `message_id_header`, `list_unsubscribe` and `signals`; the app may ignore them. `MailDetailOut` adds `body`.
- `ActionRecord`: fields are `id`, `mail_id`, `action`, `status`, `detail` and `at`. The date is `at`.
- Dates are ISO 8601 with a timezone (UTC).
- There is no server-side `needs_reply` filter. The app filters `GET /mails` on `decision.needs_reply`.
- An unknown `category` is never sent; the value is always one of the seven listed above.
- `run_id` is always a string.
- No authentication and no `/api` prefix.
- Batch approvals: `POST /approvals/batch` now exists, as specified above.
