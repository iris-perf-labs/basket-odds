"""Purchase preview: "what if I buy N units of part P from supplier S, ordered
on day D?" Used to adjust a suggested purchase (other quantity, supplier or
day) and to plan a purchase the buy plan did not suggest.

Same simulation as the odds run, same futures (seed), with and without the
purchase. "Without" is what SCO has plus the decisions already approved here
(an approved purchase counts as on the way), so the answer is the effect of
this purchase on top of everything already decided.

The purchase arrives after a lead time drawn from the supplier's past
deliveries of the part. A supplier that never delivered the part gets the
lead times of the part's other suppliers, and the answer says so.
"""

import datetime
import json

from .buyplan import _expired_value
from .odds import _pct, simulate
from .source import build_snapshot

PREVIEW_ID = "PREVIEW|1"


def lead_pool(snapshot, supplier, part):
    """Past lead times (days) of supplier for part, and whether they are the
    supplier's own. Falls back to every supplier of the part."""
    lead = snapshot.get("lead_times", {})
    own = lead.get("%s|%s" % (supplier, part))
    if own:
        return sorted(own), True
    pooled = sorted(x for k, v in lead.items() if k.endswith("|" + part) for x in v)
    return (pooled or [0]), False


def summary(result, cost):
    return {"ordersOnTime": round(result["ordersOnTimeMean"], 1),
            "basketsOnTime": round(result["basketsOnTimeMean"], 1),
            "expiredValue": round(_expired_value(result, cost), 2)}


def preview(snapshot, part, supplier, units, order_day, runs=100, seed=20261211):
    as_of = snapshot["as_of"]
    cost = snapshot.get("unit_cost", {})
    order_day = max(order_day, as_of)
    pool, own = lead_pool(snapshot, supplier, part)
    add = [{"id": PREVIEW_ID, "kind": "new", "supplier": supplier, "part": part, "qty": int(units),
            "base": order_day, "lead": pool, "ref": PREVIEW_ID}]
    before = simulate(snapshot, runs=runs, seed=seed)
    after = simulate(snapshot, runs=runs, seed=seed, changes={"add": add})
    b, a = summary(before, cost), summary(after, cost)
    expired = round(after["expiredByInbound"].get(PREVIEW_ID, 0.0), 1)
    arrive50 = max(order_day + _pct(pool, 0.5), as_of + 1)
    arrive90 = max(order_day + _pct(pool, 0.9), as_of + 1)
    value = round(units * cost.get(part, 0.0), 2)
    return {
        "runs": runs, "seed": seed,
        "item": part, "supplier": supplier, "units": int(units),
        "orderDay": order_day, "arriveTypical": arrive50, "arriveBy90": arrive90,
        "leadTimesFromSupplier": own, "leadTimesSeen": len(pool),
        "unitCost": round(cost.get(part, 0.0), 2), "value": value,
        "without": b, "with": a,
        "gain": {"ordersOnTime": round(a["ordersOnTime"] - b["ordersOnTime"], 1),
                 "basketsOnTime": round(a["basketsOnTime"] - b["basketsOnTime"], 1),
                 "expiredValue": round(a["expiredValue"] - b["expiredValue"], 2)},
        "unitsExpiredUnused": expired,
        "shortBasketsOfPart": {"without": round(before["shortBasketsByPart"].get(part, 0.0), 1),
                               "with": round(after["shortBasketsByPart"].get(part, 0.0), 1)},
    }


def sentence(p):
    """The measured effect in one line, stored with the decision."""
    iso = lambda d: datetime.date.fromordinal(d).isoformat()
    text = ("Measured with this purchase (%d futures): orders on time %.1f -> %.1f, baskets on time %.1f -> %.1f, "
            "shelf-life loss $%s -> $%s; %.1f of its units expire unused; arrives by %s in 9 futures out of 10."
            % (p["runs"], p["without"]["ordersOnTime"], p["with"]["ordersOnTime"],
               p["without"]["basketsOnTime"], p["with"]["basketsOnTime"],
               format(round(p["without"]["expiredValue"]), ","), format(round(p["with"]["expiredValue"]), ","),
               p["unitsExpiredUnused"], iso(p["arriveBy90"])))
    if not p["leadTimesFromSupplier"]:
        text += " The supplier never delivered this part: lead times of its other suppliers were used."
    return text


def preview_json(query, as_of, horizon, part, supplier, units, order_day, runs=100, seed=20261211):
    snap = build_snapshot(query, as_of, horizon)
    p = preview(snap, part, supplier, units, order_day, runs=runs, seed=seed)
    p["effect"] = sentence(p)
    for key in ("orderDay", "arriveTypical", "arriveBy90"):
        p[key] = datetime.date.fromordinal(p[key]).isoformat()
    return json.dumps(p)
