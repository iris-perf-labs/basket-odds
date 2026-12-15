"""Backtest of the delivery odds: does "70% chance to arrive by its ETA" come
true about 70% of the time?

Rolling origin: for every cutoff day from first_cutoff to the day before the
business date, the engine only sees what was known that day:
  - history: per supplier, the days its shipments took to arrive, and how long
    the ones on the road had been travelling (travel.py), the same pool the
    simulation draws from;
  - questions: shipments already shipped and not yet arrived on the cutoff,
    with an ETA after the cutoff and on or before the business date (so the
    answer is known today).
For each one it gives the chance to arrive on or before the ETA, with the same
code as the simulation (a delivery not arrived yet only draws delays it can
still have). Then the real arrival says yes or no.

Scores:
  Brier       mean of (chance - outcome)^2; 0 is perfect, lower is better.
  base        the same score for a forecast with no model: the share of all
              deliveries on time by the cutoff, the same number for everyone.
  skill       1 - Brier / base: how much better than the share. 0 = no better.
  supplier    the same score when each supplier gets its own share on time.
  hindsight   the same score for the best single number, known only afterwards:
              no forecast that gives everyone the same chance can beat it.
  reliability per band of chance (0-10%, 10-20%, ...): mean chance given and
              share that came true. A calibrated forecast has them close.
A shipment is asked again on every cutoff while it travels, so the points are
not independent; the number of distinct shipments is reported too.

That question leaves out the trucks already past their ETA, and the first sentence
of the app is about them. window_backtest asks the question of that sentence: will
it be here by the next working day, for every truck on the road, overdue ones too;
and will at least one of the deliveries that carry a part be here by then.
"""

import datetime

from .odds import _eligible_offsets
from .travel import chance_by, chance_enough, delays, supplier_travel


def _known(shipments, cutoff):
    """The shipments as they stood on the evening of the cutoff: {supplier: Trips}."""
    return supplier_travel(
        [dict(s, arrived=s["arrived"] if s["arrived"] is not None and s["arrived"] <= cutoff else None)
         for s in shipments if s["shipped"] is not None and s["shipped"] <= cutoff], cutoff + 1)


def _on_the_road(s, cutoff):
    return s["eta"] is not None and s["shipped"] is not None and s["shipped"] <= cutoff \
        and (s["arrived"] is None or s["arrived"] > cutoff)


def _draws(s, travel, cutoff):
    """The arrivals the simulation can draw for a shipment on the road, as days from its ETA."""
    item = {"supplier": s["supplier"], "kind": "transit", "base": s["eta"],
            "pool": delays(travel[s["supplier"]], s["shipped"], s["eta"], cutoff + 1) if s["supplier"] in travel else []}
    return _eligible_offsets(item, {}, cutoff + 1)[0] if item["pool"] else []


def arrival_backtest(shipments, first_cutoff, as_of):
    """shipments: dicts with supplier, shipped, eta, arrived (day numbers;
    arrived None if not arrived yet). Returns points and summary."""
    points = []
    for cutoff in range(first_cutoff, as_of):
        past = {}
        for s in shipments:
            if s["arrived"] is not None and s["arrived"] <= cutoff and s["eta"] is not None:
                past.setdefault(s["supplier"], []).append(s["arrived"] - s["eta"])
        history = [d for o in past.values() for d in o]
        if not history:
            continue
        base = sum(1 for d in history if d <= 0) / len(history)
        travel = _known(shipments, cutoff)
        for s in shipments:
            if not _on_the_road(s, cutoff) or not (cutoff < s["eta"] <= as_of):
                continue
            ok = _draws(s, travel, cutoff)
            chance = sum(1 for d in ok if d <= 0) / len(ok) if ok else base
            own = past.get(s["supplier"])
            outcome = 1 if s["arrived"] is not None and s["arrived"] <= s["eta"] else 0
            points.append({"cutoff": cutoff, "id": s["id"], "supplier": s["supplier"], "chance": chance,
                           "base": base, "outcome": outcome,
                           "baseSupplier": sum(1 for d in own if d <= 0) / len(own) if own else base})
    return points, summarize(points)


def window_backtest(shipments, parts, first_cutoff, as_of, days):
    """Will it be here `days` days after the cutoff? Every truck on the road is asked, the
    overdue ones included. parts: {shipment id: parts it carries}, for the question of the
    first sentence of the app: at least one of the deliveries of a part is here by then."""
    asked, groups = [], []
    for cutoff in range(first_cutoff, as_of - days + 1):
        travel, carry = _known(shipments, cutoff), {}
        for s in shipments:
            ok = _draws(s, travel, cutoff) if _on_the_road(s, cutoff) else []
            if not ok:
                continue
            p = {"cutoff": cutoff, "id": s["id"], "supplier": s["supplier"], "overdue": s["eta"] <= cutoff,
                 "chance": chance_by(ok, s["eta"], cutoff + days),
                 "outcome": 1 if s["arrived"] is not None and s["arrived"] <= cutoff + days else 0}
            asked.append(p)
            for part in parts.get(s["id"], ()):
                carry.setdefault(part, []).append(p)
        for part, trucks in carry.items():
            groups.append({"cutoff": cutoff, "chance": chance_enough([(1, p["chance"], p["id"]) for p in trucks], 1),
                           "trucks": len(trucks),
                           "outcome": max(p["outcome"] for p in trucks)})

    def told(points):
        n = len(points)
        return {"questions": n, "meanChance": round(sum(p["chance"] for p in points) / n, 4) if n else None,
                "cameTrue": round(sum(p["outcome"] for p in points) / n, 4) if n else None}
    return {"days": days, "cutoffs": len(set(p["cutoff"] for p in asked)), "shipments": len(set(p["id"] for p in asked)),
            "every": told(asked), "overdue": told([p for p in asked if p["overdue"]]),
            "sure": told([p for p in asked if p["chance"] >= 0.9]),
            "anyOfPart": dict(told(groups), fewest=min((g["trucks"] for g in groups), default=0),
                              most=max((g["trucks"] for g in groups), default=0),
                              missed=sum(1 - g["outcome"] for g in groups)),
            "sameSupplier": same_supplier(asked)}


def same_supplier(asked):
    """Are the trucks of one supplier late together? Every morning, every two trucks on the road:
    the share of pairs where both missed the day, for two trucks of one supplier and for two
    of different suppliers. If one supplier's trucks were late together, the first share would
    be the larger one."""
    by = {}
    for p in asked:
        by.setdefault(p["cutoff"], []).append(p)
    n = {True: [0, 0], False: [0, 0]}  # same supplier -> [pairs, both missed]
    for trucks in by.values():
        for i in range(len(trucks)):
            for j in range(i + 1, len(trucks)):
                a, b = trucks[i], trucks[j]
                k = n[a["supplier"] == b["supplier"]]
                k[0] += 1
                k[1] += (1 - a["outcome"]) * (1 - b["outcome"])
    share = lambda k: round(k[1] / k[0], 4) if k[0] else None
    return {"pairs": n[True][0], "bothMissed": share(n[True]), "otherPairs": n[False][0], "otherBothMissed": share(n[False])}


def summarize(points):
    n = len(points)
    if not n:
        return {"points": 0}
    brier = sum((p["chance"] - p["outcome"]) ** 2 for p in points) / n
    brier_base = sum((p["base"] - p["outcome"]) ** 2 for p in points) / n
    brier_supplier = sum((p.get("baseSupplier", p["base"]) - p["outcome"]) ** 2 for p in points) / n
    came = sum(p["outcome"] for p in points) / n
    bands = []
    for i in range(10):
        lo, hi = i / 10, (i + 1) / 10
        inside = [p for p in points if lo <= p["chance"] < hi or (i == 9 and p["chance"] == 1)]
        if inside:
            bands.append({"from": lo, "to": hi, "points": len(inside),
                          "meanChance": round(sum(p["chance"] for p in inside) / len(inside), 3),
                          "cameTrue": round(sum(p["outcome"] for p in inside) / len(inside), 3)})
    return {
        "points": n,
        "shipments": len(set(p["id"] for p in points)),
        "cutoffs": len(set(p["cutoff"] for p in points)),
        "cameTrue": round(came, 3),
        "brier": round(brier, 4),
        "brierBase": round(brier_base, 4),
        "brierSupplier": round(brier_supplier, 4),
        "brierHindsight": round(came * (1 - came), 4),
        "skill": round(1 - brier / brier_base, 3) if brier_base else None,
        "bands": bands,
    }


def run_json(query, as_of):
    """Backtest on the SCO supply shipments. Arrivals after the business date
    count as not arrived yet. The first cutoff leaves five days of history."""
    import json

    from .source import day
    from .store import to_horolog
    from .wave import next_work_day

    shipments = []
    for uid, supplier, shipped, eta, arrived in query(
            "SELECT uid, supplierId, actualShipDate, estimatedTimeOfArrival, actualTimeOfArrival "
            "FROM SC_Data.SupplyShipment"):
        a = day(arrived)
        shipments.append({"id": uid, "supplier": supplier, "shipped": day(shipped), "eta": day(eta),
                          "arrived": a if a is not None and a <= as_of else None})
    arrivals = [s["arrived"] for s in shipments if s["arrived"] is not None]
    if not arrivals:
        return json.dumps({"points": 0})
    first = min(arrivals) + 5
    _, summary = arrival_backtest(shipments, first, as_of)
    summary["firstCutoff"] = to_horolog(first)
    parts = {}
    for uid, part in query("SELECT supplyShipmentId, productId FROM SC_Data.SupplyShipmentLine"):
        parts.setdefault(uid, set()).add(part)
    # As far ahead as the app looks: from the data's day to the next working day.
    ahead = next_work_day(datetime.date.fromordinal(as_of).isoformat()).toordinal() - as_of
    summary["nextWorkingDay"] = window_backtest(shipments, parts, first, as_of, ahead)
    return json.dumps(summary)
