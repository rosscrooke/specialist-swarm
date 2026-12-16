# Collectors

Each collector is a small, focused agent the coordinator will call later. Until the coordinator exists, each of us builds and tests our collector on its own with `run_collector.py`.

> **Status: prototype (beta).** The Social Media Collector is the first build and the reference for how we build collectors. Its build style and method (minimal agent, knowledge in the skill, weighted top 5, own summary, window since the last run, output check) are meant to be reviewed and reused by the other collectors, which apply the same methodology to different subjects and news intake parameters (sources, weighting, caps). Expect the method to change after that review.

## Our goal, the template's rigor

We are not using the template's RFP intake (Deal Desk) scenario. Our goal is our own: a daily AI news report from a coordinator plus collector agents. What we keep from the template is its process and guardrails:

| Template guardrail | How the collectors keep it |
|---|---|
| Coordinator plus focused specialists, one skill each | One minimal collector agent per source type, each with one skill |
| Skills attached before the coordinator is created (the coordinator pins agent versions) | `run_collector.py` uploads the skill and attaches it when it creates or updates the agent; build the coordinator only after the collectors exist |
| Safe to re-run | Environment, skill and agent are reused when unchanged, updated when changed, never duplicated |
| Deliverables only from `/mnt/session/outputs/` | Each collector writes exactly one JSON file there |
| Verify the output, don't trust that it ran | `run_collector.py` checks the output (5 items max, URL and in-window date on each, summary present) and only a passing run advances the window |
| Synthetic data so the demo always works | To do: save one passing output per collector as a frozen sample for the demo |
| Fictional or public data only, no secrets in the repo | Public sources only; `.env` and per-person ID files are git-ignored |

## Conventions every collector follows

- **Minimal agent, knowledge in the skill.** The agent spec (`collectors/<name>.py`) holds only a short system prompt, the model and the tools. How to collect lives in `skills/<name>-collector/SKILL.md`.
- **Model:** Claude Haiku 5.5 at **medium effort with reasoning** is the team standard: `"model": {"id": "claude-haiku-5-5", "effort": "medium"}`. Managed Agents runs reasoning (adaptive thinking) by default, and effort is pinned explicitly so it doesn't drift. Sonnet 5.5 (`claude-sonnet-5-5`) only if a collector really needs more judgment.
- **Window:** the run message gives `WINDOW_START` and `WINDOW_END` in UTC. Nothing outside the window is reported. The window runs from the end of the last successful run to now; the first run (manual or queued) covers the last 24 hours. `run_collector.py` keeps this per collector for testing; the coordinator should own it later and pass one window to every collector.
- **Weighted, max 5:** score every candidate with the skill's weighting and return only the 5 best. Fewer is fine; never pad.
- **Own summary:** each collector writes a 2 to 3 sentence `collector_summary` of its findings.
- **One output file** in `/mnt/session/outputs/<name>.json` with the shape below, so the coordinator can merge collectors without special cases.

```json
{
  "collector": "<name>",
  "window": {"start": "...", "end": "..."},
  "collector_summary": "...",
  "candidates_considered": 0,
  "items": [{"title": "", "summary": "", "url": "", "source": "", "published_at": "", "score": 0, "score_breakdown": {}, "why_it_matters": ""}],
  "sources_checked": [{"source": "", "status": "ok | failed | empty", "items_in_window": 0}]
}
```

## Add your collector

1. Copy `collectors/social_media.py` to `collectors/<name>.py` and change `key`, `name`, `skill_dir`, `output_file` and the system prompt.
2. Write `skills/<name>-collector/SKILL.md` (YAML header with `name` and `description`, then sources, weighting, rules, output).
3. Run it: `python collectors/run_collector.py <name>`. It reports `CHECK: passed` when the output has at most 5 items, each with a URL and a date inside the window, plus a summary.

## Collectors

| Collector | Owner | Model | Sources | Status |
|---|---|---|---|---|
| `social_media` | Gio | Haiku 5.5, medium, reasoning | Hacker News, Lobsters, Anthropic News, Claude Blog, Claude Platform release notes, Claude Code releases, web search for X / Reddit / LinkedIn chatter | Prototype (beta), test runs passing; Anthropic capped at 2 of 5 |
| `gpu_pricing` | Gio | Haiku 5.5, medium, reasoning (planned) | Amazon GPU pricing | Next |
