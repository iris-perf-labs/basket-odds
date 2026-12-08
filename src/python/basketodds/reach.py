"""Goal simulator table, written at every odds run.

For every basket and every day to the horizon: how many baskets the parts on
hand and the parts already on the way can build after the accepted store
orders take theirs, as 21 quantiles over the futures. This is the floor: what
you can count on without buying anything.

And for every part: the fastest supplier and its lead time in 9 of 10 past
orders, so the screen can show from which day a purchase placed today arrives,
and how long such a delivery lasts.
"""

import datetime
import random
from collections import defaultdict

from .odds import _available, _pct, prepare, run_once
from .source import build_snapshot

STEPS = 21  # quantiles 0, 5%, ..., 100%


def _q(values, p):
    v = sorted(values)
    return v[min(len(v) - 1, int(p * len(v)))]


def fastest_suppliers(snapshot):
    """part -> (lead days in 9 of 10 past orders, supplier), the fastest one."""
    best = {}
    for key, pool in snapshot.get("lead_times", {}).items():
        supplier, part = key.split("|", 1)
        if not pool:
            continue
        lead = _pct(sorted(pool), 0.9)
        if part not in best or (lead, supplier) < best[part]:
            best[part] = (lead, supplier)
    return best


def reach_table(snapshot, runs=200, seed=20261211):
    prep = prepare(snapshot, with_plan=False)
    as_of, horizon, mrsl = prep["as_of"], prep["horizon"], prep["mrsl"]
    days = list(range(as_of, horizon + 1))
    products = sorted(prep["bom"])
    parts = sorted({p for recipe in prep["bom"].values() for p, _ in recipe})
    kits = {pr: defaultdict(list) for pr in products}
    avail = {pt: defaultdict(list) for pt in parts}
    rng = random.Random(seed)
    for _ in range(runs):
        _, _, snaps, _ = run_once(prep, rng, watch_days=days)
        for d in days:
            stock, held = snaps[d]
            free = {pt: max(0, _available(stock.get(pt, []), d + mrsl) - held.get(pt, 0)) for pt in parts}
            for pt in parts:
                avail[pt][d].append(free[pt])
            for pr in products:
                kits[pr][d].append(min(free[pt] // per for pt, per in prep["bom"][pr]))

    fast = fastest_suppliers(snapshot)
    life = prep["fresh_life"]
    out = {"asOf": _iso(as_of), "horizon": _iso(horizon), "runs": runs, "seed": seed, "mrslDays": mrsl,
           "days": [_iso(d) for d in days], "steps": [i / (STEPS - 1) for i in range(STEPS)],
           "products": {}, "parts": {}}
    for pr in products:
        recipe = prep["bom"][pr]
        leads = [fast[pt][0] if pt in fast else None for pt, _ in recipe]
        # A purchase placed today helps from the day its slowest part arrives.
        buy_arrives = None if None in leads else _iso(as_of + max(max(leads), 1))
        out["products"][pr] = {
            "recipe": [[pt, per] for pt, per in recipe],
            "kits": [[_q(kits[pr][d], s / (STEPS - 1)) for s in range(STEPS)] for d in days],
            "buyArrives": buy_arrives,
        }
    for pt in parts:
        lead, supplier = fast.get(pt, (None, None))
        out["parts"][pt] = {
            "p10": [_q(avail[pt][d], 0.1) for d in days],
            "p50": [_q(avail[pt][d], 0.5) for d in days],
            "fastestSupplier": supplier,
            "leadDaysP90": lead,
            "freshLifeDays": life.get(pt, 365),
        }
    return out


def _iso(day):
    return datetime.date.fromordinal(day).isoformat()


def reach_json(query, as_of, horizon, runs=200, seed=20261211):
    import json
    snap = build_snapshot(query, as_of, horizon, with_plan=False)
    return json.dumps(reach_table(snap, runs=runs, seed=seed), separators=(",", ":"))
