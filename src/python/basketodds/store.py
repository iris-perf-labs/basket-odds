"""Runs the odds engine on the SCO data and writes the results to the
BasketOdds_Data tables. execute(sql, *params) runs one statement; inside IRIS
it is iris.sql.exec."""

import datetime
import json
import time

from .odds import expedite_options, simulate
from .source import build_snapshot

HOROLOG_ZERO = datetime.date(1840, 12, 31).toordinal()


def to_horolog(ordinal):
    return None if ordinal is None else ordinal - HOROLOG_ZERO


def from_horolog(h):
    return int(h) + HOROLOG_ZERO


def run_and_store(execute, run_id, as_of_h, horizon_h, runs, option_runs, seed, top=5, rule="EDD", mrsl_days=21):
    started = time.time()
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

    plan = result["plan"]
    return json.dumps({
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
