"""Basket Odds engine: the chance that store orders, and the demand plan still
to come, ship on time with the parts the warehouse has and is waiting for.

What is uncertain, and where each number comes from:

- When each inbound delivery arrives. In-transit shipments: their ship day plus
  the days the same supplier's shipments take to reach the dock (travel.py). An
  ETA the supplier confirmed on a call, or that the storm scenario moved, is
  used instead, plus a delay drawn from the supplier's past (actual day minus ETA).
  Purchase orders not shipped yet: their requested ship date plus a delay drawn
  from the supplier's past (actual delivery day minus requested ship day). A
  delivery that is already overdue only draws delays at least as long as the
  time it is already late.
- How the warehouse ships when the parts are there. Drawn from the past store
  orders: shipped day minus committed ship day. In the contest history this
  does not depend on stock, so it is kept apart from the parts risk.

What is fixed (declared rules, each one a parameter):

- Accepted store orders come first. Among them: earliest committed ship date
  first (EDD), or first placed first (FCFS). An order takes parts only when the
  whole basket can be built (full kit); parts are not held for an order that
  is still missing something.
- The demand plan comes after accepted orders and never takes parts that a
  waiting accepted order still needs. Each week of the plan, minus
  the store orders already placed for that week (forecast consumption), is
  spread over the days of the week and may be served in part (fill rate).
- Lot rotation: FEFO, and a lot only counts if it still has mrsl_days of shelf
  life on the later of the due day and the day it is picked (minimum remaining
  shelf life).
- A new delivery lasts as long as the freshest lot of that part in stock.

Dates are integers (date.toordinal()). Everything here is plain Python, so it
runs and is tested outside IRIS; IRIS only feeds the snapshot and keeps the
results.
"""

import bisect
import random
from collections import defaultdict

from .travel import same_luck

MRSL_DAYS = 21
INF = float("inf")


# ---------------------------------------------------------------------------
# Inputs
# ---------------------------------------------------------------------------

def _eligible_offsets(item, offsets, as_of):
    """Delays a delivery can still have, given that it has not arrived yet.
    An item may carry its own pool: a shipment on the road its travel times, an
    approved purchase not yet ordered in SCO the supplier's lead times for the
    part, counted from the day it is ordered."""
    pool = item.get("pool") or offsets.get(item["supplier"], {}).get(item["kind"]) \
        or offsets.get("*", {}).get(item["kind"]) or [0]
    floor = as_of if item["kind"] == "transit" else as_of + 1
    ok = sorted(d for d in pool if item["base"] + d >= floor)
    return ok, floor


def _need(bom, lines):
    need = defaultdict(int)
    for product, qty in lines.items():
        for part, per in bom.get(product, []):
            need[part] += qty * per
    return dict(need)


def plan_chunks(snapshot):
    """Demand plan still open, one chunk per product and day: each week of the
    plan minus the store orders already placed with a due day in that week."""
    as_of, horizon = snapshot["as_of"], snapshot["horizon"]
    placed = defaultdict(int)
    for o in snapshot["orders"]:
        for product, qty in o["lines"].items():
            placed[(product, o["committed"])] += qty
    chunks = []
    for row in snapshot.get("forecast", []):
        start, days, product = row["start"], row["days"], row["product"]
        already = sum(placed[(product, d)] for d in range(start, start + days))
        rest = max(0, row["qty"] - already)
        for i in range(days):
            units = rest // days + (1 if i < rest % days else 0)
            day = start + i
            if units and as_of <= day <= horizon and product in snapshot["bom"]:
                chunks.append({"id": "PLAN|%s|%d" % (product, day), "product": product, "units": units,
                               "due": day, "week": start})
    chunks.sort(key=lambda c: (c["due"], c["product"]))
    return chunks


def prepare(snapshot, with_plan=True):
    """Precomputes what does not change between runs."""
    as_of = snapshot["as_of"]
    bom = snapshot["bom"]
    orders = [dict(o, need=_need(bom, o["lines"]), baskets=sum(o["lines"].values())) for o in snapshot["orders"]]
    if snapshot.get("rule", "EDD") == "FCFS":
        orders.sort(key=lambda o: (o["placed"], o["committed"], o["id"]))
    else:
        orders.sort(key=lambda o: (o["committed"], o["placed"], o["id"]))
    # Everything that feeds the random draws is sorted, so the same seed gives
    # the same answer whatever order the database returned the rows in.
    inbound = []
    for item in sorted(snapshot["inbound"], key=lambda i: i["id"]):
        ok, floor = _eligible_offsets(item, snapshot["offsets"], as_of)
        inbound.append(dict(item, ok=ok, floor=floor))
    return {
        "as_of": as_of,
        "horizon": snapshot["horizon"],
        "mrsl": snapshot.get("mrsl_days", MRSL_DAYS),
        "orders": orders,
        "plan": plan_chunks(snapshot) if with_plan else [],
        "inbound": inbound,
        "lots": sorted(snapshot["lots"]),
        "fresh_life": snapshot["fresh_life"],
        "handling": sorted(snapshot["handling"]) or [0],
        "bom": bom,
    }


# ---------------------------------------------------------------------------
# Stock
# ---------------------------------------------------------------------------

def _available(lots, threshold):
    """Units in lots that expire after threshold. lots: sorted [[expiry, qty, source], ...]."""
    i = bisect.bisect_right(lots, [threshold, INF])
    return sum(lot[1] for lot in lots[i:])


def _enough(lots, threshold, qty):
    """Whether lots that expire after threshold hold qty units; stops counting once they do."""
    i = bisect.bisect_right(lots, [threshold, INF])
    for lot in lots[i:] if i else lots:
        qty -= lot[1]
        if qty <= 0:
            return True
    return qty <= 0


def _take(lots, threshold, qty):
    """Consumes qty FEFO from lots that expire after threshold."""
    i = bisect.bisect_right(lots, [threshold, INF])
    while qty > 0:
        take = min(qty, lots[i][1])
        lots[i][1] -= take
        qty -= take
        if lots[i][1] == 0:
            del lots[i]
        else:
            i += 1


# ---------------------------------------------------------------------------
# One simulated future
# ---------------------------------------------------------------------------

def truck(item):
    """What one draw is shared by: the shipment for the lines of a truck, else the item."""
    return item["id"].split("|")[1] if item["id"].startswith("SHIP|") else item["id"]


def draw_day(item, u):
    """Arrival day of an inbound delivery in one future, from its truck's draw u (0 to 1):
    every part of one truck takes the same place in the same range of arrivals, so they come
    on the same day (travel.same_luck)."""
    ok = item["ok"]
    return item["base"] + ok[min(int(u * len(ok)), len(ok) - 1)] if ok else item["floor"]


def run_once(prep, rng, overrides=None, watch_days=(), xrng=None, until=None):
    """One future.

    Returns:
      orders[id] = (parts ready day or None, ship day or None, blocking part
                    if parts were late, inbound id that unblocked it)
      plan[id]   = list of (day, baskets, blocking part, inbound id)
      snapshots[day] = (stock, parts still needed by pending accepted orders)
      waste["parts"][part] = (units that can no longer ship to a store on
                              the horizon, units of those already expired)
      waste["sources"][inbound id] = units of that delivery expired unused
    """
    as_of, horizon, mrsl = prep["as_of"], prep["horizon"], prep["mrsl"]
    overrides = overrides or {}

    arrivals = defaultdict(list)
    luck = {}
    for item in prep["inbound"]:
        # Always draw, so a future with an action has the same luck as the
        # future without it, delivery by delivery.
        day = draw_day(item, same_luck(rng, luck, truck(item)))
        if item["id"] in overrides:
            # The action is a deadline: no later than this day, early stays early.
            day = min(day, max(overrides[item["id"]], item["floor"]))
        if day <= horizon and item["qty"] > 0:
            arrivals[day].append(item)
    # New purchases being tested (buy plan): ordered on their day, delivered
    # after a lead time drawn from the supplier's past. Their own random
    # stream, so the deliveries above keep the same luck with or without them.
    for item in prep.get("extra", []):
        day = max(item["base"] + xrng.choice(item["lead"]), as_of + 1)
        if day <= horizon and item["qty"] > 0:
            arrivals[day].append(item)

    stock = defaultdict(list)
    for part, expiry, qty in prep["lots"]:
        if qty > 0:
            stock[part].append([expiry, qty, ""])
    for lots in stock.values():
        lots.sort()

    bom = prep["bom"]
    pending = list(prep["orders"])
    plan_left = {c["id"]: c["units"] for c in prep["plan"]}
    plan_pending = list(prep["plan"])
    blocked_on = {}
    ready, cause = {}, {}
    plan_fill = defaultdict(list)
    snapshots = {}
    watch = sorted(set(d for d in watch_days if as_of <= d <= horizon))
    days = sorted(set([as_of] + list(arrivals) + watch))

    for day in days:
        if until is not None and day > until:
            # The caller reads the state up to until only (a goal reads its day).
            break
        arrived = defaultdict(list)
        for item in arrivals.get(day, []):
            bisect.insort(stock[item["part"]], [day + prep["fresh_life"].get(item["part"], 365), item["qty"], item["id"]])
            arrived[item["part"]].append(item)

        def unblocker(part):
            items = arrived.get(part) or []
            return max(items, key=lambda i: i["qty"])["id"] if items else None

        # Accepted orders: full kit, in rule order.
        still = []
        for o in pending:
            part = blocked_on.get(o["id"])
            if day != as_of and part is not None and part not in arrived:
                still.append(o)
                continue
            threshold = max(o["committed"], day) + mrsl
            short = next((p for p, q in o["need"].items() if not _enough(stock[p], threshold, q)), None)
            if short is None:
                for p, q in o["need"].items():
                    _take(stock[p], threshold, q)
                ready[o["id"]] = day
                if part is not None:
                    cause[o["id"]] = (part, unblocker(part))
            else:
                blocked_on[o["id"]] = short
                still.append(o)
        pending = still

        # Parts still needed by accepted orders that are waiting: the plan
        # never takes them, so a waiting order keeps its place in the queue.
        held = defaultdict(int)
        for o in pending:
            for p, q in o["need"].items():
                held[p] += q

        # Demand plan: after accepted orders, as many whole baskets as possible.
        # The plan is in due order, so the shelf-life threshold only goes up:
        # once a part has nothing free, later chunks cannot get it either.
        still = []
        dry = set()
        for c in plan_pending:
            part = blocked_on.get(c["id"])
            if day != as_of and part is not None and part not in arrived:
                still.append(c)
                continue
            recipe = bom[c["product"]]
            empty = next((p for p, _ in recipe if p in dry), None)
            if empty is not None:
                blocked_on[c["id"]] = empty
                still.append(c)
                continue
            threshold = max(c["due"], day) + mrsl
            left = plan_left[c["id"]]
            k, short = left, None
            for p, per in recipe:
                free = _available(stock[p], threshold) - held[p]
                if free <= 0:
                    dry.add(p)
                can = max(0, free) // per
                if can < k:
                    k, short = can, p
            if k > 0:
                for p, per in bom[c["product"]]:
                    _take(stock[p], threshold, k * per)
                plan_fill[c["id"]].append((day, k, part if day > c["due"] else None,
                                           unblocker(part) if part is not None and day > c["due"] else None))
                plan_left[c["id"]] = left - k
            if plan_left[c["id"]] > 0:
                blocked_on[c["id"]] = short
                still.append(c)
        plan_pending = still

        if day in watch:
            snapshots[day] = ({p: [list(l) for l in lots] for p, lots in stock.items()}, dict(held))

    orders = {}
    for o in prep["orders"]:
        m = ready.get(o["id"])
        # An order being tested (a promise) draws from its own stream, so every
        # order already accepted keeps the same luck with or without it.
        h = (prep["nrng"] if o.get("new") else rng).choice(prep["handling"])
        ship = None if m is None else max(m, o["committed"] + h)
        part, inbound_id = cause.get(o["id"], (blocked_on.get(o["id"]), None))
        late_parts = m is None or m > o["committed"]
        orders[o["id"]] = (m, ship, part if late_parts else None, inbound_id if late_parts else None)
    plan = {c["id"]: plan_fill.get(c["id"], []) for c in prep["plan"]}
    for c in prep["plan"]:
        if plan_left[c["id"]] > 0:
            plan[c["id"]] = plan[c["id"]] + [(None, plan_left[c["id"]], blocked_on.get(c["id"]), None)]
    # Stock left on the horizon that can no longer go to a store (less than
    # mrsl_days of shelf life left), and the part of it that has expired.
    waste = {"parts": {}, "sources": defaultdict(int)}
    for part, lots in stock.items():
        stranded = sum(lot[1] for lot in lots if lot[0] <= horizon + mrsl)
        if stranded:
            waste["parts"][part] = (stranded, sum(lot[1] for lot in lots if lot[0] <= horizon))
        for expiry, qty, source in lots:
            if source and expiry <= horizon:
                waste["sources"][source] += qty
    return orders, plan, snapshots, waste


# ---------------------------------------------------------------------------
# Many futures
# ---------------------------------------------------------------------------

def _pct(sorted_values, q):
    return sorted_values[min(len(sorted_values) - 1, int(len(sorted_values) * q))]


def simulate(snapshot, runs=1000, seed=20261211, overrides=None, with_plan=True, changes=None):
    """Runs the Monte Carlo. Returns the odds per accepted order, the expected
    fill of the demand plan per product and week, and who causes the delays.

    changes (to test a buy plan): {"qty": {inbound id: new quantity},
    "add": [new purchases: id, supplier, part, qty, base (order day), lead (days)]}."""
    prep = prepare(snapshot, with_plan)
    if changes:
        qty = changes.get("qty", {})
        prep["inbound"] = [dict(i, qty=qty[i["id"]]) if i["id"] in qty else i for i in prep["inbound"]]
        prep["extra"] = sorted(changes.get("add", []), key=lambda i: i["id"])
    rng = random.Random(seed)
    xrng = random.Random(seed + 7919)
    prep["nrng"] = random.Random(seed + 104729)
    inbound = {i["id"]: i for i in prep["inbound"] + prep.get("extra", [])}
    orders, chunks = prep["orders"], prep["plan"]
    stats = {o["id"]: {"parts": 0, "ontime": 0, "by": defaultdict(int), "ships": []} for o in orders}
    weeks = defaultdict(lambda: {"planned": 0, "ontime": [], "late": 0.0, "never": 0.0, "by": defaultdict(float)})
    for c in chunks:
        weeks[(c["product"], c["week"])]["planned"] += c["units"]
    late_orders_by_supplier = defaultdict(float)
    late_baskets_by_supplier = defaultdict(float)
    late_by_inbound = defaultdict(float)
    short_by_part = defaultdict(float)
    order_counts, basket_counts = [], []
    waste_by_part = defaultdict(lambda: [0, 0])
    waste_by_source = defaultdict(float)

    for _ in range(runs):
        res, plan, _, waste = run_once(prep, rng, overrides, xrng=xrng)
        for source, qty in waste["sources"].items():
            waste_by_source[source] += qty
        for part, (stranded, expired) in waste["parts"].items():
            waste_by_part[part][0] += stranded
            waste_by_part[part][1] += expired
        n_orders = n_baskets = 0
        for o in orders:
            m, ship, part, inbound_id = res[o["id"]]
            s = stats[o["id"]]
            parts_ok = m is not None and m <= o["committed"]
            ok = ship is not None and ship <= o["committed"]
            s["parts"] += parts_ok
            s["ontime"] += ok
            n_orders += ok
            n_baskets += o["baskets"] if ok else 0
            s["ships"].append(ship if ship is not None else prep["horizon"] + 1)
            if part and o["committed"] >= prep["as_of"]:
                s["by"][part] += 1
                if inbound_id is not None:
                    late_by_inbound[inbound_id] += o["baskets"]
                    late_orders_by_supplier[inbound[inbound_id]["supplier"]] += 1
                    late_baskets_by_supplier[inbound[inbound_id]["supplier"]] += o["baskets"]
        week_ontime = defaultdict(int)
        for c in chunks:
            w = weeks[(c["product"], c["week"])]
            for day, k, part, inbound_id in plan[c["id"]]:
                if day is not None and day <= c["due"]:
                    week_ontime[(c["product"], c["week"])] += k
                    n_baskets += k
                    continue
                if day is None:
                    w["never"] += k
                else:
                    w["late"] += k
                if part:
                    w["by"][part] += k
                    short_by_part[part] += k
                if inbound_id is not None:
                    late_by_inbound[inbound_id] += k
                    late_baskets_by_supplier[inbound[inbound_id]["supplier"]] += k
        for key in weeks:
            weeks[key]["ontime"].append(week_ontime.get(key, 0))
        order_counts.append(n_orders)
        basket_counts.append(n_baskets)

    per_order = []
    for o in orders:
        s = stats[o["id"]]
        ships = sorted(s["ships"])
        main = max(s["by"], key=s["by"].get) if s["by"] else None
        per_order.append({
            "id": o["id"],
            "customer": o.get("customer"),
            "committed": o["committed"],
            "baskets": o["baskets"],
            "alreadyLate": o["committed"] < prep["as_of"],
            "pParts": s["parts"] / runs,
            "pOnTime": s["ontime"] / runs,
            "shipP50": _pct(ships, 0.5),
            "shipP90": _pct(ships, 0.9),
            "blockingPart": main,
            "pBlocked": s["by"][main] / runs if main else 0.0,
        })
    per_week = []
    for (product, week), w in sorted(weeks.items(), key=lambda kv: (kv[0][1], kv[0][0])):
        got = sorted(w["ontime"])
        main = max(w["by"], key=w["by"].get) if w["by"] else None
        per_week.append({
            "product": product,
            "week": week,
            "planned": w["planned"],
            "onTimeMean": sum(got) / runs,
            "onTimeP10": _pct(got, 0.1),
            "onTimeP90": _pct(got, 0.9),
            "lateMean": w["late"] / runs,
            "neverMean": w["never"] / runs,
            "shortPart": main,
        })
    order_counts.sort()
    basket_counts.sort()
    return {
        "runs": runs,
        "seed": seed,
        "orders": per_order,
        "plan": per_week,
        "ordersOnTimeMean": sum(order_counts) / runs,
        "ordersOnTimeP10": _pct(order_counts, 0.1),
        "ordersOnTimeP90": _pct(order_counts, 0.9),
        "basketsOnTimeMean": sum(basket_counts) / runs,
        "basketsOnTimeP10": _pct(basket_counts, 0.1),
        "basketsOnTimeP90": _pct(basket_counts, 0.9),
        "lateOrdersBySupplier": {k: v / runs for k, v in late_orders_by_supplier.items()},
        "lateBasketsBySupplier": {k: v / runs for k, v in late_baskets_by_supplier.items()},
        "lateBasketsByInbound": {k: v / runs for k, v in late_by_inbound.items()},
        "shortBasketsByPart": {k: v / runs for k, v in short_by_part.items()},
        "expiredByInbound": {k: v / runs for k, v in waste_by_source.items()},
        "wasteByPart": {k: {"strandedMean": v[0] / runs, "expiredMean": v[1] / runs}
                        for k, v in sorted(waste_by_part.items())},
    }


def expedite_options(snapshot, runs=300, seed=20261211, top=10, base=None):
    """Measured effect of asking a supplier to deliver no later than planned
    (its ETA, or its requested date for a purchase order not shipped yet; an
    overdue one no later than the next possible day), one delivery at a time.
    Same seed for the base and every option: the difference is the action,
    not the luck."""
    base = base or simulate(snapshot, runs=runs, seed=seed)
    ranked = sorted(base["lateBasketsByInbound"].items(), key=lambda kv: -kv[1])[:top]
    items = {i["id"]: i for i in snapshot["inbound"]}
    options = []
    for inbound_id, late in ranked:
        item = items[inbound_id]
        after = simulate(snapshot, runs=base["runs"], seed=base["seed"], overrides={inbound_id: item["base"]})
        options.append({
            "inbound": inbound_id,
            "supplier": item["supplier"],
            "part": item["part"],
            "qty": item["qty"],
            "kind": item["kind"],
            "lateBasketsCaused": late,
            "ordersBefore": base["ordersOnTimeMean"],
            "ordersAfter": after["ordersOnTimeMean"],
            "basketsBefore": base["basketsOnTimeMean"],
            "basketsAfter": after["basketsOnTimeMean"],
            "gainBaskets": after["basketsOnTimeMean"] - base["basketsOnTimeMean"],
            "gainOrders": after["ordersOnTimeMean"] - base["ordersOnTimeMean"],
        })
    options.sort(key=lambda o: (-o["gainOrders"], -o["gainBaskets"]))
    return base, options


# ---------------------------------------------------------------------------
# Goal: "N more baskets of product X by day D"
# ---------------------------------------------------------------------------

def goal(snapshot, product, qty, due, runs=1000, seed=20261211, extra=None):
    """Chance of building qty more baskets of product by day due, without
    taking parts promised to accepted orders (the goal comes after them; the
    demand plan is left out, because the goal is the plan the user is testing).
    Also: the bottleneck part, the most baskets with 90% chance by due, and the
    shortfall per part.

    extra: new purchases to test (same shape as the buy plan's), delivered
    after a lead time drawn from the supplier's past on their own random
    stream, so every future keeps the same luck with or without them."""
    prep = prepare(snapshot, with_plan=False)
    if extra:
        prep["extra"] = extra
    xrng = random.Random(seed + 1)
    rng = random.Random(seed)
    recipe = prep["bom"].get(product)
    if not recipe:
        raise ValueError("No recipe (BOM) for " + str(product))
    mrsl = prep["mrsl"]
    kits, short, limiting = [], defaultdict(list), defaultdict(int)
    for _ in range(runs):
        _, _, snaps, _ = run_once(prep, rng, watch_days=[due], xrng=xrng, until=due)
        stock, pend = snaps.get(due, ({}, {}))
        best, best_part = None, None
        for part, per in recipe:
            free = max(0, _available(stock.get(part, []), due + mrsl) - pend.get(part, 0))
            short[part].append(max(0, qty * per - free))
            k = free // per
            if best is None or k < best:
                best, best_part = k, part
        kits.append(best)
        limiting[best_part] += 1
    kits.sort()
    parts = []
    for part, per in recipe:
        s = sorted(short[part])
        parts.append({
            "part": part,
            "perBasket": per,
            "need": qty * per,
            "pShort": sum(1 for x in s if x > 0) / runs,
            "shortP50": _pct(s, 0.5),
            "shortP90": _pct(s, 0.9),
        })
    return {
        "product": product,
        "qty": qty,
        "due": due,
        "runs": runs,
        "seed": seed,
        "pReach": sum(1 for k in kits if k >= qty) / runs,
        "max90": _pct(kits, 0.1),
        "maxP50": _pct(kits, 0.5),
        "bottleneck": max(limiting, key=limiting.get),
        "parts": parts,
    }


def order_by(due, lead_times, confidence=0.9):
    """Backward scheduling: the last day to place a purchase order so that it
    arrives by due with the given confidence, from past lead times (days from
    order placed to delivery)."""
    if not lead_times:
        return None
    return due - _pct(sorted(lead_times), confidence)
