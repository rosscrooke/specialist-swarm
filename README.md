# Pigeon

Pigeon is a personal Gmail assistant. A Python backend triages your inbox once a day with a swarm of Claude agents, labels and ranks each mail, and proposes cleanup actions. A macOS app (in `app/`) shows the results.

Pigeon never sends replies; the only mail it sends is an unsubscribe request to the sender's own domain (or after your approval). It never deletes anything without your approval.

## What it does

- Sorts each mail into a category: personal, work, transactional, notification, newsletter, ad, or other. It labels the mail `Pigeon/<Category>`.
- Ranks each mail by priority (0–100). Today's important mails get the Gmail label `Pigeon/Important` and a star.
- Unsubscribes from ad senders, but only when a 4-check gate passes (see [Safety rules](#safety-rules)). Everything else goes to an approval queue.
- Proposes deletes (Gmail Trash). Deletes run only after you approve them.
- Reply Assistant: a chat per flagged mail that helps you write a reply and saves it as a Gmail draft.

## How it works

Five Claude agents run as a swarm (Claude Managed Agents, beta):

| Agent | Model | Job |
|---|---|---|
| Coordinator | `claude-opus-5-5` | Takes one batch (up to 40 mails). Runs Triage and Priority in parallel, then Ad Verifier on the ad candidates. Merges the results into `decisions.json` and a daily digest. |
| Triage | `claude-haiku-5-5` | Category, ad probability, delete candidate, one-line summary. Uses the `triage-taxonomy` skill. |
| Priority | `claude-sonnet-5-5` | Priority score, `flag_today`, `needs_reply`, and a reason. Uses the `priority-rules` skill, which you can edit (VIPs, topics, noise). |
| Ad Verifier | `claude-sonnet-5-5` | Gives a blind second opinion on ad candidates. It never sees Triage's verdict. |
| Reply Assistant | `claude-sonnet-5-5` | Standalone chat that drafts reply text. |

The `pigeon run` flow:

1. Fetch the Gmail Inbox. The first run backfills up to 200 mails; later runs take the last 24 hours.
2. Split the mails into batches of 40.
3. Start one Coordinator session per batch.
4. Validate the returned decisions.
5. Apply the 4-check unsubscribe gate.
6. Apply Gmail actions and add the rest to the approval queue.
7. Store everything in SQLite (`pigeon.db`).

Local Python applies every action. The agents see mail content only and never call Gmail.

## Safety rules

- **Unsubscribe gate.** Pigeon auto-unsubscribes only when all four checks pass:
  1. The mail has a `List-Unsubscribe` header that is RFC 8058 one-click (`https`) or `mailto:`. A `mailto:` counts only if its address is on the sender's own domain; the request mail always has the subject `unsubscribe` and an empty body. Links in the mail body are never used.
  2. You have never sent mail to that sender.
  3. Triage's ad probability is at least 0.9.
  4. The Ad Verifier, judging blind, also gives an ad probability of at least 0.9.

  Any other case goes to the approval queue. After an unsubscribe, the mail gets the label `Pigeon/Unsubscribed` and is archived.
- **Deletes need approval.** Deletes are only proposed. They run only after you approve them.
- **Drafts are never sent.** Reply Assistant saves replies as Gmail drafts. You send them yourself.
- **The token stays local.** The Gmail OAuth token lives on your machine. The agents never receive it.

## Repository layout

- `pigeon/`: backend package.
  - `config.py`: settings from `.env`.
  - `store.py`: SQLite store.
  - `policy.py`: unsubscribe gate.
  - `gmail/`: auth, fetch, and actions.
  - `agents/`: agent definitions and provisioning.
  - `swarm/`: schema and batch runner.
- `skills/`: editable agent skills (`priority-rules`, `triage-taxonomy`).
- `tests/`: pytest suite.
- `app/`: macOS SwiftUI app. See [macOS app](#macos-app).
- `docs/superpowers/`: design spec and implementation plan.
- `reference/specialist-swarm/`: the earlier template project this repo was forked from, kept for reference. It is not run.

## Status

Pigeon is **V0, code complete**.

Done: project setup, data store, Gmail fetch, unsubscribe gate, Gmail actions, agent definitions and provisioning, swarm batch runner, pipeline and CLI, Reply Assistant, HTTP API.

Remaining: the first live run, which needs your Google credentials and Anthropic access.

## Setup

### Prerequisites

- Python 3.12 or newer
- [uv](https://docs.astral.sh/uv/)

Install the dependencies:

```sh
uv sync
```

### Credentials

Anthropic: sign in with `ant auth login` (preferred), or export an API key:

```sh
export ANTHROPIC_API_KEY=...
```

### Gmail OAuth

1. In Google Cloud, create an OAuth client of type **Desktop app**.
2. Enable the Gmail API for the project.
3. Download the client file and save it as `credentials.json` in the repo root.

Pigeon requests two scopes: `gmail.modify` and `gmail.compose`.

### Configuration

Copy the example file and edit it as needed:

```sh
cp .env.example .env
```

Variables and their defaults:

| Variable | Default | Meaning |
|---|---|---|
| `PIGEON_DB_PATH` | `pigeon.db` | SQLite database |
| `PIGEON_IDS_PATH` | `.pigeon_ids.json` | Agent, environment, and skill IDs |
| `PIGEON_TOKEN_PATH` | `token.json` | Gmail OAuth token |
| `PIGEON_CREDENTIALS_PATH` | `credentials.json` | Google OAuth client file |
| `PIGEON_LOOKBACK_HOURS` | `24` | Inbox window for normal runs |
| `PIGEON_BACKFILL_MAX` | `200` | Maximum mails on the first run |
| `PIGEON_BATCH_SIZE` | `40` | Mails per Coordinator session |
| `PIGEON_BODY_LIMIT` | `2000` | Maximum mail body characters sent to agents |
| `PIGEON_AD_THRESHOLD` | `0.9` | Ad probability required by the unsubscribe gate |
| `PIGEON_SESSION_BUDGET_CENTS` | `300` | Spending cap per swarm session ($3) |
| `PIGEON_USER_EMAIL` | empty | Your address; read from Gmail when empty |

Never commit `.env`, `token.json`, `credentials.json`, `.pigeon_ids.json`, or `pigeon.db`. They are already in `.gitignore`.

### Tests

```sh
uv run pytest
```

## Usage

```sh
pigeon auth                          # Gmail OAuth sign-in
pigeon provision                     # create agents, environment, and skills; IDs go to .pigeon_ids.json
pigeon run --dry-run                 # review decisions without touching Gmail
pigeon run                           # full run
pigeon run --fixture tests/fixtures/inbox.json   # run on a saved inbox fixture
pigeon approve --list                # show the approval queue
pigeon approve ID --yes              # approve an action
pigeon approve ID --no               # reject an action
pigeon serve                         # HTTP API for the macOS app
```

After editing `skills/priority-rules/SKILL.md` (or any skill), run `uv run pigeon provision` to upload the new version.

To run once a day at 07:00 with cron:

```cron
0 7 * * * cd /path/to/pigeon-delivery && uv run pigeon run
```

## HTTP API

`uv run pigeon serve` starts the API on `http://127.0.0.1:8000` (use `--port` to change it). It is local only, with no authentication. Every endpoint, with request and response examples and error codes, is in [`docs/api-contract.md`](docs/api-contract.md).

## macOS app

The SwiftUI app lives in [`app/`](app/). It is built separately. The HTTP API it talks to is specified in [`app/CONTRACT.md`](app/CONTRACT.md).

## Cost

Managed Agents bill session runtime on top of token usage. Each swarm session has a spending cap set by `PIGEON_SESSION_BUDGET_CENTS` (default 300, which is $3).

## Design docs

- [Design spec](docs/superpowers/specs/2026-12-09-pigeon-v0-design.md)
- [Implementation plan](docs/superpowers/plans/2026-12-09-pigeon-v0.md)
