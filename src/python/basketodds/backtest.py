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
"""

from .odds import _eligible_offsets
from .travel import delays, supplier_travel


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
        travel = supplier_travel(
            [dict(s, arrived=s["arrived"] if s["arrived"] is not None and s["arrived"] <= cutoff else None)
             for s in shipments if s["shipped"] is not None and s["shipped"] <= cutoff], cutoff + 1)
        for s in shipments:
            if s["eta"] is None or s["shipped"] is None or s["shipped"] > cutoff:
                continue
            if s["arrived"] is not None and s["arrived"] <= cutoff:
                continue
            if not (cutoff < s["eta"] <= as_of):
                continue
            item = {"supplier": s["supplier"], "kind": "transit", "base": s["eta"],
                    "pool": delays(travel.get(s["supplier"], []), s["shipped"], s["eta"])}
            ok = _eligible_offsets(item, {}, cutoff + 1)[0] if item["pool"] else []
            chance = sum(1 for d in ok if d <= 0) / len(ok) if ok else base
            own = past.get(s["supplier"])
            outcome = 1 if s["arrived"] is not None and s["arrived"] <= s["eta"] else 0
            points.append({"cutoff": cutoff, "id": s["id"], "supplier": s["supplier"], "chance": chance,
                           "base": base, "outcome": outcome,
                           "baseSupplier": sum(1 for d in own if d <= 0) / len(own) if own else base})
    return points, summarize(points)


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
    return json.dumps(summary)
