"""Goal simulator: "I want N baskets of product X by day D".

Answers, in order:
  1. Can it be done, and with what chance (Monte Carlo, accepted orders first).
  2. Which part is the bottleneck and how much of each part is missing.
  3. Per supplier: what is already coming for each part, and the chance it
     arrives by D. For what is still missing: the last day to order more so it
     arrives by D with 90% chance (backward scheduling on past lead times).
  4. Plan B: the most baskets with 90% chance by D, and the earliest day for N.
"""

import datetime
import json
from collections import defaultdict

import random

from .odds import _available, _pct, goal, order_by, prepare, run_once
from .whatif import lead_pool
from .source import build_snapshot


def _p_by(item, due, offsets, as_of):
    pool = offsets.get(item["supplier"], {}).get(item["kind"]) or [0]
    floor = as_of if item["kind"] == "transit" else as_of + 1
    ok = [d for d in pool if item["base"] + d >= floor]
    if not ok:
        return 1.0 if floor <= due else 0.0
    return sum(1 for d in ok if item["base"] + d <= due) / len(ok)


def earliest_day(snapshot, product, qty, due, horizon, runs=100, seed=20261211, confidence=0.9):
    """First day from due to horizon with at least `confidence` chance of qty
    baskets. One pass: every future is watched on every day at once."""
    prep = prepare(snapshot, with_plan=False)
    recipe = prep["bom"][product]
    rng = random.Random(seed)
    days = list(range(due, horizon + 1))
    hits = defaultdict(int)
    for _ in range(runs):
        _, _, snaps, _ = run_once(prep, rng, watch_days=days)
        for d in days:
            stock, held = snaps[d]
            kits = min(max(0, _available(stock.get(part, []), d + prep["mrsl"]) - held.get(part, 0)) // per
                       for part, per in recipe)
            hits[d] += kits >= qty
    return next((d for d in days if hits[d] / runs >= confidence), None)


def purchase_plan(snapshot, result, product, qty, due, runs=300, seed=20261211):
    """What to buy so the goal holds, and the chance once it is bought.

    For every part still short in 1 of 10 futures: the units short in that
    future, from the supplier whose last safe order day is the latest (the
    fastest one). Ordered on the day its slowest past delivery would still
    arrive in time (or today, if that day has passed): ordering on the last
    day of the 90% lead would stack the delivery risk on the stock risk and
    land near 81%, not 90%. A delivery lasts as long as the
    freshest lot of the part (fresh life) and must still have the minimum
    shelf life on the goal day, so ordering much earlier can make it expire
    first: the plan also says from which day it is worth ordering.
    Suppliers have no capacity limit in the data; the plan assumes none."""
    as_of = snapshot["as_of"]
    mrsl = snapshot.get("mrsl_days", 21)
    life = snapshot.get("fresh_life", {})
    cost = snapshot.get("unit_cost", {})
    orders, too_late, extra = [], [], []
    for p in result["parts"]:
        units = int(p["shortP90"])
        if units <= 0:
            continue
        in_time = [o for o in p["orderMore"] if o["inTime"]]
        if not in_time:
            too_late.append(p["part"])
            continue
        best = in_time[0]
        pool, _ = lead_pool(snapshot, best["supplier"], p["part"])
        fresh = life.get(p["part"], 365)
        # Earliest order day whose delivery, even a fast one, still has
        # mrsl days of shelf life left on the goal day.
        order_from = due + mrsl - fresh - _pct(pool, 0.1)
        order_on = max(as_of, due - max(pool), order_from)
        orders.append({"part": p["part"], "supplier": best["supplier"], "units": units,
                       "orderOn": order_on, "orderBy": best["orderBy"],
                       "orderFrom": order_from if order_from > as_of else None,
                       "arriveBy90": order_on + best["leadP90"],
                       "value": round(units * cost.get(p["part"], 0.0), 2)})
        extra.append({"id": "GOAL|" + p["part"], "kind": "new", "supplier": best["supplier"], "part": p["part"],
                      "qty": units, "base": order_on, "lead": pool, "ref": "GOAL|" + p["part"]})
    if not extra:
        return {"orders": [], "tooLate": too_late, "pReach": result["pReach"], "max90": result["max90"]}
    after = goal(snapshot, product, qty, due, runs=runs, seed=seed, extra=extra)
    return {"orders": orders, "tooLate": too_late, "pReach": after["pReach"], "max90": after["max90"]}


def goal_report(snapshot, product, qty, due, runs=300, seed=20261211, quick=False):
    """quick: for the app's simulator, which already reads the floor and the
    earliest day from the stored table (reach.py): 100 futures and no
    earliest-day search, so the purchase plan answers in a few seconds."""
    if quick:
        runs = min(runs, 100)
    as_of, horizon = snapshot["as_of"], snapshot["horizon"]
    result = goal(snapshot, product, qty, due, runs=runs, seed=seed)
    lead = snapshot.get("lead_times", {})
    suppliers_of = defaultdict(set)
    for key in lead:
        supplier, part = key.split("|", 1)
        suppliers_of[part].add(supplier)

    parts = []
    for p in result["parts"]:
        part = p["part"]
        coming = defaultdict(lambda: {"units": 0, "unitsLikelyByDue": 0.0, "deliveries": 0})
        for item in snapshot["inbound"]:
            if item["part"] != part:
                continue
            chance = _p_by(item, due, snapshot["offsets"], as_of)
            c = coming[item["supplier"]]
            c["units"] += item["qty"]
            c["unitsLikelyByDue"] += item["qty"] * chance
            c["deliveries"] += 1
        order_more = []
        if p["shortP90"] > 0:
            for supplier in sorted(suppliers_of[part]):
                last = order_by(due, lead.get(supplier + "|" + part, []))
                if last is not None:
                    order_more.append({"supplier": supplier, "orderBy": last, "inTime": last >= as_of,
                                       "leadP90": due - last})
            order_more.sort(key=lambda o: -o["orderBy"])
        parts.append(dict(p, coming=[dict(v, supplier=k, unitsLikelyByDue=round(v["unitsLikelyByDue"]))
                                     for k, v in sorted(coming.items())],
                          orderMore=order_more))

    result["parts"] = parts
    result["earliestDayForQty"] = None if result["pReach"] >= 0.9 or quick else \
        earliest_day(snapshot, product, qty, due, horizon, seed=seed)
    result["purchase"] = None if result["pReach"] >= 0.9 else \
        purchase_plan(snapshot, result, product, qty, due, runs=runs, seed=seed)
    if result["pReach"] >= 0.9:
        verdict = "yes"
    elif result["pReach"] >= 0.5:
        verdict = "risky"
    else:
        verdict = "no"
    result["verdict"] = verdict
    return result


def _iso(day):
    return None if day is None else datetime.date.fromordinal(day).isoformat()


def _purchase_json(p):
    if p is None:
        return None
    return {
        "chance": round(p["pReach"], 3),
        "mostWith90": p["max90"],
        "orders": [{"part": o["part"], "supplier": o["supplier"], "units": o["units"],
                    "orderOn": _iso(o["orderOn"]), "orderBy": _iso(o["orderBy"]), "notBefore": _iso(o["orderFrom"]),
                    "arriveBy90": _iso(o["arriveBy90"]), "value": o["value"]} for o in p["orders"]],
        "noOrderInTime": p["tooLate"],
        "assumes": "Suppliers can deliver any quantity; each purchase is placed on its orderOn day "
                   "(orderBy is the last day, with 9 of 10 past deliveries in time).",
    }


def report_json(query, as_of, horizon, product, qty, due, runs=300, seed=20261211, quick=False):
    """The goal report as JSON text for the REST API (dates as YYYY-MM-DD)."""
    snap = build_snapshot(query, as_of, horizon, with_plan=False)
    if product not in snap["bom"]:
        raise ValueError("unknown product")
    r = goal_report(snap, product, qty, due, runs=runs, seed=seed, quick=quick)
    out = {
        "product": product,
        "baskets": qty,
        "by": _iso(due),
        "asOf": _iso(as_of),
        "verdict": r["verdict"],
        "chance": round(r["pReach"], 3),
        "mostWith90": r["max90"],
        "mostTypical": r["maxP50"],
        "earliestDayFor90": _iso(r["earliestDayForQty"]),
        "bottleneck": r["bottleneck"],
        "withPurchase": _purchase_json(r["purchase"]),
        "rule": "Accepted store orders keep their parts; the goal gets what is left. "
                "Lots count only with 21 days of shelf life left on the goal day.",
        "runs": r["runs"],
        "seed": r["seed"],
        "parts": [],
    }
    for p in r["parts"]:
        out["parts"].append({
            "part": p["part"],
            "perBasket": p["perBasket"],
            "need": p["need"],
            "chanceShort": round(p["pShort"], 3),
            "shortTypical": p["shortP50"],
            "shortWith90": p["shortP90"],
            "coming": p["coming"],
            "orderMore": [{"supplier": o["supplier"], "orderBy": _iso(o["orderBy"]), "stillInTime": o["inTime"],
                           "leadDaysP90": o["leadP90"]} for o in p["orderMore"]],
        })
    return json.dumps(out)
