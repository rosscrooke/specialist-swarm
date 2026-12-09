# Pigeon Delivery V0: Gmail triage swarm (design + build plan)

## Context
`Kh-T5/pigeon-delivery` is a fork of Anthropic's `specialist-swarm` hackathon template: a Claude Managed Agents **coordinator + specialists + Skills** setup (`create_specialists.py`, `create_coordinator.py`, `setup_environment.py`, `run_deal_desk.py`, which streams `session.thread_*` events). We take its architecture and rebuild it as a **personal Gmail assistant**. The assistant triages the inbox daily and ranks mail by priority. It flags the important mails, which the user answers with a chatbot that writes Gmail drafts. It auto-unsubscribes from ad senders under a strict confidence check and queues deletes for the user to approve.
Scope for this work: **backend and agents only.** Another engineer is building the UI in parallel against our HTTP API.

## Decisions (from the grilling session)
| Topic | Decision |
|---|---|
| Mailbox | Gmail (Gmail API, OAuth, local token) |
| Who acts | **Agents decide, local Python acts.** The Gmail token never goes into the cloud container. |
| Unsubscribe | **Automatic**, but only if all 4 checks pass (below). Otherwise it goes to the approval queue. |
| Delete | Proposed by the swarm, executed only after the user approves (Gmail Trash) |
| Replies | Chatbot writes **Gmail drafts only**. It never sends. |
| Priority signal | Editable `priority-rules` Skill + Gmail history signals computed by the script |
| Surface | FastAPI + SQLite backend; the UI is built elsewhere; the CLI only triggers runs |
| Architecture | **A: 5-agent swarm** (chosen over a 3-agent Python pipeline and one agent per category) |

### Unsubscribe check (all 4 required to auto-run)
1. The mail has a `List-Unsubscribe` header that is either RFC 8058 one-click (`List-Unsubscribe-Post`) or `mailto:`. We never parse links out of the body. A plain GET link goes to approval.
2. The user has **never sent mail** to the sender address (Sent-folder lookup, cached).
3. Triage Classifier says `ad` with confidence ≥ 0.9.
4. Ad Verifier, which reviews **blind** (it never sees Triage's verdict), independently says `ad` with confidence ≥ 0.9.

Everything else that looks like an ad goes into the approval queue with its reasons. Thresholds live in config.

## Agent roster (5)
Models default to the current family: Opus 5.5 / Sonnet 5.5 / Haiku 5.5.

| Agent | Model | Job | Input → Output |
|---|---|---|---|
| **Coordinator** | `claude-opus-5-5` | Orchestrates one batch (≤40 mails). Wave 1 sends work to Triage + Priority in parallel. Wave 2 sends only the ad candidates to the Ad Verifier. Then it merges the results. | Batch JSON → one `Decision` per mail (JSON block) + digest text |
| **Triage Classifier** | `claude-haiku-5-5` | Category (`personal/work/transactional/notification/newsletter/ad/other`), `is_ad` + confidence, delete candidate + reason | Mail summaries → JSON list |
| **Priority Ranker** | `claude-sonnet-5-5` + `priority-rules` skill | Score 0–100, `flag_today` bool, one-line why, `needs_reply` | Mails + history signals → JSON list |
| **Ad Verifier** | `claude-sonnet-5-5` | Blind second opinion: is this unsolicited marketing? Confidence + reason | Ad-candidate mails only → JSON list |
| **Reply Assistant** | `claude-sonnet-5-5` | Outside the swarm. One session per flagged mail thread. It co-writes the reply with the user and marks a final draft. | Thread + chat turns → draft text |

## End-to-end flow (`pigeon run`)
1. `gmail/fetch.py`: list Inbox mail from the last 24h (first run: up to 200). Strip HTML and cut bodies to about 2k chars. Compute signals: `user_replied_before`, `to_vs_cc`, `thread_started_by_user`, `has_list_unsubscribe`, `one_click`.
2. `swarm/run.py`: split into batches of 40. Open one coordinator session per batch, stream and log the events (same pattern as `run_deal_desk.py`), and parse the final JSON with pydantic. If the JSON is invalid, retry once, then store the mail as `undecided`.
3. `policy.py`: apply the 4-check gate to the unsubscribe decision.
4. `gmail/actions.py` (skipped with `--dry-run`): add the `Pigeon/Important` label and a star to flagged mails. Add `Pigeon/<category>` labels. Run auto-unsubscribe (one-click POST or a mailto send), then label the mail `Pigeon/Unsubscribed` and archive it. Queue deletes for approval.
5. `store.py` (SQLite): mails, decisions, digests, approvals, action_log, chat_sessions.

## Backend API (contract in `docs/api-contract.md` for the UI engineer)
`GET /digest/today` · `GET /mails?flagged=&category=` · `GET /mails/{id}` · `GET /approvals` · `POST /approvals/{id}` (approve/reject → trash or unsubscribe) · `GET /actions` (log) · `POST /runs` (trigger a run, `dry_run` flag) · `POST /mails/{id}/chat` (Reply Assistant turn, streamed) · `POST /mails/{id}/draft` (save the final text as a Gmail draft in the thread).

## Repo setup and layout
- Clone into `/Users/khelil/Documents/ProjectsK/pigeon-delivery`. **My call:** move the original template files into `reference/specialist-swarm/` (kept for inspiration, not run). Switch to `uv` + `pyproject.toml` (deps: `anthropic`, `google-api-python-client`, `google-auth-oauthlib`, `fastapi`, `uvicorn`, `pydantic`, `httpx`, `python-dotenv`; dev: `pytest`, `ruff`).
- Layout:
  ```
  pigeon/  config.py  cli.py  api.py  store.py  policy.py  reply.py
           gmail/{auth,fetch,actions}.py
           agents/{definitions,provision}.py   # prompts, models, schemas; creates agents/env/skills → .pigeon_ids.json
           swarm/{run,schema}.py
  skills/priority-rules/SKILL.md  skills/triage-taxonomy/SKILL.md
  tests/ (fixtures: synthetic inbox JSON)   docs/api-contract.md
  docs/superpowers/specs/2026-12-09-pigeon-v0-design.md   # this design, committed
  ```
- Patterns reused from the template: `client.beta.agents.create(... multiagent={"type":"coordinator","agents":[...]})` (`create_coordinator.py`), cloud environment creation (`setup_environment.py`), session + event-stream loop (`run_deal_desk.py`), skill upload (`upload_skills.py`). During implementation, check the current Managed Agents API shapes with the `claude-api` skill, since the template's beta header and models may be outdated.
- CLI: `pigeon auth` (Gmail OAuth, scopes `gmail.modify` + `gmail.compose`) · `pigeon provision` · `pigeon run [--dry-run] [--fixture PATH]` · `pigeon approve` · `pigeon serve`.

## Non-goals (V0)
UI, multi-account, scheduling infrastructure (a cron entry calling `pigeon run` is enough), sending replies, learning from user feedback, providers other than Gmail.

## Calls left to the builder (minor)
Exact prompts and JSON schemas, the batch-size tuning, the SQLite schema, the digest wording, and the retry/backoff details.

## Verification
1. `uv run pytest`: unit tests for the policy gate (every combination of the 4 checks), decision parsing and its retry, signal computation, and Gmail actions against a mocked service. API tests use FastAPI's TestClient.
2. `pigeon provision`: confirm the 5 agents and the environment exist (IDs saved).
3. `pigeon run --fixture tests/fixtures/inbox.json --dry-run`: the full swarm on synthetic mail. The event stream should show the parallel Triage + Priority threads, then the Verifier, and valid decisions should be stored.
4. `pigeon run --dry-run` on the real Gmail account: review the proposed actions without changing anything.
5. Live `pigeon run`: check the labels, stars and the unsubscribed/archived mails in Gmail. `pigeon serve` + curl `/digest/today`, `/approvals`; approve one delete and confirm it lands in Trash. Chat on one flagged mail, then `/draft`, and confirm the draft appears in the Gmail thread.
