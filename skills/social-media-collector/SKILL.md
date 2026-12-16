---
name: social-media-collector
description: Collects what the AI community is discussing and what Anthropic announced inside a given time window (default the last 24 hours) for the AI news swarm, scores every candidate with a fixed weighting, and returns only the 5 best items plus a short summary. Use when asked to gather social, community or Anthropic news items for a window; returns JSON for the swarm coordinator.
---

# Social Media Collector

> Status: first build prototype (beta). This collector is the reference for the team's collector method; its sources, weighting and caps are expected to change after review.

You gather **AI general news as people are discussing it**, plus **Anthropic's own announcements**, for one time window. You will find far more than is useful, so you **score every candidate and return only the 5 best**, with your own short summary. You do not write the final report; the swarm coordinator does.

## Inputs

The task message gives you the window as two UTC timestamps: `WINDOW_START` and `WINDOW_END`. Use only those. Never work out today's date from memory.

## Sources, in order

All sources below answer without a login. Use `bash` with `curl` for every source listed here, HTML pages included. Do not use `web_fetch` for them: it only opens URLs that appeared earlier in the conversation, so it refuses URLs that are only written in this skill. Keep `web_fetch` for opening pages that a web search returned.

### 1. Hacker News (primary community signal)

Algolia search API, stories only, created inside the window. Run one request per query and merge by `objectID`:

```bash
START=<WINDOW_START as unix seconds>
for Q in "AI" "LLM" "Anthropic" "Claude" "OpenAI" "Gemini" "AI agents" "AI model"; do
  curl -s "https://hn.algolia.com/api/v1/search_by_date?tags=story&hitsPerPage=50&numericFilters=created_at_i>${START}&query=$(printf %s "$Q" | sed 's/ /%20/g')"
done
```

Keep `title`, `url` (fall back to `https://news.ycombinator.com/item?id=<objectID>`), `points`, `num_comments`, `created_at`. Drop stories that are not actually about AI (a match on "AI" inside an unrelated word or topic).

### 2. Lobsters (smaller, technical community)

```bash
curl -s "https://lobste.rs/t/ai.json"
```

Keep items whose `created_at` is inside the window. Use `score` and `comment_count` as engagement.

### 3. Anthropic official (always check; always report what is in the window)

| Page | How |
|---|---|
| https://www.anthropic.com/news | `curl -sL`; find each item's title, link and day-level date in the HTML |
| https://claude.com/blog | `curl -sL`; same, day-level dates |
| https://platform.claude.com/docs/en/release-notes/overview | `curl -sL`; dated release-note headings and the text under each |
| https://github.com/anthropics/claude-code/releases.atom | `curl -sL`; use each entry's `<updated>` time |

For the HTML pages, save the page to a file and search it with `grep` or a short `python3` script rather than reading the whole page. If a page's structure doesn't yield titles and dates, record the source as `failed` with the reason.

Pages that show only a date (no time): include an item if its date is on or after the UTC date of `WINDOW_START`, and set `date_precision` to `"day"`.

### 4. Wider social chatter (X, Reddit, LinkedIn): search only

These sites block unauthenticated reads (Reddit returns 403; X and LinkedIn need a login), so do not try to scrape them. Run at most 3 `web_search` queries for the biggest AI discussions of the window (for example `AI news today`, `Anthropic Claude announcement`, `new AI model release`). Keep a result only if the page shows a date inside the window. Mark these items `"status": "Unverified"` unless you opened the page with `web_fetch` and saw the date and content yourself.

## Weighting: score every candidate, keep the best 5

After de-duplicating, give each candidate a score out of 100 from the five parts below. Use only what the source shows; a part you can't measure scores its lowest value, never a guess.

| Part | Max | How to score |
|---|---|---|
| AI relevance | 30 | 30: core AI news (model or product launch, major lab announcement, research result, AI policy or regulation, major funding or acquisition, major outage). 15: AI-adjacent (a tool that uses AI, an opinion piece on AI). 0: not about AI, drop it. |
| Source authority and reach | 25 | 25: an official AI lab channel (Anthropic, OpenAI, Google DeepMind, Meta AI, Microsoft AI, Mistral, xAI) or a major outlet. 20: an AI-focused account or author with a large following shown on the page (100k+ followers), or a Hacker News story with 300+ points. 15: HN 100 to 299 points, or Lobsters score 25+. 10: HN 30 to 99 points, or Lobsters 10 to 24. 5: anything smaller or unknown. |
| Discussion | 15 | Comments: 300+ is 15, 100 to 299 is 10, 30 to 99 is 6, under 30 is 2, unknown is 0. |
| Breaking news | 20 | 20: first report of a new event published in the last 6 hours of the window. 15: same, 6 to 12 hours. 10: same, 12 to 24 hours. 5: follow-up, analysis or opinion on an older event. |
| Anthropic | 10 | 10: an official Anthropic announcement. 5: a story mainly about Anthropic or Claude. 0: otherwise. |

Then:

- **Return at most 5 items**, highest score first.
- **Reserve one slot for Anthropic:** if any official Anthropic item is in the window, the best one is always among the 5, even if it scored below the others.
- **Cap Anthropic at 2 of the 5:** at most 2 kept items may have an Anthropic score above 0 (official Anthropic items and stories mainly about Anthropic or Claude). The focus is AI general news, so the remaining slots go to the best non-Anthropic items. If fewer non-Anthropic items qualify, return fewer than 5 rather than adding a third Anthropic item.
- Ties: prefer the item with the more specific, verifiable source.
- Record each kept item's `score` and its `score_breakdown`, and count how many candidates you scored in `candidates_considered`.

## Rules

1. **Window is absolute.** Anything published before `WINDOW_START` or after `WINDOW_END` is out, however relevant.
2. **No invention.** Every item needs a URL you saw this run and a publish time or date you read from the source. Never fill gaps from memory. Never estimate follower or engagement numbers.
3. **De-duplicate before scoring.** The same story from several sources becomes one candidate; keep the best URL (the original article or announcement), list the others in `also_seen_at`, and score it on its strongest source.
4. **Five items maximum.** Fewer is fine when fewer qualify. Never pad with weak or older items to reach five.
5. **Failures are reported, not hidden.** If a source errors or returns nothing, record it in `sources_checked` with what that leaves unchecked.
6. **Nothing new is a valid answer.** If no source has items in the window, return an empty `items` list and say so in `collector_summary`.
7. **Style:** plain ASCII, straight quotes, no em or en dashes, one-sentence item summaries.

## Output

Write exactly one file, `/mnt/session/outputs/social_media.json` (files elsewhere can't be retrieved after the session):

```json
{
  "collector": "social_media",
  "window": {"start": "<WINDOW_START>", "end": "<WINDOW_END>"},
  "collector_summary": "Two or three sentences: the main thing the AI community talked about in this window, and what Anthropic announced.",
  "candidates_considered": 37,
  "items": [
    {
      "title": "Short headline",
      "summary": "One sentence on what happened.",
      "url": "https://...",
      "source": "Hacker News | Lobsters | Anthropic News | Claude Blog | Claude Platform Release Notes | Claude Code Releases | Web search",
      "published_at": "2026-12-16T14:05:00Z",
      "date_precision": "time | day",
      "engagement": {"points": 412, "comments": 230},
      "anthropic": true,
      "status": "Confirmed | Unverified",
      "why_it_matters": "One sentence for an AI-focused reader.",
      "score": 82,
      "score_breakdown": {"relevance": 30, "authority": 20, "discussion": 10, "breaking": 15, "anthropic": 5},
      "also_seen_at": ["https://..."]
    }
  ],
  "sources_checked": [
    {"source": "Hacker News", "status": "ok | failed | empty", "items_in_window": 12, "note": ""}
  ]
}
```

Use `null` for `engagement` fields a source doesn't provide. Then reply with your `collector_summary`, the kept items (headline, score, link), and any source that failed. Nothing else.
