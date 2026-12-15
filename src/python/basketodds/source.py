"""Builds the engine snapshot from the SCO tables (SC_Data.*).

query(sql, *params) runs one SQL statement and returns rows as tuples. Inside
IRIS it wraps iris.sql; in tests it can be anything that answers the same SQL.
Everything the engine draws from comes from here, so this file is the list of
data the odds depend on. GROUP BY keys go through %EXACT: IRIS groups strings
in upper case by default, and the uids here are lower case.
"""

import datetime
from collections import defaultdict

from .decisions import apply_decisions
from .travel import delays, supplier_travel


HOROLOG_ZERO = datetime.date(1840, 12, 31).toordinal()


def day(value):
    """Day number from an SCO date or timestamp ('2026-12-11' or '2026-12-11 09:00:00')."""
    if value is None or value == "":
        return None
    if isinstance(value, datetime.datetime):
        return value.date().toordinal()
    if isinstance(value, datetime.date):
        return value.toordinal()
    text = str(value).strip()
    if text.isdigit():
        # A %Date column of our own tables comes as its $horolog day number.
        return int(text) + HOROLOG_ZERO
    return datetime.date.fromisoformat(text[:10]).toordinal()


OPEN_SALES = ("OPEN", "PARTIALSHIP")
OPEN_PURCHASE = ("OPEN", "PARTIALSHIP")


def build_snapshot(query, as_of, horizon, mrsl_days=21, rule="EDD", with_plan=True, with_decisions=True):
    bom = defaultdict(list)
    for product, part, qty in query(
            "SELECT productId, itemId, quantity FROM SC_Data.BOM WHERE isAlternate IS NULL OR isAlternate = 0"):
        bom[product].append((part, int(qty)))

    # What is received after the business date (the dock on the day Sam works) is in SCO at once,
    # and counts here from the next morning's run: until then it is still a delivery on the way.
    def later(value):
        return day(value) is not None and day(value) > as_of

    lots, fresh = [], {}
    for part, expiry, qty, stored in query(
            "SELECT productId, expirationDate, quantity, storageDate FROM SC_Data.ProductInventory"):
        e = day(expiry)
        if e is None or later(stored):
            continue
        # A new delivery lasts as long as the freshest lot of the part we hold.
        fresh[part] = max(fresh.get(part, 0), e - as_of)
        if qty and qty > 0:
            lots.append((part, e, int(qty)))

    sold = defaultdict(int)
    for line, qty in query("SELECT %EXACT(salesOrderLineId), SUM(quantityShipped) FROM SC_Data.SalesShipmentLine "
                           "GROUP BY %EXACT(salesOrderLineId)"):
        sold[line] = int(qty or 0)
    orders = {}
    for uid, customer, placed, committed, line, product, qty in query(
            "SELECT o.uid, o.customerId, o.orderPlacedDate, o.committedShipDate, l.uid, l.productId, l.quantity "
            "FROM SC_Data.SalesOrder o JOIN SC_Data.SalesOrderLine l ON l.salesOrderId = o.uid "
            "WHERE o.orderStatus IN (?, ?)", *OPEN_SALES):
        rest = int(qty) - sold[line]
        if rest <= 0:
            continue
        o = orders.setdefault(uid, {"id": uid, "customer": customer, "placed": day(placed),
                                    "committed": day(committed), "lines": defaultdict(int)})
        o["lines"][product] += rest
    orders = [dict(o, lines=dict(o["lines"])) for o in orders.values()]

    received = defaultdict(int)
    for line, qty in query("SELECT %EXACT(purchaseOrderLineId), SUM(quantityShipped) FROM SC_Data.SupplyShipmentLine "
                           "GROUP BY %EXACT(purchaseOrderLineId)"):
        received[line] = int(qty or 0)
    travel = supplier_travel(
        [{"supplier": supplier, "shipped": day(shipped), "arrived": day(arrived) if str(status).upper() == "DELIVERED" and not later(arrived) else None}
         for supplier, status, shipped, arrived in query(
             "SELECT supplierId, status, actualShipDate, actualTimeOfArrival FROM SC_Data.SupplyShipment "
             "WHERE status IN (?, ?)", "SHIPPED", "DELIVERED")], as_of)
    # An ETA given on a call to the supplier, or moved by the storm scenario, is news
    # about that shipment: it counts instead of the usual travel time.
    news = {row[0] for row in query("SELECT ref FROM BasketOdds_Data.Action WHERE kind = ? AND status = ? "
                                    "AND arriveBy IS NOT NULL", "chase", "done")} if with_decisions else set()
    news |= {row[0] for row in query("SELECT uid FROM SC_Data.SupplyShipment WHERE status = ? "
                                     "AND BasketOdds_Setup.Scenario_MovedEta(uid) = 1", "SHIPPED")}
    inbound = []
    for uid, supplier, shipped, eta, part, qty in query(
            "SELECT s.uid, s.supplierId, s.actualShipDate, s.estimatedTimeOfArrival, l.productId, l.quantityShipped "
            "FROM SC_Data.SupplyShipment s JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId = s.uid "
            "WHERE s.status = ? OR CAST(s.actualTimeOfArrival AS DATE) > ?", "SHIPPED", as_of - HOROLOG_ZERO):
        inbound.append({"id": "SHIP|%s|%s" % (uid, part), "kind": "transit", "supplier": supplier,
                        "part": part, "qty": int(qty), "base": day(eta), "ref": uid})
        if uid not in news and shipped and eta and travel.get(supplier):
            inbound[-1]["pool"] = delays(travel[supplier], day(shipped), day(eta), as_of)
    for line, supplier, ship, part, qty in query(
            "SELECT l.uid, p.supplierId, p.requestedShipDate, l.productId, l.quantity "
            "FROM SC_Data.PurchaseOrder p JOIN SC_Data.PurchaseOrderLine l ON l.purchaseOrderId = p.uid "
            "WHERE p.orderStatus IN (?, ?) AND (p.orderPlacedDate IS NULL OR CAST(p.orderPlacedDate AS DATE) <= ?)",
            *OPEN_PURCHASE, as_of - HOROLOG_ZERO):
        # An order placed after the business date (a purchase approved here) counts as its approval until then.
        rest = int(qty) - received[line]
        if rest > 0:
            inbound.append({"id": "PO|%s" % line, "kind": "po", "supplier": supplier, "part": part,
                            "qty": rest, "base": day(ship), "ref": line})

    offsets = defaultdict(lambda: {"transit": [], "po": []})
    for supplier, eta, arrived in query(
            "SELECT supplierId, estimatedTimeOfArrival, actualTimeOfArrival FROM SC_Data.SupplyShipment "
            "WHERE status = ?", "DELIVERED"):
        if eta and arrived and not later(arrived):
            offsets[supplier]["transit"].append(day(arrived) - day(eta))
    lead = defaultdict(list)
    for supplier, part, placed, ship, arrived in query(
            "SELECT s.supplierId, l.productId, p.orderPlacedDate, p.requestedShipDate, s.actualTimeOfArrival "
            "FROM SC_Data.SupplyShipment s "
            "JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId = s.uid "
            "JOIN SC_Data.PurchaseOrder p ON p.uid = l.purchaseOrderId "
            "WHERE s.status = ?", "DELIVERED"):
        if later(arrived):
            continue
        if ship and arrived:
            offsets[supplier]["po"].append(day(arrived) - day(ship))
        if placed and arrived:
            lead[(supplier, part)].append(day(arrived) - day(placed))

    # Capacity a supplier has shown for a part: the most units of it ordered from them in
    # one week (Monday to Sunday). SCO has no capacity field; this is what the history proves.
    weekly = defaultdict(float)
    for supplier, part, placed, qty in query(
            "SELECT o.supplierId, l.productId, o.orderPlacedDate, l.quantity "
            "FROM SC_Data.PurchaseOrderLine l JOIN SC_Data.PurchaseOrder o ON o.uid = l.purchaseOrderId"):
        if supplier and part and placed and qty and not later(placed):
            d = day(placed)
            weekly[(supplier, part, d - datetime.date.fromordinal(d).weekday())] += float(qty)
    capacity = defaultdict(int)
    for (supplier, part, _), units in weekly.items():
        capacity[(supplier, part)] = max(capacity[(supplier, part)], int(units))

    handling = []
    for committed, shipped in query(
            "SELECT o.committedShipDate, MIN(sh.actualShipDate) "
            "FROM SC_Data.SalesOrder o "
            "JOIN SC_Data.SalesShipmentLine sl ON sl.salesOrderId = o.uid "
            "JOIN SC_Data.SalesShipment sh ON sh.uid = sl.salesShipmentId "
            "WHERE o.orderStatus = ? GROUP BY o.uid", "CLOSED"):
        if committed and shipped:
            handling.append(day(shipped) - day(committed))

    forecast = []
    if with_plan:
        for product, start, days, qty in query(
                "SELECT productId, startDate, timeFrameDays, quantity FROM SC_Data.DemandPlan"):
            if start and days and qty:
                forecast.append({"product": product, "start": day(start), "days": int(days), "qty": int(qty)})

    # Unit cost of each part: what the purchase orders paid on average.
    unit_cost = {}
    for part, value, qty in query("SELECT %EXACT(productId), SUM(value), SUM(quantity) "
                                  "FROM SC_Data.PurchaseOrderLine WHERE NOT (purchaseOrderId %STARTSWITH 'BO-BUY-') "
                                  "GROUP BY %EXACT(productId)"):
        if qty:
            unit_cost[part] = float(value or 0) / float(qty)

    decisions = []
    if with_decisions:
        for uid, kind, status, supplier, part, units, order_by, ref, keep in query(
                "SELECT uid, kind, status, supplierId, partId, units, orderBy, ref, keepUnits "
                "FROM BasketOdds_Data.Action WHERE status = ?", "approved"):
            decisions.append({"uid": uid, "kind": kind, "status": status, "supplier": supplier, "part": part,
                              "units": units or 0, "orderBy": day(order_by), "ref": ref, "keep": keep or 0})

    snapshot = {
        "unit_cost": unit_cost,
        "as_of": as_of,
        "horizon": horizon,
        "mrsl_days": mrsl_days,
        "rule": rule,
        "bom": dict(bom),
        "lots": lots,
        "fresh_life": fresh,
        "orders": orders,
        "inbound": inbound,
        "offsets": {k: v for k, v in offsets.items()},
        "handling": handling,
        "forecast": forecast,
        "lead_times": {"%s|%s" % k: v for k, v in lead.items()},
        "capacity": {"%s|%s" % k: v for k, v in capacity.items()},
    }
    return apply_decisions(snapshot, decisions)
