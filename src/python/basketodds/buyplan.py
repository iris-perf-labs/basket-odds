"""Buy plan: how much of each part has to arrive by each day so the accepted
store orders and the demand plan ship on time, and what to buy, from whom and
by when, without buying stock that expires unused.

How it is computed (net requirements, the MRP way, with shelf life):

1. Demand per part and day comes from the baskets: accepted orders (remaining
   quantity; an order already late is due today) first, then the demand plan
   net of the orders already placed, through the recipe (BOM).
2. In each simulated future (supplier delays drawn as in the odds engine),
   every part is netted on its own: each day's demand takes, first expiring
   first, the lots that are in the warehouse by that day and still have 21
   days of shelf life after it. What is missing is a requirement for that day.
   Netting each part on its own is what MRP does: to build the basket, every
   part has to be there, so each one is bought for the whole demand.
3. Over the futures, the cumulative requirement per day is read at 90% (and
   at 50%, the typical case). That curve is what has to arrive by each day.
4. The curve is cut into purchases that do not expire: a delivery lasts as
   long as the freshest lot of the part, so one purchase arriving on day A
   only serves demand due up to A + shelf life - 21 days. The next need after
   that is a new purchase, not a bigger one.
5. Supplier and order day: backward scheduling on each supplier's past lead
   times for the part (order placed to delivered, 90th percentile). Among the
   suppliers that are still in time, the one that can be ordered last.
6. Purchase lines already open that, in 9 futures out of 10, leave at least
   this many units to expire unused: reduce the line by that much.
7. Proof: the buys and the cuts go back into the full odds engine (full kit,
   accepted orders first, the new purchases with lead times drawn from the
   supplier's past), with the same futures as without them.
"""

import bisect
import datetime
import random
from collections import defaultdict

from .odds import _available, _pct, _take, draw_day, prepare, simulate, truck
from .travel import same_luck

LEVEL = 0.9


def part_demand(prep):
    """part -> sorted [(due, rank, units)]: accepted orders before the plan."""
    as_of = prep["as_of"]
    out = defaultdict(list)
    for o in prep["orders"]:
        due = max(o["committed"], as_of)
        for p, q in o["need"].items():
            out[p].append((due, 0, q))
    for c in prep["plan"]:
        for p, per in prep["bom"][c["product"]]:
            out[p].append((c["due"], 1, c["units"] * per))
    for p in out:
        out[p].sort()
    return dict(out)


def net_part(lots, arrivals, demands, mrsl, horizon):
    """One part in one future. lots: [[expiry, qty, source]];
    arrivals: [(day, expiry, qty, source)]. Returns (short per due day, units
    left to expire unused by the horizon per source; "" is stock on hand)."""
    stock = sorted(list(lot) for lot in lots)
    arrivals = sorted(arrivals)
    short = defaultdict(int)
    i = 0
    for due, _, units in demands:
        while i < len(arrivals) and arrivals[i][0] <= due:
            bisect.insort(stock, [arrivals[i][1], arrivals[i][2], arrivals[i][3]])
            i += 1
        take = min(units, _available(stock, due + mrsl))
        if take:
            _take(stock, due + mrsl, take)
        if units > take:
            short[due] += units - take
    for day, expiry, qty, source in arrivals[i:]:
        stock.append([expiry, qty, source])
    waste = defaultdict(int)
    for expiry, qty, source in stock:
        if expiry <= horizon:
            waste[source] += qty
    return short, waste


def net_requirements(prep, runs, seed):
    """Per part: the cumulative requirement per due day in every future, and
    the units of each source left to expire unused in every future."""
    as_of, horizon, mrsl = prep["as_of"], prep["horizon"], prep["mrsl"]
    demand = part_demand(prep)
    on_hand = defaultdict(list)
    for part, expiry, qty in prep["lots"]:
        if qty > 0:
            on_hand[part].append([expiry, qty, ""])
    parts = sorted(set(demand))
    days = {p: sorted(set(d for d, _, _ in demand[p])) for p in parts}
    cumulative = {p: [] for p in parts}
    waste = defaultdict(lambda: [0] * runs)
    rng = random.Random(seed)
    for r in range(runs):
        arrivals, luck = defaultdict(list), {}
        for item in prep["inbound"]:
            day = draw_day(item, same_luck(rng, luck, truck(item)))
            if day <= horizon:
                arrivals[item["part"]].append(
                    (day, day + prep["fresh_life"].get(item["part"], 365), item["qty"], item["id"]))
        for p in parts:
            short, w = net_part(on_hand[p], arrivals[p], demand[p], mrsl, horizon)
            total, row = 0, []
            for d in days[p]:
                total += short.get(d, 0)
                row.append(total)
            cumulative[p].append(row)
            for source, qty in w.items():
                waste[(p, source)][r] = qty
    curves = {}
    for p in parts:
        per_day = list(zip(*cumulative[p])) if cumulative[p] else []
        units = defaultdict(int)
        for due, _, q in demand[p]:
            units[due] += q
        curves[p] = [{"day": d, "demand": units[d],
                      "needP50": _pct(sorted(col), 0.5), "needP90": _pct(sorted(col), LEVEL)}
                     for d, col in zip(days[p], per_day)]
    return curves, dict(waste), as_of


def _lead_p90(pool):
    return _pct(sorted(pool), LEVEL) if pool else None


def buy_lots(curve, part, fresh_life, mrsl, as_of, lead_times):
    """Cuts the 90% curve into purchases that do not expire before they are used."""
    suppliers = []
    for key, pool in sorted(lead_times.items()):
        supplier, p = key.split("|", 1)
        if p == part and pool:
            suppliers.append((supplier, _lead_p90(pool), sorted(pool)))
    earliest = as_of + min(s[1] for s in suppliers) if suppliers else None
    serves = fresh_life - mrsl  # days of due dates one delivery can serve
    lots, bought, bought50, i = [], 0, 0, 0
    while i < len(curve):
        if curve[i]["needP90"] <= bought:
            i += 1
            continue
        need_day = curve[i]["day"]
        arrive = need_day if earliest is None else max(need_day, earliest)
        last_due = arrive + serves - 1
        j = i
        while j + 1 < len(curve) and curve[j + 1]["day"] <= last_due:
            j += 1
        units = curve[j]["needP90"] - bought
        typical = max(0, curve[j]["needP50"] - bought50)
        late = 0
        k = i
        while k <= j and curve[k]["day"] < arrive:
            late = curve[k]["needP90"] - bought
            k += 1
        choice, others = None, []
        for supplier, p90, pool in suppliers:
            order_by = arrive - p90
            entry = {"supplier": supplier, "orderBy": order_by, "leadP90": p90, "inTime": order_by >= as_of,
                     "lead": pool}
            others.append(entry)
        in_time = [o for o in others if o["inTime"]]
        if in_time:
            # Latest order day; on a tie, the supplier with the longest record.
            choice = min(in_time, key=lambda o: (-o["orderBy"], -len(o["lead"]), o["supplier"]))
        lots.append({
            "part": part,
            "needDay": need_day,
            "arriveBy": arrive,
            "coversTo": min(last_due, curve[j]["day"]),
            "units": units,
            "unitsTypical": typical,
            "unitsLate": late,
            "supplier": choice["supplier"] if choice else None,
            "orderBy": choice["orderBy"] if choice else None,
            "leadP90": choice["leadP90"] if choice else None,
            "lead": choice["lead"] if choice else None,
            "alternatives": sorted((o for o in in_time if o is not choice), key=lambda o: -o["orderBy"]),
        })
        bought += units
        bought50 = max(bought50, curve[j]["needP50"])
        i = j + 1
    return lots


def split_by_capacity(lots, part, capacity):
    """A purchase past what its supplier has shown it can take in a week goes, for
    the rest, to the next suppliers still in time; what none can take stays unbought
    and is reported on the purchase (beyondCapacity)."""
    out = []
    for lot in lots:
        # Every supplier in time, the chosen one first: each piece lists the others, never itself.
        in_time = [{k: lot[k] for k in ("supplier", "orderBy", "leadP90", "lead")}] + lot["alternatives"]
        limit = capacity.get("%s|%s" % (lot["supplier"], part)) if lot["supplier"] else None
        if limit is None or lot["units"] <= limit:
            out.append(lot)
            continue
        total, left = lot["units"], lot["units"]
        for n, alt in enumerate([None] + lot["alternatives"]):
            if left <= 0:
                break
            src = lot if alt is None else alt
            cap = capacity.get("%s|%s" % (src["supplier"], part))
            take = left if cap is None else min(left, cap)
            if take <= 0:
                continue
            piece = dict(lot, units=take, unitsTypical=round(lot["unitsTypical"] * take / total),
                         unitsLate=lot["unitsLate"] if n == 0 else 0, capacity=cap, beyondCapacity=0)
            if alt is not None:
                piece.update(supplier=alt["supplier"], orderBy=alt["orderBy"], leadP90=alt["leadP90"], lead=alt["lead"])
                piece["alternatives"] = [o for o in in_time if o["supplier"] != alt["supplier"]]
            out.append(piece)
            left -= take
        if left > 0 and out:
            out[-1]["beyondCapacity"] = left
    return out


def _expired_value(result, cost):
    return sum(w["expiredMean"] * cost.get(p, 0.0) for p, w in result["wasteByPart"].items())


def buy_plan(snapshot, runs=300, check_runs=100, seed=20261211, base=None):
    """The buy plan, the cuts and their measured effect. base: a simulate()
    result with check_runs and seed, if the caller already has one."""
    prep = prepare(snapshot, with_plan=True)
    mrsl, as_of = prep["mrsl"], prep["as_of"]
    cost = snapshot.get("unit_cost", {})
    curves, waste, _ = net_requirements(prep, runs, seed)

    buys = []
    for part in sorted(curves):
        fresh = prep["fresh_life"].get(part, 365)
        lots = buy_lots(curves[part], part, fresh, mrsl, as_of, snapshot.get("lead_times", {}))
        for n, lot in enumerate(split_by_capacity(lots, part, snapshot.get("capacity", {})), 1):
            lot["id"] = "NEW|%s|%d" % (part, n)
            lot["unitCost"] = round(cost.get(part, 0.0), 2)
            lot["value"] = round(lot["units"] * cost.get(part, 0.0), 2)
            buys.append(lot)

    inbound = {i["id"]: i for i in snapshot["inbound"]}
    cuts = []
    first_work = as_of + 1
    while datetime.date.fromordinal(first_work).weekday() >= 5:
        first_work += 1
    for (part, source), per_run in sorted(waste.items()):
        item = inbound.get(source)
        if not item or item["kind"] != "po":
            continue
        # A line that ships before the next working day may be on a truck before the buyer can
        # call: too late to lower it.
        if item["base"] is not None and item["base"] < first_work:
            continue
        cut = min(item["qty"], _pct(sorted(per_run), 1 - LEVEL))
        if cut > 0:
            cuts.append({"id": source, "ref": item["ref"], "supplier": item["supplier"], "part": part,
                         "units": item["qty"], "plannedDay": item["base"], "cut": cut,
                         "keep": item["qty"] - cut, "expiredMean": sum(per_run) / runs,
                         "value": round(cut * cost.get(part, 0.0), 2)})
    cuts.sort(key=lambda c: -c["value"])

    add = [{"id": b["id"], "kind": "new", "supplier": b["supplier"], "part": b["part"], "qty": b["units"],
            "base": b["orderBy"], "lead": b["lead"], "ref": b["id"]} for b in buys if b["supplier"]]
    qty = {c["id"]: c["keep"] for c in cuts}
    base = base or simulate(snapshot, runs=check_runs, seed=seed)
    after_buy = simulate(snapshot, runs=check_runs, seed=seed, changes={"add": add})
    after_cut = simulate(snapshot, runs=check_runs, seed=seed, changes={"qty": qty})
    after_all = simulate(snapshot, runs=check_runs, seed=seed, changes={"add": add, "qty": qty})

    for b in buys:
        b["expiredMean"] = round(after_all["expiredByInbound"].get(b["id"], 0.0), 1)

    def summary(r):
        return {"ordersOnTime": round(r["ordersOnTimeMean"], 1), "basketsOnTime": round(r["basketsOnTimeMean"], 1),
                "expiredValue": round(_expired_value(r, cost), 2)}

    return {
        "curves": curves,
        "buys": buys,
        "cuts": cuts,
        "check": {"runs": check_runs, "seed": seed, "now": summary(base), "withBuys": summary(after_buy),
                  "withCuts": summary(after_cut), "withBoth": summary(after_all),
                  "buyValue": round(sum(b["value"] for b in buys if b["supplier"]), 2),
                  "cutValue": round(sum(c["value"] for c in cuts), 2),
                  "newPurchasesExpired": round(sum(b["expiredMean"] for b in buys), 1)},
    }


def iso(day):
    return None if day is None else datetime.date.fromordinal(day).isoformat()


def suggested_units(query, as_of, horizon, part, runs=100, seed=20261211):
    """Units of part the buy plan would suggest now, approved decisions
    included (used by the installer check of the actions)."""
    from .source import build_snapshot

    snap = build_snapshot(query, as_of, horizon)
    prep = prepare(snap, with_plan=True)
    curves, _, _ = net_requirements(prep, runs, seed)
    if part not in curves:
        return 0
    lots = buy_lots(curves[part], part, prep["fresh_life"].get(part, 365), prep["mrsl"], as_of,
                    snap.get("lead_times", {}))
    return sum(lot["units"] for lot in lots)
