"""Everything the app's screens read in one answer (GET /board): the newest odds
run, names, suppliers, open purchases, lots, revenue by basket, humidity per
zone and hour, and the SCO issues Basket Odds opened.

Reads only: stored results of the daily run and SCO tables. One request instead
of a dozen, because the IRIS Community edition has few connections to share.
"""

import datetime
import json
from collections import defaultdict

from .odds import _eligible_offsets
from .source import build_snapshot
from .store import from_horolog
from .travel import chance_by, chance_enough
from .wave import next_work_day, shortages, wave

H0 = datetime.date(1840, 12, 31)
# uid of a lot received at the dock: this and its supply shipment line (BasketOdds.SCO.Receipt).
RECEIVED = "BO-RCV-"


def _d(v):
    """IRIS date (int), timestamp or text -> 'YYYY-MM-DD' or 'YYYY-MM-DD HH:MM:SS'."""
    if v is None or v == "":
        return None
    if isinstance(v, int):
        return (H0 + datetime.timedelta(days=v)).isoformat()
    return str(v)[:19].replace("T", " ")


def _f(v):
    return float(v or 0)


def board(query, as_of_h):
    as_of = _d(as_of_h)
    run_row = query("SELECT ID, runs, seed, allocationRule, mrslDays, startedAt, seconds, openOrders, alreadyLate, "
                    "ordersOnTimeMean, ordersOnTimeP10, ordersOnTimeP90, planBaskets, planOnTimeMean, planLateMean, "
                    "planNeverMean, buyCheck FROM BasketOdds_Data.OddsRun WHERE seconds IS NOT NULL ORDER BY ID DESC")
    if not run_row:
        raise LookupError("no finished odds run yet")
    (run, runs, seed, rule, mrsl, started, seconds, open_orders, late, on_time, p10, p90,
     plan_b, plan_on, plan_late, plan_never, buy_check) = run_row[0]
    out = {
        "asOf": as_of,
        "run": {"id": run, "runs": runs, "seed": seed, "rule": rule, "mrslDays": mrsl,
                "startedAt": _d(started), "seconds": _f(seconds)},
        "summary": {"openOrders": open_orders, "alreadyLate": late, "ordersOnTime": round(_f(on_time), 1),
                    "p10": p10, "p90": p90, "planBaskets": plan_b, "planOnTime": round(_f(plan_on), 1),
                    "planLate": round(_f(plan_late), 1), "planNever": round(_f(plan_never), 1),
                    "buyCheck": json.loads(buy_check) if buy_check else None},
    }

    names = {u: n for u, n in query("SELECT uid, name FROM SC_Data.Product")}
    products = sorted({p for (p,) in query("SELECT DISTINCT productId FROM SC_Data.BOM")})
    out["products"] = [{"id": p, "name": names.get(p, p)} for p in products]
    cats = {u: c or "" for u, c in query("SELECT uid, %EXACT(productCategory) FROM SC_Data.Product")}
    out["parts"] = [{"id": p, "name": names.get(p, p), "category": cats.get(p, "")}
                    for (p,) in query("SELECT DISTINCT itemId FROM SC_Data.BOM ORDER BY itemId")]
    sup_names = {u: n for u, n in query("SELECT uid, name FROM SC_Data.Supplier")}
    sup_contact = {u: {"contact": c or "", "phone": ph or ""} for u, c, ph in query("SELECT uid, primaryContact, primaryPhone FROM SC_Data.Supplier")}

    out["orders"] = [
        {"id": o, "customer": c or "", "due": _d(due), "baskets": b, "late": int(bool(lt)), "pParts": _f(pp),
         "p": _f(p), "p50": _d(s50), "p90": _d(s90), "part": bp or "", "pBlocked": _f(pb)}
        for o, c, due, b, lt, pp, p, s50, s90, bp, pb in query(
            "SELECT o.orderUid, c.name, o.committedShip, o.baskets, o.alreadyLate, o.pParts, o.pOnTime, o.shipP50, "
            "o.shipP90, o.blockingPart, o.pBlocked FROM BasketOdds_Data.OrderOdds o "
            "LEFT JOIN SC_Data.Customer c ON c.uid = o.customerId WHERE o.oddsRun = ? ORDER BY o.committedShip, o.orderUid", run)]
    out["plan"] = [
        {"product": pr, "week": _d(wk), "planned": pl, "onTime": round(_f(on), 1), "p10": a, "p90": b,
         "late": round(_f(lt), 1), "never": round(_f(nv), 1), "short": sp or ""}
        for pr, wk, pl, on, a, b, lt, nv, sp in query(
            "SELECT productId, weekStart, planned, onTimeMean, onTimeP10, onTimeP90, lateMean, neverMean, shortPart "
            "FROM BasketOdds_Data.PlanOdds WHERE oddsRun = ? ORDER BY weekStart, productId", run)]
    impact = {s: (_f(lb), _f(lo)) for s, lb, lo in query(
        "SELECT supplierId, lateBaskets, lateOrders FROM BasketOdds_Data.SupplierImpact WHERE oddsRun = ?", run)}

    # Suppliers: delivered shipments on or before the committed and the requested day.
    sup = {}
    for uid, name in sup_names.items():
        sup[uid] = {"id": uid, "name": name, **sup_contact.get(uid, {}), "delivered": 0, "onTimeCommitted": 0, "onTimeRequested": 0,
                    "daysLate": [], "inTransit": 0, "weeks": defaultdict(lambda: [0, 0]),
                    "lateBaskets": impact.get(uid, (0.0, 0.0))[0], "lateOrders": impact.get(uid, (0.0, 0.0))[1]}
    for s, act, com, req, status in query(
            "SELECT supplierId, CAST(actualTimeOfArrival AS DATE), CAST(committedTimeOfArrival AS DATE), "
            "CAST(requestedTimeOfArrival AS DATE), status FROM SC_Data.SupplyShipment"):
        r = sup.get(s)
        if not r:
            continue
        act, com, req = _d(act), _d(com), _d(req)
        if act and act <= as_of:
            r["delivered"] += 1
            ok = bool(com) and act <= com
            r["onTimeCommitted"] += ok
            r["onTimeRequested"] += bool(req) and act <= req
            if com and not ok:
                r["daysLate"].append((datetime.date.fromisoformat(act) - datetime.date.fromisoformat(com)).days)
            wk = datetime.date.fromisoformat(act)
            wk = (wk - datetime.timedelta(days=wk.weekday())).isoformat()
            r["weeks"][wk][0] += 1
            r["weeks"][wk][1] += ok
        elif act or status != "Delivered":  # received after the data's day: still on the way in these numbers
            r["inTransit"] += 1
    for r in sup.values():
        dl = sorted(r.pop("daysLate"))
        r["medianDaysLate"] = dl[len(dl) // 2] if dl else 0
        r["weeks"] = [{"week": k, "delivered": v[0], "onTime": v[1]} for k, v in sorted(r["weeks"].items())]
    out["suppliers"] = sorted(sup.values(), key=lambda r: r["id"])

    # Purchase lines bought and not received yet: not shipped, or on a truck. An order whose
    # lines have all shipped (FullShip) is still on its way until its trucks arrive.
    shipped = defaultdict(lambda: [0.0, None, None, 0.0])
    for line, qty, status, eta, arrived in query(
            "SELECT l.purchaseOrderLineId, l.quantityShipped, s.status, CAST(s.estimatedTimeOfArrival AS DATE), "
            "CAST(s.actualTimeOfArrival AS DATE) FROM SC_Data.SupplyShipmentLine l "
            "JOIN SC_Data.SupplyShipment s ON s.uid = l.supplyShipmentId"):
        x = shipped[line]
        here = _d(arrived) if _d(arrived) and _d(arrived) <= as_of else None
        x[0] += _f(qty)
        x[1] = status if here or not _d(arrived) else "Shipped"
        x[3] += _f(qty) if here else 0
        x[2] = here or _d(eta)
    po = []
    for uid, poid, sid, pid, qty, val, req, com, st, placed in query(
            "SELECT l.uid, o.uid, o.supplierId, l.productId, l.quantity, l.value, CAST(l.requestedDeliveryDate AS DATE), "
            "CAST(o.committedDeliveryDate AS DATE), o.orderStatus, CAST(o.orderPlacedDate AS DATE) "
            "FROM SC_Data.PurchaseOrderLine l JOIN SC_Data.PurchaseOrder o ON o.uid = l.purchaseOrderId "
            "WHERE o.orderStatus IN ('Open', 'PartialShip', 'FullShip') ORDER BY l.uid"):
        s = shipped.get(uid, [0.0, None, None, 0.0])
        # Placed after the data's day: it counts as the approval until the next morning's run.
        if s[3] >= _f(qty) or (_d(placed) and _d(placed) > as_of):
            continue
        po.append({"line": uid, "po": poid, "supplier": sid, "item": pid, "units": _f(qty), "value": _f(val),
                   "placed": _d(placed), "requested": _d(req), "committed": _d(com), "poStatus": st,
                   "shippedUnits": s[0], "shipmentStatus": s[1], "eta": s[2]})
    out["openPurchases"] = po

    # Deliveries not received yet, with the day the supplier committed to: the
    # list Sam calls suppliers from. daysLate counts from the committed day.
    ship_lines = defaultdict(list)
    for sid, poid, pol, pid, qty, luid in query(
            "SELECT l.supplyShipmentId, l.purchaseOrderId, l.purchaseOrderLineId, l.productId, l.quantityShipped, l.uid "
            "FROM SC_Data.SupplyShipmentLine l ORDER BY l.supplyShipmentId, l.lineNumber"):
        ship_lines[sid].append({"po": poid or "", "line": pol or "", "item": pid, "units": _f(qty), "uid": luid})
    # The newest call logged on each delivery (action kind chase, not undone).
    calls = {}
    for u, ref, by, at, note, new in query(
            "SELECT uid, ref, decidedBy, decidedAt, note, arriveBy FROM BasketOdds_Data.Action "
            "WHERE kind = 'chase' AND status = 'done' ORDER BY ID"):
        calls[ref] = {"uid": u, "by": by or "", "at": _d(at), "note": note or "", "eta": _d(new)}
    # Where each lot sits: our slotting (BasketOdds_Data.LotSlot), default by category until a
    # move is approved. A lot received after the data's day (BasketOdds.SCO.Receipt) is in SCO
    # already, and is listed with its delivery: it joins the stock in the next morning's run.
    out["lots"], new_lots = [], defaultdict(list)
    for u, n, p, q, e, st, v, z, r, stored in query(
            "SELECT i.uid, i.lotNumber, i.productId, i.quantity, i.expirationDate, i.status, i.inventoryValue, "
            "s.zoneCode, s.reason, CAST(i.storageDate AS DATE) FROM SC_Data.ProductInventory i "
            "LEFT JOIN BasketOdds_Data.LotSlot s ON s.lotUid = i.uid "
            "WHERE i.quantity > 0 ORDER BY i.productId, i.expirationDate, i.uid"):
        if _d(stored) and _d(stored) > as_of:
            new_lots[u].append({"lot": u, "lotNumber": n, "item": p, "units": _f(q), "expires": _d(e)})
            continue
        out["lots"].append({"lot": u, "lotNumber": n, "item": p, "units": _f(q), "expires": _d(e), "status": st, "value": _f(v),
                            "zone": z or "", "slot": r or ""})

    # Days a delivery of each part lasts: as its freshest lot, the rule of the simulation.
    last = dict(query("SELECT %EXACT(productId), MAX(CAST(expirationDate AS DATE)) FROM SC_Data.ProductInventory "
                      "WHERE expirationDate IS NOT NULL AND (storageDate IS NULL OR CAST(storageDate AS DATE) <= ?) "
                      "GROUP BY %EXACT(productId)", as_of_h))
    for p in out["parts"]:
        p["newLotDays"] = max(0, (datetime.date.fromisoformat(_d(last[p["id"]])[:10]) - datetime.date.fromisoformat(as_of)).days) if p["id"] in last else 0

    inbound = []
    for uid, sid, st, eta, com, req, act, act_at in query(
            "SELECT uid, supplierId, status, CAST(estimatedTimeOfArrival AS DATE), CAST(committedTimeOfArrival AS DATE), "
            "CAST(requestedTimeOfArrival AS DATE), CAST(actualTimeOfArrival AS DATE), actualTimeOfArrival FROM SC_Data.SupplyShipment "
            "ORDER BY committedTimeOfArrival, uid"):
        act = _d(act)
        if act and act <= as_of:
            continue
        com, req, eta = _d(com), _d(req), _d(eta)
        late = (datetime.date.fromisoformat(as_of) - datetime.date.fromisoformat(com)).days if com and com < as_of else 0
        inbound.append({"shipment": uid, "supplier": sid, "status": st or "", "eta": eta, "committed": com,
                        "requested": req, "daysLate": late, "lines": ship_lines.get(uid, []),
                        "lastCall": calls.get(uid), "received": str(act_at)[:16] if act else "",
                        "newLots": [lot for l in ship_lines.get(uid, []) for lot in new_lots.get(RECEIVED + l["uid"], [])]})
    out["inbound"] = inbound

    # What each open order still has to ship (baskets by product), and the pick
    # list for the next shipping day: late orders first, then those due that day.
    shipped = defaultdict(int)
    for line, qty in query("SELECT %EXACT(salesOrderLineId), SUM(quantityShipped) FROM SC_Data.SalesShipmentLine "
                           "GROUP BY %EXACT(salesOrderLineId)"):
        shipped[line] = int(_f(qty))
    open_ids = {o["id"] for o in out["orders"]}
    lines = defaultdict(lambda: defaultdict(int))
    for so, line, pid, qty in query("SELECT salesOrderId, uid, productId, quantity FROM SC_Data.SalesOrderLine"):
        rest = int(_f(qty)) - shipped[line]
        if so in open_ids and rest > 0:
            lines[so][pid] += rest
    for o in out["orders"]:
        o["lines"] = [{"product": p, "baskets": b} for p, b in sorted(lines[o["id"]].items())]
    bom = defaultdict(list)
    for pid, item, qty in query("SELECT productId, itemId, quantity FROM SC_Data.BOM "
                                "WHERE isAlternate IS NULL OR isAlternate = 0 ORDER BY productId, itemId"):
        bom[pid].append((item, _f(qty)))
    ship_day = next_work_day(as_of)
    todo = [{"id": o["id"], "customer": o["customer"], "due": o["due"], "late": o["late"],
             "lines": dict(lines[o["id"]])}
            for o in out["orders"] if lines[o["id"]] and o["due"] and o["due"] <= ship_day.isoformat()]
    # Orders due on the shipping day or before (late by then, weekend included) ship first.
    expected = [{"shipment": x["shipment"], "supplier": x["supplier"], "item": l["item"], "units": l["units"],
                 "eta": x["eta"] or x["committed"], "committed": x["committed"], "daysLate": x["daysLate"]}
                for x in out["inbound"] for l in x["lines"]
                if (x["eta"] or x["committed"]) and (x["eta"] or x["committed"]) <= ship_day.isoformat()]
    out["wave"] = wave(todo, dict(bom), [{"lot": x["lot"], "item": x["item"], "units": x["units"],
                                          "expires": x["expires"], "zone": x["zone"]} for x in out["lots"]], ship_day,
                       arrivals=expected)
    _arrival_chances(query, as_of_h, ship_day, out["wave"])

    # Revenue by basket: shipped and still open, with the part at risk. An order shipped in
    # part counts on both sides: the baskets that left, and the ones that did not.
    p_on = {o: (lt, p) for o, lt, p in query(
        "SELECT orderUid, alreadyLate, pOnTime FROM BasketOdds_Data.OrderOdds WHERE oddsRun = ?", run)}
    rev = defaultdict(lambda: {"closed": 0.0, "open": 0.0, "atRisk": 0.0, "openUnits": 0})
    for so, line, pid, qty, val in query(
            "SELECT o.uid, l.uid, l.productId, l.quantity, l.value FROM SC_Data.SalesOrderLine l "
            "JOIN SC_Data.SalesOrder o ON o.uid = l.salesOrderId "
            "WHERE UPPER(o.orderStatus) <> 'CANCELLED'"):  # a promise cancelled in the app is not revenue
        r = rev[pid]
        v = _f(val)
        if so in p_on:
            lt, p = p_on[so]
            q = int(_f(qty))
            rest = max(0, q - shipped[line])
            r["closed"] += v * (q - rest) / q if q else 0
            v = v * rest / q if q else 0
            r["open"] += v
            r["openUnits"] += rest
            r["atRisk"] += v if lt else v * (1 - _f(p))
        else:
            r["closed"] += v
    out["revenue"] = [{"product": k, **{x: round(y, 2) if isinstance(y, float) else y for x, y in v.items()}}
                      for k, v in sorted(rev.items())]

    # Humidity per zone and hour, 7 days from today, with the limits and the spells to act on.
    out["zones"] = [{"code": c, "name": n, "description": de, "setpoint": _f(sp), "leak": _f(lk)}
                    for c, n, de, sp, lk in query("SELECT code, name, description, setpoint, leak "
                                                  "FROM BasketOdds_Data.Zone ORDER BY code")]
    out["limits"] = [{"category": c, "warnAbove": _f(w), "criticalAbove": _f(cr), "note": n}
                     for c, w, cr, n in query("SELECT category, warnAbove, criticalAbove, note "
                                              "FROM BasketOdds_Data.HumidityLimit ORDER BY category")]
    end = (datetime.date.fromisoformat(as_of) + datetime.timedelta(days=7)).isoformat()
    hours = defaultdict(dict)
    for z, h, rh, out_rh in query(
            "SELECT zoneCode, readingHour, relativeHumidity, outdoorHumidity FROM BasketOdds_Data.ZoneHumidity "
            "WHERE readingHour >= ? AND readingHour < ? ORDER BY readingHour, zoneCode", as_of, end):
        hh = _d(h)[:13]
        hours[hh][z] = round(_f(rh), 1)
        hours[hh]["outdoor"] = round(_f(out_rh), 1)
    out["humidityHours"] = [{"hour": k, **v} for k, v in sorted(hours.items())]
    out["spells"] = [
        {"uid": u, "zoneCode": z, "startHour": _d(s), "endHour": _d(e), "hours": h, "peakHumidity": pk,
         "peakHour": _d(ph), "riskLevel": rl, "limitCategory": lc, "warnAbove": w, "criticalAbove": cr,
         "lots": lo, "units": un, "categories": ca, "action": ac, "owner": ow, "verification": ve}
        for u, z, s, e, h, pk, ph, rl, lc, w, cr, lo, un, ca, ac, ow, ve in query(
            "SELECT uid, zoneCode, startHour, endHour, hours, peakHumidity, peakHour, riskLevel, limitCategory, "
            "warnAbove, criticalAbove, lots, units, categories, action, owner, verification "
            "FROM BasketOdds_Data.HumiditySpell WHERE assessedAsOf = ? ORDER BY startHour, zoneCode", as_of_h)]
    # The lots behind each spell, so whoever moves them knows which ones: the same
    # rule that counted them (Humidity.Assess), lot by lot.
    for sp in out["spells"]:
        sp["exposedLots"] = [
            {"lot": u, "lotNumber": n, "item": it, "units": _f(q), "expires": _d(e)[:10], "category": c, "slot": r or ""}
            for u, n, it, q, e, c, r in query(
                "SELECT i.uid, i.lotNumber, i.productId, i.quantity, i.expirationDate, %EXACT(p.productCategory), s.reason "
                "FROM BasketOdds_Data.LotSlot s JOIN SC_Data.ProductInventory i ON i.uid = s.lotUid "
                "JOIN SC_Data.Product p ON p.uid = i.productId "
                "JOIN BasketOdds_Data.HumidityLimit l ON l.category = p.productCategory "
                "WHERE s.zoneCode = ? AND i.quantity > 0 AND CAST(i.expirationDate AS DATE) >= CAST(? AS DATE) AND l.warnAbove < ? "
                "ORDER BY i.quantity DESC, i.lotNumber", sp["zoneCode"], as_of, sp["peakHumidity"])]
        # What SCO's own issue analysis concluded for this spell (the decision tree in
        # BasketOdds.SCO.AnalysisProcess), so the screen shows SCO's answer next to ours.
        sp["scoAnalysis"] = next(({"recommendation": r or "", "path": pa or "", "status": st or ""}
                                  for r, pa, st in query(
            "SELECT TOP 1 a.recommendation, a.supportingData, a.status FROM SC_Core_Data_Internal.IssueAnalysis a "
            "JOIN SC_Data.Issue i ON i.ID = a.issueId WHERE i.uid = ? AND a.status IN ('completed', 'workflow') ORDER BY a.ID DESC", sp["uid"])), None)

    out["issues"] = [{"uid": u, "category": c, "status": s, "severity": sv, "description": de,
                      "created": _d(t), "object": o}
                     for u, c, s, sv, de, t, o in query(
                         "SELECT uid, issueCategory, status, severity, description, recordCreatedTime, impactedObjectId "
                         "FROM SC_Data.Issue WHERE triggerObjectId %STARTSWITH 'BasketOdds.' ORDER BY recordCreatedTime, uid")]
    return out


def _arrival_chances(query, as_of_h, ship_day, w):
    """Adds to the pick list how likely each delivery the waiting orders need is to be at the
    dock by the shipping day, from the same arrival times the simulation draws, and how
    likely they are, together, to bring enough of each missing part."""
    w["enough"] = []
    if not w["arrivals"]:
        return
    as_of = from_horolog(as_of_h)
    snap = build_snapshot(query, as_of, ship_day.toordinal(), with_plan=False)
    p = {}
    for item in snap["inbound"]:
        if item["kind"] == "transit":
            p[item["ref"]] = chance_by(_eligible_offsets(item, snap["offsets"], as_of)[0], item["base"], ship_day.toordinal())
    for a in w["arrivals"]:
        a["chance"] = None if p.get(a["shipment"]) is None else round(p[a["shipment"]], 3)
    need = defaultdict(int)
    for o in w["orders"]:
        for s in o["short"]:
            need[s["item"]] += int(s["units"])
    w["enough"] = [{"item": i, "units": n, "chance": round(chance_enough(
        [(int(a["units"]), a["chance"], a["shipment"]) for a in w["arrivals"] if a["item"] == i and a["chance"] is not None], n), 4)}
        for i, n in sorted(need.items())]


def shortages_json(query, as_of_h):
    """The parts store orders wait for on the next shipping day, with what can be done about
    each: the delivery to call about first and the quickest purchase. Kept per run by
    BasketOdds.Engine.Shortage, which raises one SCO issue for each."""
    out = board(query, as_of_h)
    snap = build_snapshot(query, from_horolog(as_of_h), from_horolog(as_of_h) + 60, with_plan=False)
    return json.dumps(shortages(out["wave"], snap["lead_times"], snap["unit_cost"]), separators=(",", ":"))


def board_json(query, as_of_h, offers=None):
    out = board(query, as_of_h)
    # Options of the open SCO issue analyses, by issue (BasketOdds.SCO.Choice.Offers).
    out["offers"] = offers or {}
    return json.dumps(out, separators=(",", ":"))
