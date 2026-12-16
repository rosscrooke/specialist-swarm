# Build plan: AI News Reporter swarm

**Status:** draft primer, open for edits. This is what I (Gio) captured from our table discussion. It is a starting point, not a decision record: please add, correct or rewrite anything here in your own PR or straight on this one.

## What we're building

An **AI news reporter** built on the Specialist Swarm pattern from this repo's starter (coordinator + specialists + skills).

- A **swarmmaster** coordinator agent leads the run.
- Several **collector** agents each own one kind of source and gather what's new.
- Each collector uses its own **skill** to gather and shape its findings.
- Collectors report back to the swarmmaster, which **summarizes everything into one report** and sends the reply to the user.

### The rules of the report

- It runs **once a day**.
- It covers **only the past 24 hours**. Anything older is out of scope, even if it's relevant.

## Collectors (first cut)

These are the examples mentioned at the table. We can merge, split or drop any of them.

| Collector | Covers | Skill (working name) | Open questions |
|---|---|---|---|
| News | General AI news coverage | `news-collector` | Which outlets or feeds? |
| Stocks | Market moves for AI-related companies | `stocks-collector` | Which tickers? What counts as a notable move? |
| Social media | What people are saying about AI | `social-collector` | Which platforms? Can we get access in the time we have? |
| AI announcements | General info and announcements around AI (launches, model releases, company news) | `ai-announcements-collector` | How is this different from News? Official blogs and changelogs only? |
| GPU pricing | Pricing of GPUs from Amazon | `gpu-pricing-collector` | AWS GPU instance pricing (EC2), or GPUs sold on Amazon.com? |

## How it maps onto the starter code

The starter in this repo is wired for the Deal Desk card. Rough mapping of what changes:

| Starter piece | Deal Desk today | AI News Reporter |
|---|---|---|
| `create_specialists.py` | Pricing, Legal, Technical Fit, Competitive Intel | One specialist per collector above |
| `skills/` | `pricing-playbook`, `legal-checklist`, `competitive-intel` | One `SKILL.md` per collector: what to look for, the 24-hour rule, the output shape |
| `create_coordinator.py` | "Deal Desk Senior Partner" | The swarmmaster: fans out to collectors, de-duplicates, summarizes |
| `run_deal_desk.py` | Sends the RFP and streams events | Sends "today's run" with the 24-hour window, streams events |
| `synthetic-data/` | The Acme RFP and past wins | A frozen sample of feeds, so the demo works even if a live source fails |
| Deliverable | `outputs/proposal-response.docx` | The daily report (format is an open question below) |

## Build approach and status (updated 2026-12-16)

**Our own goal, the template's rigor.** We are not using the template's RFP intake (Deal Desk) scenario. We keep its process, guardrails and way of working: one focused agent per lane with one skill each, scripts that are safe to re-run, skills attached before the coordinator is created, deliverables only from `/mnt/session/outputs/`, a check on every output rather than trusting that it ran, and sample data so the demo always works.

**How we're building it.** Each of us builds one collector first; we align on the swarmmaster coordinator once the collectors exist.

**First build prototype (beta): the Social Media Collector.** It is the first collector built and the reference for the method (`collectors/README.md`). Its build style and method are meant to be reviewed and reused by the other collectors, which apply the same methodology to different subjects and news intake parameters (sources, weighting, caps). Expect the method to change after that review.

Collector method, as built in the prototype:

- **Minimal agent, knowledge in the skill:** a short system prompt and the team's collector model, **Claude Haiku 5.5 at medium effort with reasoning** (`{"id": "claude-haiku-5-5", "effort": "medium"}`; Managed Agents runs reasoning by default). Sonnet 5.5 only if a collector really needs more judgment.
- **Weighted, at most 5 items:** each collector scores every candidate with its own weighting (relevance, source authority and reach, discussion, breaking news, plus lane-specific parts) and returns only the best 5. Fewer is fine; never pad.
- **Its own summary:** each collector writes a 2 to 3 sentence `collector_summary`.
- **Window:** from the end of the last successful run to now; the first run (manual or queued) covers the last 24 hours. The coordinator should own the window later and pass the same one to every collector.
- **One JSON output** per collector in a shared shape, so the coordinator can merge them without special cases.
- **Checked:** `collectors/run_collector.py` checks each output (item cap, URL and in-window date on every item, summary present, any lane-specific cap) and only a passing run moves the window forward.

## Proposed report shape

A starting proposal, to be changed:

1. **Top stories**: the 3 to 5 items that matter most today, across all collectors.
2. **One section per collector**: short bullets, each with a source link and a timestamp.
3. **Dropped or uncertain items**: anything a collector couldn't verify or couldn't date inside the window.

## What "good" looks like (draft acceptance criteria)

Correction (2026-12-16): this template has no `acceptance.txt` checker; that exists only in the newer version of the track. For now each collector's output is checked by `collectors/run_collector.py`, and the coordinator's report will need a similar check. Candidates for the report:

- Every item has a **source and a timestamp inside the last 24 hours**.
- **No duplicates** across collectors (the same story from News and Social appears once).
- Each section traces back to the collector that produced it.
- When a collector finds nothing new, the report **says so** instead of padding with older items.
- The events stream shows the collectors **running in parallel** before the swarmmaster summarizes. That fan-out is the demo.

## Open questions for the table

1. **Delivery**: where does the daily reply go (chat message, email, Slack, a Word or Markdown file in `outputs/`)?
2. **Scheduling**: do we actually schedule it daily, or demo a single run and describe how it would be scheduled?
3. **Live data vs synthetic**: can the collectors reach live sources from the Managed Agents environment, or do we demo on `synthetic-data/` and keep live sources as a stretch?
4. **Models**: the starter pins `claude-opus-4-7`, `claude-sonnet-4-6` and `claude-haiku-4-5`. Do we move to the current models (Opus 5.5 for the swarmmaster, Sonnet 5.5 or Haiku 5.5 for collectors)? *Update 2026-12-16: collectors use Haiku 5.5 at medium effort with reasoning; the swarmmaster model is still open.*
5. **Multi-agent access**: has everyone's key passed the multi-agent access check? The track's troubleshooting guide has a manual fallback if not.
6. **Who owns what**: one person per collector skill, one on the swarmmaster, one on the demo?

## Owners

| Area | Owner |
|---|---|
| Swarmmaster coordinator | _open_ |
| News collector | _open_ |
| Stocks collector | _open_ |
| Social media collector | Gio (prototype, beta) |
| AI announcements collector | _open_ |
| GPU pricing collector | Gio (next) |
| Demo and acceptance check | _open_ |

## Housekeeping

- ~~The repo has no `.gitignore` yet.~~ Done: `.gitignore` ignores `.env`, `outputs/` and the per-person ID files, so nobody commits their Basecamp API key (the keys are personal and must not go into a repo).
- Please work on a branch and open a PR rather than pushing to `main`, so we don't overwrite each other mid-build.
