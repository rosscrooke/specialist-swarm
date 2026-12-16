---
name: stocks
description: Produce an up-to-date briefing on the AI industry - latest news, AI stock moves, the full AI supply chain (chips, fabs, equipment, memory, networking, servers, power, cooling, cloud, models, software), what an investor should consider, and which companies are worth picking up based on their future growth. Use this whenever the user asks which AI stocks to buy or pick, which companies will grow, what's happening in AI, about AI or semiconductor stocks, AI supply chain bottlenecks, data center buildout, hyperscaler capex, or how some news affects AI companies - even if they only name one ticker (NVDA, TSM, MU, ...) or don't say "briefing".
---

# AI industry tracker

Give the user a dated, sourced picture of the AI industry: what happened, how the stocks moved, where the supply chain stands, what to consider next, and which companies look worth picking up because of their future growth.

The value of this skill is freshness and accuracy. Training data is stale and a made-up price or headline can cost the user money, so every number comes from the price script or a source read in this session. If something can't be found, say so.

## Pick the scope

- **General ask** ("latest in AI?") -> full briefing, all layers.
- **One layer** ("how is AI memory doing?") -> that layer plus its direct suppliers and customers.
- **One company** ("what about MU?") -> company deep dive: news, price, its suppliers, customers, competitors, risks.
- **An event** ("new export controls, who is hit?") -> trace the event through the layers: first-order, then second-order names.
- **Picks** ("which stocks should I pick up?", "who will grow?") -> prices, the news that affects growth, and the Growth picks section in full.

Default time window is the last 7 days unless the user gives one.

## Workflow

1. **Get today's date** and use it in searches and in the report header.

2. **Get prices.** Run the bundled script (stdlib Python, no API key), from this skill's directory:
   ```bash
   python3 scripts/prices.py                      # full universe
   python3 scripts/prices.py --layer memory       # one layer
   python3 scripts/prices.py --tickers NVDA,MU    # specific tickers
   ```
   The universe and its layers live in `references/universe.csv`. If the news surfaces an important AI company not listed (new IPO, new supplier), include it with `--tickers` and tell the user it could be added. No list is ever truly "all" stocks, so never imply full market coverage.

   Returns are in each listing's local currency. If a ticker shows an error, report it as unavailable; do not fill in a number from memory.

3. **Get the news** with web search. Search per theme, in parallel, with the current month and year in the query:
   - model releases and lab news (OpenAI, Anthropic, Google, Meta, xAI, DeepSeek, Qwen, ...)
   - chips: GPU, custom ASIC, foundry, packaging (CoWoS)
   - memory: HBM / DRAM / NAND pricing and capacity
   - data centers: hyperscaler capex, neoclouds, power and grid deals
   - financing: big rounds, IPOs, debt raises, circular vendor deals
   - policy: export controls, tariffs, Taiwan/China, antitrust, regulation
   - earnings and guidance from universe companies

   Prefer primary sources (company IR, SEC filings, government releases), then Reuters/Bloomberg/FT/WSJ. Label single-source or rumored items as unconfirmed.

4. **Connect the layers.** Read `references/supply-chain.md` for who depends on whom and what signals to watch. This is the part a news feed can't do: for each major item, say who benefits, who is hurt, and through what link.

5. **Explain the big moves.** For the largest movers, search for the cause. If there's no clear cause, write "no clear catalyst found" instead of inventing one.

6. **Choose the growth picks.** Screen the universe for companies whose future growth is the reason to own them, then search for the numbers on each finalist (latest earnings, guidance, backlog, analyst estimates, valuation). Judge each on:
   - **Growth evidence:** revenue and earnings growth, management guidance, backlog or contracted demand
   - **Growth driver:** what makes it grow over the next 1-3 years, and its position in the supply chain (bottleneck owners can raise prices)
   - **Durability:** moat, customer concentration, cyclicality
   - **Funding:** can it pay for its growth from cash flow, or does it depend on new debt or equity?
   - **Price paid:** forward P/E or similar against expected growth. A great company can be a bad pick if the growth is already in the price.

   A recent price jump is not a growth reason, and neither is a price drop by itself. Pick 3-5, preferably from different layers so they aren't one bet. If fewer qualify, list fewer and say why. For a company-scope ask, give that one company its verdict.

7. **Write the report** in the format below.

Past briefings are kept in `reports/`, one file per date (`YYYY-MM-DD.md`). Read the latest one to see what changed since last time, but never reuse its prices or news as current. Save a new full briefing there when the user asks to keep it.

## Report format

Keep it readable in about 5 minutes. For narrow scopes, drop sections that don't apply.

```markdown
# AI industry update - <date> (window: <period>)

## In short
3-5 sentences: the state of play and the single most important thing.

## Top news
Numbered, max 8. Each: what happened (date) - why it matters - [source](url)

## Stocks
Table by supply chain layer: ticker | company | price | 1D | 1W | 1M | YTD
Then: top 5 gainers and top 5 losers for the week, with the reason where known.
State the price date.

## Supply chain health
Table: layer | status (tight / balanced / loosening) | evidence | names exposed

## What to consider
- Bull case: what supports further upside, with evidence
- Bear case: what could break, with evidence
- Bottlenecks: the constraint that matters most right now
- Valuation and concentration: what looks priced for perfection, single-customer or single-supplier risk
- Upcoming catalysts: dated events in the next 2-6 weeks (earnings, launches, policy deadlines)

## Growth picks
3-5 companies, strongest first:
### 1. <Company> (<ticker>) - <Pick up now | Pick up on a dip | Watch, not yet>
- Why it can grow: the driver, over 1-3 years
- Evidence: growth numbers, guidance or backlog, with [source](url)
- Price paid: current price and valuation versus expected growth
- Main risk: the most likely way this is wrong
- Change my mind if: a specific, checkable signal

Then **Avoid for now**: 2-3 popular names where the growth case is weak or already priced in, one line each.

## Watch next
3-5 specific signals that would change this view, and in which direction.

---
Research summary, not financial advice. Prices: Yahoo Finance as of <date>, may be delayed.
```

In "What to consider", always give both sides and tie each point to evidence. In "Growth picks", commit to a recommendation, because that is what the user wants, but keep growth estimates labeled as estimates and never promise a return or invent a figure. If a valuation number can't be found, say so and lower the verdict accordingly. Position size and the final decision stay with the user.
