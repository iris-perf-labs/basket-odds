"""The pick list for the next shipping day: which lot each store order takes.

Sam ships first the orders already past their day, then the ones due on the
shipping day. A basket order ships whole, so an order gets lots only when every
part of every basket is covered; otherwise it is left out and says what it
misses, and its stock stays for the next order.

Lots are taken first expired first out (FEFO). A lot is offered only when it
still has min_days of shelf life on the shipping day (the store rule of the
contest: skip expired lots and those with less than 3 weeks left; a lot that
expires on day 21 itself is too soon, as in GET /lots/next). An order is late
when its committed day is before the shipping day. Lots without an expiry date
are left out.

Deliveries expected by the shipping day (on a truck, not received yet) do not
count as stock, since their lots and expiry dates are not known until they are
received. They answer another question for each order that waits: would it
ship once those deliveries are received at the dock?
"""

import datetime

from .buyplan import _lead_p90


def _day(v):
    if isinstance(v, datetime.date):
        return v
    return datetime.date.fromisoformat(str(v)[:10])


def wave(orders, bom, lots, ship_day, min_days=21, arrivals=None):
    """orders: [{id, customer, due, late, lines: {product: baskets}}] in any order.
    bom: {product: [(part, units per basket)]}.
    lots: [{lot, item, units, expires, zone}].
    arrivals: [{shipment, supplier, item, units, eta, daysLate}] expected by the shipping day.
    Returns {shipDay, minDays, orders: [...], parts: [...], arrivals: [...]}."""
    ship_day = _day(ship_day)
    cutoff = ship_day + datetime.timedelta(days=min_days)
    stock = {}
    for lt in lots:
        if lt["units"] > 0 and lt.get("expires") and _day(lt["expires"]) > cutoff:
            stock.setdefault(lt["item"], []).append(dict(lt, left=int(lt["units"])))
    for item in stock:
        stock[item].sort(key=lambda x: (_day(x["expires"]), x["lot"]))

    picked_orders, by_part = [], {}
    for o in orders:
        o["late"] = int(_day(o["due"]) < ship_day)
    for o in sorted(orders, key=lambda o: (not o["late"], o["due"], o["id"])):
        need = {}
        for product, baskets in o["lines"].items():
            for part, per in bom.get(product, []):
                need[part] = need.get(part, 0) + int(round(per * baskets))
        short = []
        for part, units in sorted(need.items()):
            have = sum(x["left"] for x in stock.get(part, []))
            if have < units:
                short.append({"item": part, "units": units - have})
        missing_recipe = [p for p in o["lines"] if p not in bom]
        row = {"id": o["id"], "customer": o.get("customer", ""), "due": o["due"], "late": o["late"],
               "baskets": sum(o["lines"].values()), "lines": [{"product": p, "baskets": b} for p, b in sorted(o["lines"].items())],
               "complete": not short and not missing_recipe, "short": short, "picks": []}
        if row["complete"]:
            for part, units in sorted(need.items()):
                rest = units
                for x in stock.get(part, []):
                    if rest == 0:
                        break
                    take = min(rest, x["left"])
                    if take == 0:
                        continue
                    x["left"] -= take
                    rest -= take
                    pick = {"item": part, "lot": x["lot"], "zone": x.get("zone", ""), "expires": str(x["expires"])[:10], "take": take}
                    row["picks"].append(pick)
                    p = by_part.setdefault(part, {"item": part, "units": 0, "lots": {}})
                    p["units"] += take
                    lot = p["lots"].setdefault(x["lot"], {"lot": x["lot"], "zone": x.get("zone", ""),
                                                          "expires": str(x["expires"])[:10], "take": 0})
                    lot["take"] += take
        picked_orders.append(row)

    parts = [{"item": p["item"], "units": p["units"],
              "lots": sorted(p["lots"].values(), key=lambda x: (x["expires"], x["lot"]))}
             for p in sorted(by_part.values(), key=lambda p: p["item"])]
    # Waiting orders, in the same order: which ones the expected deliveries would cover.
    pool = {}
    for a in arrivals or []:
        pool[a["item"]] = pool.get(a["item"], 0) + int(a["units"])
    used = set()
    for row in picked_orders:
        if row["complete"] or not row["short"]:
            row["onArrival"] = False
            continue
        ok = all(pool.get(s["item"], 0) >= s["units"] for s in row["short"])
        row["onArrival"] = ok
        if ok:
            for s in row["short"]:
                pool[s["item"]] -= s["units"]
                used.add(s["item"])
    waiting = {s["item"] for r in picked_orders for s in r["short"]}
    arr = [dict(a) for a in (arrivals or []) if a["item"] in waiting]
    arr.sort(key=lambda a: (str(a.get("eta") or ""), a["shipment"]))
    return {"shipDay": ship_day.isoformat(), "minDays": min_days, "orders": picked_orders, "parts": parts, "arrivals": arr}


def shortages(w, lead_times, unit_cost):
    """One row per part the waiting orders miss, the part that holds most orders first.

    The delivery to call about is the one longest past its committed day among those that carry
    the part and are expected by the shipping day. The purchase is the supplier that delivers the
    part soonest in 9 of 10 past orders, ordered on the shipping day."""
    ship = _day(w["shipDay"])
    out = []
    for item in {s["item"] for o in w["orders"] for s in o["short"]}:
        waiting = [o for o in w["orders"] if any(s["item"] == item for s in o["short"])]
        units = sum(s["units"] for o in waiting for s in o["short"] if s["item"] == item)
        coming = sorted((a for a in w["arrivals"] if a["item"] == item),
                        key=lambda a: (str(a.get("committed") or "9"), a["shipment"]))
        row = {"item": item, "shipDay": w["shipDay"], "units": units, "orders": len(waiting),
               "baskets": sum(o["baskets"] for o in waiting), "deliveries": len({a["shipment"] for a in coming}),
               "chance": next((e["chance"] for e in w.get("enough", []) if e["item"] == item), 0.0) if coming else 0.0}
        if coming:
            a = coming[0]
            late = (ship - _day(a["committed"])).days if a.get("committed") else 0
            row["call"] = {"shipment": a["shipment"], "supplier": a["supplier"], "units": int(a["units"]),
                           "daysLate": max(0, late), "chance": a.get("chance")}
        leads = []
        for key, pool in lead_times.items():
            supplier, part = key.split("|")
            if part == item and pool:
                leads.append((_lead_p90(pool), supplier))
        if leads:
            days, supplier = min(leads)
            row["buy"] = {"supplier": supplier, "arrives": (ship + datetime.timedelta(days=days)).isoformat(),
                          "cost": round(units * unit_cost.get(item, 0.0), 2)}
        out.append(row)
    return sorted(out, key=lambda r: (-r["orders"], r["item"]))


def next_work_day(as_of):
    """The day after as_of, skipping Saturday and Sunday."""
    d = _day(as_of) + datetime.timedelta(days=1)
    while d.weekday() >= 5:
        d += datetime.timedelta(days=1)
    return d
