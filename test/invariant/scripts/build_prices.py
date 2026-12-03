#!/usr/bin/env python3
"""Build the oracle price file from daily Investing.com exports.

Input:  oracle-data/raw-data/<SYMBOL>_daily_investing.csv
        (columns "Дата","Цена",...; dates DD.MM.YYYY; numbers like "77.525,0").
Output: oracle-data/prices_5y.json  {symbol: [{price, timestamp}, ...]}

The closing price of day D becomes known at D+1 00:00 UTC. For every calendar
day T in [START, END] the file holds, for every asset, the last close of a day
before T. Weekends and holidays therefore carry the previous close, and all
assets share the same timestamps. Prices are scaled by 1e8.

Usage: python3 build_prices.py [START] [END]   (YYYY-MM-DD, defaults below)
"""
import csv, datetime as dt, glob, json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
RAW = os.path.join(HERE, "..", "oracle-data", "raw-data")
OUT = os.path.join(HERE, "..", "oracle-data", "prices_5y.json")
START = dt.date.fromisoformat(sys.argv[1] if len(sys.argv) > 1 else "2020-11-01")
END = dt.date.fromisoformat(sys.argv[2] if len(sys.argv) > 2 else "2025-11-01")


def number(s):
    return float(s.replace(".", "").replace(",", "."))


def load(path):
    closes = {}
    with open(path, encoding="utf-8-sig") as f:
        rows = csv.reader(f)
        header = next(rows)
        assert header[:2] == ["Дата", "Цена"], (path, header)
        for row in rows:
            closes[dt.datetime.strptime(row[0], "%d.%m.%Y").date()] = number(row[1])
    return dict(sorted(closes.items()))


def main():
    out = {}
    for path in sorted(glob.glob(os.path.join(RAW, "*_daily_investing.csv"))):
        symbol = os.path.basename(path).split("_")[0].lower()
        closes = load(path)
        days = list(closes)
        if days[0] >= START:
            sys.exit(f"{symbol}: data starts {days[0]}, after {START}")
        series, i, last = [], 0, None
        t = START
        while t <= END:
            while i < len(days) and days[i] < t:
                last = days[i]; i += 1
            if (t - last).days > 5:
                sys.exit(f"{symbol}: gap before {t} (last close {last})")
            ts = int(dt.datetime(t.year, t.month, t.day, tzinfo=dt.timezone.utc).timestamp())
            series.append({"price": round(closes[last] * 1e8), "timestamp": ts})
            t += dt.timedelta(days=1)
        out[symbol] = series
        print(f"{symbol:6s} {len(series)} days, {series[0]['price']/1e8:,.2f} -> {series[-1]['price']/1e8:,.2f}")
    with open(OUT, "w") as f:
        json.dump(out, f, indent=2)
    print(f"wrote {OUT}: {len(out)} assets, {START} .. {END}")


if __name__ == "__main__":
    main()
