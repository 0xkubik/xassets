#!/usr/bin/env python3
"""Charts and a summary table for the efficiency / safety study.

    python test/invariant/scripts/analyze_simulations.py [run_dir ...]

run_dir: test/invariant/reports/json/<RUN_ID> (default: the step<STEP_DAYS>_seed* folders, STEP_DAYS=5). Several runs (seeds)
of the same strategy are averaged; bands show min-max across runs. Output: test/invariant/reports/article/.
"""
import glob
import json
import os
import sys
from datetime import datetime, timezone

import matplotlib

matplotlib.use("Agg")
import matplotlib.dates as mdates  # noqa: E402
import matplotlib.pyplot as plt  # noqa: E402
import numpy as np  # noqa: E402

WAD = 1e18
BPS = 1e4
OUT = "test/invariant/reports/article"
ZONES = [("positionsFree", "свободная", "#2f9e44"), ("positionsBuffer", "буферная", "#ffd43b"),
         ("positionsLiquidation", "ликвидации", "#ff922b"), ("positionsUnbacked", "необеспеченности", "#e03131")]
CRISES = [("2021-05-12", "2021-07-20", "май 2021"), ("2022-05-05", "2022-06-30", "май–июнь 2022"),
          ("2022-11-06", "2022-11-30", "ноябрь 2022")]

plt.rcParams.update({
    "font.family": "Times New Roman", "mathtext.fontset": "stix", "font.size": 8,
    "axes.grid": True, "grid.alpha": .3,
})


def load(run_dirs):
    """{strategy: {"params": ..., "runs": [ticks, ...]}} with numbers as floats."""
    data = {}
    for run in run_dirs:
        for path in sorted(glob.glob(os.path.join(run, "*.json"))):
            for report in json.load(open(path)):
                name = report["summary"]["strategyParams"]["name"]
                p = report["summary"]["strategyParams"]["params"]
                ticks = [{k: float(v) for k, v in t.items()} for t in report["ticks"]]
                entry = data.setdefault(name, {"rf": float(p["collateralRatio"]) / BPS,
                                               "rl": float(p["liquidationRatio"]) / BPS, "runs": []})
                entry["runs"].append(ticks)
    return dict(sorted(data.items()))


def label(name, d):
    return f"{name.upper()}: $R_F$={d['rf']:.2f}, $R_L$={d['rl']:.2f}"


def series(runs, key, scale=1.0):
    """Runs aligned on the shortest one: dates, matrix [run, step]."""
    n = min(len(r) for r in runs)
    dates = [datetime.fromtimestamp(t["timestamp"], timezone.utc) for t in runs[0][:n]]
    return dates, np.array([[t[key] / scale for t in r[:n]] for r in runs])


def zone_shares(runs):
    n = min(len(r) for r in runs)
    m = np.array([[[t[k] for k, _, _ in ZONES] for t in r[:n]] for r in runs])   # run, step, zone
    total = m.sum(axis=2, keepdims=True)
    return np.divide(m, total, out=np.zeros_like(m), where=total > 0).mean(axis=0)  # step, zone


KINDS = [("unbackedBtc", "BTC"), ("unbackedEth", "ETH"), ("unbackedSol", "SOL")]
KIND_COLORS = {"BTC": "#f7931a", "ETH": "#2b2b2b", "SOL": "#9945ff"}


def summary_table(data):
    rows = []
    for name, d in data.items():
        runs = d["runs"]
        shares = [zone_shares([r]) for r in runs]
        liq = [sum(t["liquidations"] for t in r) for r in runs]
        liq_debt = [sum(t["liquidatedDebt"] for t in r) / WAD for r in runs]
        unbacked = [s[:, 3].max() for s in shares]
        risky = [(s[:, 2] + s[:, 3]).mean() for s in shares]
        pps = [r[-1]["pps"] / r[0]["pps"] - 1 for r in runs]
        row = {"strategy": name, "R_F": d["rf"], "R_L": d["rl"], "efficiency_max": 1 / d["rf"],
               "liquidations": np.mean(liq), "liquidated_debt": np.mean(liq_debt),
               "share_liq_or_unbacked_avg": np.mean(risky), "share_unbacked_max": np.mean(unbacked),
               "pps_change": np.mean(pps), "runs": len(runs), "risky_runs": risky}
        for key, _ in KINDS:
            row["unbacked_" + key] = np.mean([np.mean([t[key] for t in r]) for r in runs])
        rows.append(row)
    return rows


def fig_by_kind(rows):
    """Average number of unbacked positions by collateral kind: the most volatile kind pays
    for thresholds shared by all of them."""
    fig, ax = plt.subplots(figsize=(5.5, 2.8))
    width = 0.26
    x = np.arange(len(rows))
    for j, (key, kind) in enumerate(KINDS):
        ax.bar(x + (j - 1) * width, [r["unbacked_" + key] for r in rows], width,
               color=KIND_COLORS[kind], label=kind)
    ax.set_xticks(x, [r["strategy"].upper() for r in rows])
    ax.set_ylabel("среднее число необеспеченных\nпозиций")
    ax.legend(frameon=False)
    fig.tight_layout()
    fig.savefig(os.path.join(OUT, "by_kind.png"), dpi=300)


def smooth(a, window=5):
    """Rolling mean along the step axis: the step itself makes the zone split jump, and the
    figure should show the regime, not the jump."""
    if len(a) < window:
        return a
    kernel = np.ones(window) / window
    # a is [step, series]: smooth each series along the step axis
    return np.array([np.convolve(col, kernel, mode="same") for col in a.T]).T


def fig_zones(data):
    names = os.environ.get("ZONE_STRATEGIES", "").split()
    names = [n for n in names if n in data] or list(data)
    fig, axes = plt.subplots(len(names), 1, figsize=(5.5, 0.9 * len(names)), sharex=True)
    for ax, name in zip(np.atleast_1d(axes), names):
        dates, _ = series(data[name]["runs"], "timestamp")
        sh = smooth(zone_shares(data[name]["runs"]))
        ax.stackplot(dates, sh.T * 100, colors=[c for _, _, c in ZONES], linewidth=0)
        ax.set_ylim(0, 100)
        ax.set_ylabel("%")
        ax.set_title(label(name, data[name]), fontsize=8, loc="left")
    handles = [plt.Rectangle((0, 0), 1, 1, color=c) for _, _, c in ZONES]
    fig.legend(handles, [f"зона: {z}" for _, z, _ in ZONES], loc="lower center", ncol=4, frameon=False)
    np.atleast_1d(axes)[-1].xaxis.set_major_formatter(mdates.DateFormatter("%Y"))
    fig.tight_layout(rect=(0, .04, 1, 1))
    fig.savefig(os.path.join(OUT, "zones.png"), dpi=300)


def _coverage(d):
    n = min(len(r) for r in d["runs"])
    dates = [datetime.fromtimestamp(t["timestamp"], timezone.utc) for t in d["runs"][0][:n]]
    m = np.array([[int(t["collateralTVL"]) / int(t["syntheticAssetsTVL"])
                   if int(t["syntheticAssetsTVL"]) else np.nan for t in r[:n]] for r in d["runs"]])
    return dates, m


def fig_coverage_pair(data, names=("s1", "s6")):
    """S1 against S6 only: the area below the solvency line is filled, so the contrast reads at once."""
    names = [n for n in names if n in data] or list(data)[:2]
    fig, axes = plt.subplots(len(names), 1, figsize=(5.5, 1.9 * len(names)), sharex=True, sharey=True)
    for ax, name in zip(np.atleast_1d(axes), names):
        dates, m = _coverage(data[name])
        mean = m.mean(axis=0)
        ax.plot(dates, mean, color="#1c7ed6", lw=1.2)
        if len(m) > 1:
            ax.fill_between(dates, m.min(axis=0), m.max(axis=0), color="#1c7ed6", alpha=.12, lw=0)
        ax.fill_between(dates, mean, 1, where=mean < 1, color="#e03131", alpha=.25, lw=0, interpolate=True)
        ax.axhline(1, color="#e03131", lw=.8, ls="--")
        for start, end, _ in CRISES:
            ax.axvspan(datetime.fromisoformat(start), datetime.fromisoformat(end), color="grey", alpha=.12, lw=0)
        ax.set_ylim(0, 2.2)
        ax.set_ylabel("залог / долг")
        ax.set_title(label(name, data[name]), fontsize=8, loc="left")
    np.atleast_1d(axes)[-1].xaxis.set_major_formatter(mdates.DateFormatter("%Y"))
    fig.tight_layout()
    fig.savefig(os.path.join(OUT, "coverage_pair.png"), dpi=300)


def fig_lines(data, key, scale, ylabel, fname, cumulative=False, relative=False):
    fig, ax = plt.subplots(figsize=(5.5, 2.8))
    colors = plt.cm.viridis(np.linspace(0, .9, len(data)))
    for c, (name, d) in zip(colors, data.items()):
        dates, m = series(d["runs"], key, scale)
        if cumulative:
            m = m.cumsum(axis=1)
        if relative:
            m = m / m[:, :1]
        ax.plot(dates, m.mean(axis=0), color=c, label=label(name, d), lw=1.2)
        if len(m) > 1:
            ax.fill_between(dates, m.min(axis=0), m.max(axis=0), color=c, alpha=.15, lw=0)
    for start, end, _ in CRISES:
        ax.axvspan(datetime.fromisoformat(start), datetime.fromisoformat(end), color="grey", alpha=.12, lw=0)
    ax.set_ylabel(ylabel)
    ax.xaxis.set_major_formatter(mdates.DateFormatter("%Y"))
    ax.legend(fontsize=8, frameon=False)
    fig.tight_layout()
    fig.savefig(os.path.join(OUT, fname), dpi=300)


def fig_tradeoff(rows):
    fig, ax = plt.subplots(figsize=(5.5, 3.5))
    x = [r["efficiency_max"] * 100 for r in rows]
    y = [r["share_liq_or_unbacked_avg"] * 100 for r in rows]
    lo = [(r["share_liq_or_unbacked_avg"] - min(r["risky_runs"])) * 100 for r in rows]
    hi = [(max(r["risky_runs"]) - r["share_liq_or_unbacked_avg"]) * 100 for r in rows]
    ax.errorbar(x, y, yerr=[lo, hi], fmt="-o", color="#1c7ed6", ecolor="#adb5bd", capsize=3)
    for r, xi, yi in zip(rows, x, y):
        ax.annotate(r["strategy"].upper(), (xi, yi), textcoords="offset points", xytext=(5, 4), fontsize=8)
    ax.set_xlabel("эффективность капитала $1/R_F$, %")
    ax.set_ylabel("средняя доля позиций в зонах\nликвидации и необеспеченности, %")
    fig.tight_layout()
    fig.savefig(os.path.join(OUT, "tradeoff.png"), dpi=300)


def main():
    step = os.environ.get("STEP_DAYS", "5")
    run_dirs = sys.argv[1:] or sorted(
        d for d in glob.glob(f"test/invariant/reports/json/active_step{step}_seed*")
        if os.path.isdir(d)
    )
    data = load(run_dirs)
    if not data:
        sys.exit("no reports found")
    os.makedirs(OUT, exist_ok=True)
    rows = summary_table(data)
    csv_keys = [k for k in rows[0] if k != "risky_runs"]
    with open(os.path.join(OUT, "summary.csv"), "w") as f:
        f.write(",".join(csv_keys) + "\n")
        for r in rows:
            f.write(",".join(
                f"{r[k]:.6g}" if isinstance(r[k], (float, np.floating)) else str(r[k]) for k in csv_keys
            ) + "\n")
    fig_zones(data)
    fig_lines(data, "liquidations", 1, "число ликвидаций (накопленно)", "liquidations.png", cumulative=True)
    fig_lines(data, "pps", WAD, "долг на одну долю, отн. начала", "pps.png", relative=True)
    fig_coverage_pair(data)
    fig_tradeoff(rows)
    fig_by_kind(rows)
    for r in rows:
        print({k: (round(float(v), 4) if isinstance(v, (float, np.floating)) else v) for k, v in r.items()})
    for run in run_dirs:
        for path in sorted(glob.glob(os.path.join(run, "*.json"))):
            rep = json.load(open(path))[0]
            fails = rep.get("failures", [])
            unreadable = max((int(t.get("positionsUnreadable", 0)) for t in rep["ticks"]), default=0)
            if fails or unreadable:
                kinds = {}
                for f in fails:
                    key = (f["action"], f["reason"][:10])
                    kinds[key] = kinds.get(key, 0) + 1
                print(f"{path}: {len(rep['ticks'])} steps, unreadable positions up to {unreadable}, "
                      f"first failures (action, selector): {kinds}")
    print("charts:", OUT)


if __name__ == "__main__":
    main()
