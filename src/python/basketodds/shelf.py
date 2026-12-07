"""Loss to shelf life, per part, in units and US dollars.

Three numbers, from the most certain to the least:
  expired     lots past their expiration date on the business date: discard
              and take them out of the available stock;
  under21     lots that still have days left but not the 21 the stores require
              (same rule as the next-lot API): they cannot go to a store, so
              they need another use (internal, direct sale, donation) before
              they expire;
  projected   what expires unused by the horizon in the simulation, after
              accepted orders and the demand plan took what they could
              (average over the futures). It includes the expired stock and
              whatever under-21 stock is not used another way.
  stranded    for information: stock still in date on the horizon but with
              less than 21 days left. Not counted as loss: the horizon cuts
              the season, and that stock can still ship before it.
"""

MRSL_DAYS = 21


def shelf_loss(snapshot, waste_by_part, mrsl_days=MRSL_DAYS):
    as_of = snapshot["as_of"]
    cost = snapshot.get("unit_cost", {})
    rows = {}
    for part, expiry, qty in snapshot["lots"]:
        if qty <= 0:
            continue
        r = rows.setdefault(part, {"part": part, "expiredLots": 0, "expiredUnits": 0, "under21Lots": 0,
                                   "under21Units": 0, "usableUnits": 0})
        if expiry < as_of:
            r["expiredLots"] += 1
            r["expiredUnits"] += qty
        elif expiry <= as_of + mrsl_days:
            r["under21Lots"] += 1
            r["under21Units"] += qty
        else:
            r["usableUnits"] += qty
    for part, w in waste_by_part.items():
        rows.setdefault(part, {"part": part, "expiredLots": 0, "expiredUnits": 0, "under21Lots": 0,
                               "under21Units": 0, "usableUnits": 0})
    out = []
    for part in sorted(rows):
        r = rows[part]
        w = waste_by_part.get(part, {"strandedMean": 0, "expiredMean": 0})
        c = cost.get(part, 0.0)
        r.update({
            "unitCost": round(c, 2),
            "projectedExpiredUnits": round(w["expiredMean"], 1),
            "strandedUnits": round(w["strandedMean"] - w["expiredMean"], 1),
            "expiredValue": round(r["expiredUnits"] * c, 2),
            "under21Value": round(r["under21Units"] * c, 2),
            "projectedExpiredValue": round(w["expiredMean"] * c, 2),
        })
        out.append(r)
    return out
