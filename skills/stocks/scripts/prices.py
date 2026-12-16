#!/usr/bin/env python3
"""Print price and 1D/1W/1M/YTD returns for the AI stock universe (Yahoo Finance)."""
import argparse
import csv
import json
import os
import ssl
import sys
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from pathlib import Path

UNIVERSE = Path(__file__).resolve().parent.parent / "references" / "universe.csv"
URL = "https://query1.finance.yahoo.com/v8/finance/chart/{}?range=2y&interval=1d"

SSL_CTX = ssl.create_default_context()
# python.org builds on macOS often ship without CA certs; add the system bundle.
if os.path.exists("/etc/ssl/cert.pem"):
    SSL_CTX.load_verify_locations("/etc/ssl/cert.pem")


def fetch(ticker):
    req = urllib.request.Request(
        URL.format(urllib.parse.quote(ticker)), headers={"User-Agent": "Mozilla/5.0"}
    )
    with urllib.request.urlopen(req, timeout=15, context=SSL_CTX) as r:
        res = json.load(r)["chart"]["result"][0]
    offset = timedelta(seconds=res["meta"].get("gmtoffset", 0))
    closes = res["indicators"]["quote"][0]["close"]
    bars = [
        ((datetime.fromtimestamp(t, timezone.utc) + offset).date(), c)
        for t, c in zip(res["timestamp"], closes)
        if c is not None
    ]
    if not bars:
        raise ValueError("no price data")
    last_date, last = bars[-1]

    def since(cutoff):
        base = [c for d, c in bars if d <= cutoff]
        return f"{(last / base[-1] - 1) * 100:+.1f}%" if base else "n/a"

    return [
        f"{last:,.2f}",
        res["meta"].get("currency", "?"),
        since(last_date - timedelta(days=1)),
        since(last_date - timedelta(days=7)),
        since(last_date - timedelta(days=30)),
        since(last_date.replace(month=1, day=1) - timedelta(days=1)),
        str(last_date),
    ]


def row(item):
    layer, ticker, company = item
    try:
        return [layer, ticker, company] + fetch(ticker)
    except Exception as e:
        return [layer, ticker, company, f"error: {type(e).__name__}: {e}"]


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--layer", help="only this layer (see universe.csv)")
    p.add_argument("--tickers", help="comma-separated Yahoo tickers; may be outside the universe")
    args = p.parse_args()

    with open(UNIVERSE, newline="") as f:
        items = [(r["layer"], r["ticker"], r["company"]) for r in csv.DictReader(f)]
    if args.layer:
        layers = sorted({i[0] for i in items})
        if args.layer not in layers:
            sys.exit(f"unknown layer {args.layer!r}; choose from: {', '.join(layers)}")
        items = [i for i in items if i[0] == args.layer]
    if args.tickers:
        known = {i[1]: i for i in items}
        wanted = [t.strip().upper() for t in args.tickers.split(",") if t.strip()]
        items = [known.get(t, ("other", t, t)) for t in wanted]

    with ThreadPoolExecutor(max_workers=8) as ex:
        rows = list(ex.map(row, items))

    print("layer | ticker | company | price | ccy | 1D | 1W | 1M | YTD | as of")
    for r in rows:
        print(" | ".join(r))


if __name__ == "__main__":
    main()
