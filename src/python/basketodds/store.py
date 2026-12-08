"""Runs the odds engine on the SCO data and writes the results to the
BasketOdds_Data tables. execute(sql, *params) runs one statement; inside IRIS
it is iris.sql.exec."""

import datetime
import json
import time

from .buyplan import buy_plan
from .odds import expedite_options, simulate
from .shelf import shelf_loss
from .buyplan import iso
from .source import build_snapshot

HOROLOG_ZERO = datetime.date(1840, 12, 31).toordinal()


def to_horolog(ordinal):
    return None if ordinal is None else ordinal - HOROLOG_ZERO


def from_horolog(h):
    return int(h) + HOROLOG_ZERO


def null_safe(execute):
    """iris.sql.exec stores a Python None as a reference to a Python object
    ("18@%SYS.Python"), not as NULL. This writes NULL in the SQL for every
    None parameter and passes the others as usual."""
    def run(sql, *params):
        if all(p is not None for p in params):
            return execute(sql, *params)
        parts = sql.split("?")
        if len(parts) != len(params) + 1:
            raise ValueError("parameters do not match the placeholders")
        text, kept = [parts[0]], []
        for value, rest in zip(params, parts[1:]):
            text.append("NULL" if value is None else "?")
            text.append(rest)
            if value is not None:
                kept.append(value)
        return execute("".join(text), *kept)
    return run


def run_and_store(execute, run_id, as_of_h, horizon_h, runs, option_runs, seed, top=5, rule="EDD", mrsl_days=21):
    started = time.time()
    execute = null_safe(execute)
    as_of, horizon = from_horolog(as_of_h), from_horolog(horizon_h)
    query = lambda sql, *p: list(execute(sql, *p))  # noqa: E731
    snap = build_snapshot(query, as_of, horizon, mrsl_days=mrsl_days, rule=rule)

    result = simulate(snap, runs=runs, seed=seed)
    base, options = expedite_options(snap, runs=option_runs, seed=seed, top=top)

    for o in result["orders"]:
        execute("INSERT INTO BasketOdds_Data.OrderOdds (oddsRun, orderUid, customerId, committedShip, baskets, "
                "alreadyLate, pParts, pOnTime, shipP50, shipP90, blockingPart, pBlocked) "
                "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                run_id, o["id"], o["customer"], to_horolog(o["committed"]), o["baskets"], int(o["alreadyLate"]),
                round(o["pParts"], 3), round(o["pOnTime"], 3),
                to_horolog(min(o["shipP50"], horizon + 1)), to_horolog(min(o["shipP90"], horizon + 1)),
                o["blockingPart"], round(o["pBlocked"], 3))
    for w in result["plan"]:
        execute("INSERT INTO BasketOdds_Data.PlanOdds (oddsRun, productId, weekStart, planned, onTimeMean, "
                "onTimeP10, onTimeP90, lateMean, neverMean, shortPart) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                run_id, w["product"], to_horolog(w["week"]), w["planned"], round(w["onTimeMean"], 1),
                w["onTimeP10"], w["onTimeP90"], round(w["lateMean"], 1), round(w["neverMean"], 1), w["shortPart"])
    suppliers = set(result["lateBasketsBySupplier"]) | set(result["lateOrdersBySupplier"])
    for s in sorted(suppliers):
        execute("INSERT INTO BasketOdds_Data.SupplierImpact (oddsRun, supplierId, lateBaskets, lateOrders) "
                "VALUES (?, ?, ?, ?)", run_id, s, round(result["lateBasketsBySupplier"].get(s, 0), 1),
                round(result["lateOrdersBySupplier"].get(s, 0), 1))
    inbound = {i["id"]: i for i in snap["inbound"]}
    for rank, x in enumerate(options, 1):
        item = inbound[x["inbound"]]
        execute("INSERT INTO BasketOdds_Data.ExpediteOption (oddsRun, deliveryKind, deliveryRef, supplierId, "
                "partId, units, plannedDay, lateBasketsCaused, ordersBefore, ordersAfter, basketsBefore, "
                "basketsAfter, gainOrders, gainBaskets, rank) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                run_id, x["kind"], item["ref"], x["supplier"], x["part"], x["qty"], to_horolog(item["base"]),
                round(x["lateBasketsCaused"], 1), round(x["ordersBefore"], 1), round(x["ordersAfter"], 1),
                round(x["basketsBefore"], 1), round(x["basketsAfter"], 1), round(x["gainOrders"], 1),
                round(x["gainBaskets"], 1), rank)

    shelf = shelf_loss(snap, result["wasteByPart"], mrsl_days)
    for r in shelf:
        execute("INSERT INTO BasketOdds_Data.ShelfLoss (oddsRun, partId, unitCost, expiredLots, expiredUnits, "
                "expiredValue, under21Lots, under21Units, under21Value, usableUnits, projectedExpiredUnits, "
                "projectedExpiredValue, strandedUnits) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                run_id, r["part"], r["unitCost"], r["expiredLots"], r["expiredUnits"], r["expiredValue"],
                r["under21Lots"], r["under21Units"], r["under21Value"], r["usableUnits"],
                r["projectedExpiredUnits"], r["projectedExpiredValue"], r["strandedUnits"])

    # Purchase order lines not shipped yet that mostly expire unused: a
    # candidate to reduce or cancel (at least half the units, on average).
    cuts = 0
    for inbound_id, expired in sorted(result["expiredByInbound"].items(), key=lambda kv: -kv[1]):
        item = inbound[inbound_id]
        if item["kind"] != "po" or expired < item["qty"] / 2:
            continue
        cost = snap["unit_cost"].get(item["part"], 0.0)
        execute("INSERT INTO BasketOdds_Data.PurchaseCut (oddsRun, orderLineRef, supplierId, partId, units, "
                "plannedDay, expiredUnits, expiredValue) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                run_id, item["ref"], item["supplier"], item["part"], item["qty"], to_horolog(item["base"]),
                round(expired, 1), round(expired * cost, 2))
        cuts += 1

    # Buy plan: what to buy, by when and from whom, and what to cut, checked
    # in the full simulation against the same futures as `base`.
    bp = buy_plan(snap, runs=runs, check_runs=option_runs, seed=seed, base=base)
    for part, curve in sorted(bp["curves"].items()):
        for c in curve:
            execute("INSERT INTO BasketOdds_Data.BuyNeed (oddsRun, partId, dueDay, demand, needTypical, needP90) "
                    "VALUES (?, ?, ?, ?, ?, ?)", run_id, part, to_horolog(c["day"]), c["demand"],
                    c["needP50"], c["needP90"])
    line_no = {}
    for b in bp["buys"]:
        line_no[b["part"]] = line_no.get(b["part"], 0) + 1
        others = "; ".join("%s by %s" % (o["supplier"], iso(o["orderBy"])) for o in b["alternatives"])
        execute("INSERT INTO BasketOdds_Data.BuyLine (oddsRun, partId, lineNo, needDay, arriveBy, coversTo, units, "
                "unitsTypical, unitsLate, supplierId, orderBy, leadDaysP90, alternatives, unitCost, value, "
                "expiredUnits, capacityPerWeek, unitsBeyondCapacity) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                run_id, b["part"], line_no[b["part"]], to_horolog(b["needDay"]), to_horolog(b["arriveBy"]),
                to_horolog(b["coversTo"]), b["units"], b["unitsTypical"], b["unitsLate"], b["supplier"],
                to_horolog(b["orderBy"]), b["leadP90"], others[:500], b["unitCost"], b["value"],
                b["expiredMean"], b.get("capacity"), b.get("beyondCapacity", 0))
    for c in bp["cuts"]:
        execute("INSERT INTO BasketOdds_Data.BuyCut (oddsRun, orderLineRef, supplierId, partId, units, plannedDay, "
                "cutUnits, keepUnits, expiredMean, value) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                run_id, c["ref"], c["supplier"], c["part"], c["units"], to_horolog(c["plannedDay"]), c["cut"],
                c["keep"], round(c["expiredMean"], 1), c["value"])

    plan = result["plan"]
    return json.dumps({
        "buyCheck": json.dumps(bp["check"]),
        "buyLines": len(bp["buys"]),
        "buyCuts": len(bp["cuts"]),
        "purchaseCuts": cuts,
        "shelfExpiredValue": round(sum(r["expiredValue"] for r in shelf), 2),
        "shelfUnder21Value": round(sum(r["under21Value"] for r in shelf), 2),
        "shelfProjectedValue": round(sum(r["projectedExpiredValue"] for r in shelf), 2),
        "openOrders": len(result["orders"]),
        "alreadyLate": sum(1 for o in result["orders"] if o["alreadyLate"]),
        "ordersOnTimeMean": round(result["ordersOnTimeMean"], 1),
        "ordersOnTimeP10": result["ordersOnTimeP10"],
        "ordersOnTimeP90": result["ordersOnTimeP90"],
        "planBaskets": sum(w["planned"] for w in plan),
        "planOnTimeMean": round(sum(w["onTimeMean"] for w in plan), 1),
        "planLateMean": round(sum(w["lateMean"] for w in plan), 1),
        "planNeverMean": round(sum(w["neverMean"] for w in plan), 1),
        "options": len(options),
        "seconds": round(time.time() - started, 1),
    })
