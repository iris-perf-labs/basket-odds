"""Order promising: "can I promise N baskets of X to store C by day D?"

Before Basket Odds creates the sales order in SCO, the same simulation answers:
  1. the chance the parts of the new order are ready by its committed day, as
     it is and with the purchases the goal planner suggests for it. That is what
     a promise can control; the chance it also ships that day adds the
     warehouse's own handling delays from past orders, shown beside it;
  2. what it does to the orders already accepted: the order joins the queue by
     its committed day (the same rule as every order), so it can take parts an
     order due later was counting on. Both runs use the same futures and the new
     order draws from its own random stream, so a change in an existing order is
     the effect of the new one, not noise;
  3. whether it can be promised: the new order reaches 90% (with the purchases,
     when it needs them) and no accepted order loses 5 points or more.

Once promised, it is an SCO sales order like any other: every later run and
every later promise counts the parts it takes.
"""

import hashlib
import json

from .goalplan import goal_report
from .odds import simulate

LEVEL = 0.9       # a promise needs this chance, the same line as "at risk"
HURT = 0.05       # an accepted order losing this much chance is harmed
NEW = "NEW-ORDER"


def _new_order(snapshot, customer, product, qty, due):
    return {"id": NEW, "customer": customer, "placed": snapshot["as_of"], "committed": due,
            "lines": {product: qty}, "new": True}


def _harm(base, after):
    """Accepted orders whose chance falls by HURT or more once the new order is in."""
    before = {o["id"]: o for o in base["orders"]}
    out = []
    for o in after["orders"]:
        b = before.get(o["id"])
        if b is None or b["alreadyLate"]:
            continue
        drop = b["pParts"] - o["pParts"]
        if drop >= HURT - 1e-9:
            out.append({"order": o["id"], "customer": o["customer"], "committed": o["committed"],
                        "baskets": o["baskets"], "before": b["pParts"], "after": o["pParts"],
                        "part": o["blockingPart"]})
    out.sort(key=lambda h: h["after"] - h["before"])
    return out


def _new(after):
    return next(o for o in after["orders"] if o["id"] == NEW)


def fingerprint(snapshot):
    """Same text for the same data: what the checks are cached by. Any change in SCO or
    any decision approved here changes it, so a cached answer is never stale."""
    # The database may return rows in another order in another process; the engine sorts
    # what it reads, so the rows are sorted here too.
    def canon(v):
        return sorted(json.dumps(x, sort_keys=True, default=str) for x in v) if isinstance(v, list) else v
    text = json.dumps({k: canon(v) for k, v in snapshot.items()}, sort_keys=True, default=str, separators=(",", ":"))
    return hashlib.sha1(text.encode("utf-8")).hexdigest()


def base_run(snapshot, runs, seed, cache=None):
    """The accepted orders without the new one. It does not depend on the order being
    checked, so every check on the same data shares it."""
    key = "base|%s|%d|%d" % (fingerprint(snapshot), runs, seed)
    if cache is not None:
        hit = cache.get(key)
        if hit:
            return json.loads(hit)
    full = simulate(snapshot, runs=runs, seed=seed, with_plan=False)
    base = {"orders": [{k: o[k] for k in ("id", "alreadyLate", "pParts")} for o in full["orders"]],
            "ordersOnTimeMean": full["ordersOnTimeMean"]}
    if cache is not None:
        cache.set(key, json.dumps(base))
    return base


def promise_check(snapshot, customer, product, qty, due, runs=100, seed=20261211, cache=None):
    """The answer the app shows before "Promise this order"."""
    if due < snapshot["as_of"]:
        raise ValueError("the committed day is in the past")
    base = base_run(snapshot, runs, seed, cache)
    snap = dict(snapshot, orders=list(snapshot["orders"]) + [_new_order(snapshot, customer, product, qty, due)])
    after = simulate(snap, runs=runs, seed=seed, with_plan=False)
    new = _new(after)
    out = {
        "chance": new["pParts"],
        "chanceShips": new["pOnTime"],
        "blockingPart": new["blockingPart"],
        "shipP90": new["shipP90"],
        "harmed": _harm(base, after),
        "ordersOnTimeBefore": base["ordersOnTimeMean"],
        "ordersOnTimeAfter": after["ordersOnTimeMean"] - new["pOnTime"],
        "purchase": None,
    }
    if new["pParts"] < LEVEL:
        # What to buy so the baskets can be built by the day (goal planner), then
        # the new order and the accepted ones again with those purchases on the way.
        plan = goal_report(snapshot, product, qty, due, runs=runs, seed=seed, quick=True).get("purchase")
        if plan and plan.get("extra"):
            bought = simulate(snap, runs=runs, seed=seed, with_plan=False, changes={"add": plan["extra"]})
            nb = _new(bought)
            out["purchase"] = {
                "orders": plan["orders"],
                "noOrderInTime": plan["tooLate"],
                "overCapacity": plan.get("overCapacity", []),
                "chance": nb["pParts"],
                "chanceShips": nb["pOnTime"],
                "harmed": _harm(base, bought),
                "ordersOnTimeAfter": bought["ordersOnTimeMean"] - nb["pOnTime"],
            }
    best = out["purchase"] if out["purchase"] and out["purchase"]["chance"] > out["chance"] else None
    chance = best["chance"] if best else out["chance"]
    harmed = best["harmed"] if best else out["harmed"]
    out["withPurchase"] = best is not None
    out["canPromise"] = chance >= LEVEL and not harmed
    out["why"] = ("" if out["canPromise"] else
                  "%d accepted order%s would lose %d points or more" % (len(harmed), "" if len(harmed) == 1 else "s",
                                                                        round(HURT * 100)) if harmed else
                  "the new order reaches %d%%, under %d%%" % (round(chance * 100), round(LEVEL * 100)))
    return out


def promise_json(query, as_of, horizon, customer, product, qty, due, runs=100, seed=20261211, cache=None):
    """The promise check as JSON text for the REST API (dates as YYYY-MM-DD).

    cache (get/set of text by key): the answer for the same data and the same order is
    kept, so promising right after the check does not run it again."""
    from .goalplan import _iso, _purchase_json
    from .source import build_snapshot
    snap = build_snapshot(query, as_of, horizon, with_plan=False)
    if product not in snap["bom"]:
        raise ValueError("unknown product")
    # The store does not change the odds (the queue goes by committed day), so one answer
    # serves every store: the app checks first and picks the store when promising.
    key = "check|%s|%s|%d|%d|%d|%d" % (fingerprint(snap), product, qty, due, runs, seed)
    if cache is not None:
        hit = cache.get(key)
        if hit:
            return json.dumps(dict(json.loads(hit), customer=customer))
    r = promise_check(snap, customer, product, qty, due, runs=runs, seed=seed, cache=cache)

    def harmed(rows):
        return [{"order": h["order"], "customer": h["customer"], "committed": _iso(h["committed"]),
                 "baskets": h["baskets"], "chanceBefore": round(h["before"], 3), "chanceAfter": round(h["after"], 3),
                 "part": h["part"]} for h in rows]

    p = r["purchase"]
    buy = None
    if p:
        buy = _purchase_json({"pReach": p["chance"], "max90": None, "orders": p["orders"],
                              "tooLate": p["noOrderInTime"], "overCapacity": p["overCapacity"]}, query, due)
        buy.pop("mostWith90", None)
        buy.update({"chance": round(p["chance"], 3), "chanceShips": round(p["chanceShips"], 3),
                    "harmed": harmed(p["harmed"]), "ordersOnTimeAfter": round(p["ordersOnTimeAfter"], 1)})
    out = json.dumps({
        "customer": customer, "product": product, "baskets": qty, "by": _iso(due), "asOf": _iso(as_of),
        "chance": round(r["chance"], 3), "chanceShips": round(r["chanceShips"], 3),
        "blockingPart": r["blockingPart"], "shipP90": _iso(r["shipP90"]),
        "harmed": harmed(r["harmed"]),
        "ordersOnTimeBefore": round(r["ordersOnTimeBefore"], 1), "ordersOnTimeAfter": round(r["ordersOnTimeAfter"], 1),
        "withPurchase": buy, "needsPurchase": r["withPurchase"],
        "canPromise": r["canPromise"], "why": r["why"],
        "rule": "The new order joins the queue by its committed day, like every store order. It can be promised when its "
                "parts are ready by that day in %d of 10 futures (with the purchases, when it needs them) and no accepted "
                "order loses %d points or more." % (round(LEVEL * 10), round(HURT * 100)),
        "runs": runs, "seed": seed,
    })
    if cache is not None:
        cache.set(key, out)
    return out


def recheck(snapshot, uid, runs=100, seed=20261211):
    """The daily check of a promised order: the same check as when it was promised,
    with the order taken out and put back, so the answer also says what to buy now.
    None when the order no longer has baskets to ship (SCO shows it shipped)."""
    mine = next((o for o in snapshot["orders"] if o["id"] == uid), None)
    if mine is None:
        return None
    rest = dict(snapshot, orders=[o for o in snapshot["orders"] if o["id"] != uid])
    product = max(mine["lines"], key=mine["lines"].get)
    due = max(mine["committed"], snapshot["as_of"])
    return promise_check(rest, mine.get("customer"), product, sum(mine["lines"].values()), due, runs=runs, seed=seed)


def recheck_json(query, as_of, horizon, uid, runs=100, seed=20261211):
    from .goalplan import _iso
    from .source import build_snapshot
    snap = build_snapshot(query, as_of, horizon, with_plan=False)
    r = recheck(snap, uid, runs=runs, seed=seed)
    if r is None:
        return json.dumps({"open": False})
    p = r["purchase"]
    return json.dumps({
        "open": True, "chance": round(r["chance"], 3), "chanceShips": round(r["chanceShips"], 3),
        "blockingPart": r["blockingPart"],
        "purchase": None if not p else {
            "chance": round(p["chance"], 3),
            "orders": [{"part": o["part"], "supplier": o["supplier"], "units": o["units"], "orderBy": _iso(o["orderBy"]),
                        "orderOn": _iso(o["orderOn"])} for o in p["orders"]],
            "noOrderInTime": p["noOrderInTime"]},
    })
