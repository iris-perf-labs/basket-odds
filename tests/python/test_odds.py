"""Tests for the Monte Carlo engine (run: python -m pytest tests/python)."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "src", "python"))

from basketodds.odds import truck, draw_day, expedite_options, goal, order_by, plan_chunks, prepare, run_once, simulate  # noqa: E402

DAY = 1000  # as of


def snapshot(**changes):
    """Two baskets: A needs 2 x P1 + 1 x P2, B needs 1 x P2. No randomness by default."""
    s = {
        "as_of": DAY,
        "horizon": DAY + 40,
        "mrsl_days": 21,
        "bom": {"A": [("P1", 2), ("P2", 1)], "B": [("P2", 1)]},
        "lots": [("P1", DAY + 100, 4), ("P2", DAY + 100, 10)],
        "orders": [
            {"id": "o1", "placed": DAY - 3, "committed": DAY + 5, "lines": {"A": 1}},
            {"id": "o2", "placed": DAY - 2, "committed": DAY + 6, "lines": {"A": 1}},
            {"id": "o3", "placed": DAY - 5, "committed": DAY + 7, "lines": {"A": 1}},
        ],
        "inbound": [
            {"id": "s1", "kind": "transit", "supplier": "S1", "part": "P1", "qty": 10, "base": DAY + 10},
        ],
        "offsets": {"S1": {"transit": [0]}},
        "fresh_life": {"P1": 200, "P2": 200},
        "handling": [0],
    }
    s.update(changes)
    return s


def test_edd_full_kit_and_blocking_part():
    result = simulate(snapshot(), runs=5)
    by = {o["id"]: o for o in result["orders"]}
    # 4 units of P1 cover two baskets: the two earliest due dates win (EDD).
    assert by["o1"]["pOnTime"] == 1 and by["o2"]["pOnTime"] == 1
    # o3 waits for shipment s1 (day 10), after its committed day 7.
    assert by["o3"]["pOnTime"] == 0
    assert by["o3"]["blockingPart"] == "P1"
    assert by["o3"]["shipP50"] == DAY + 10
    assert result["lateOrdersBySupplier"] == {"S1": 1.0}


def test_fcfs_changes_who_wins():
    result = simulate(snapshot(rule="FCFS"), runs=5)
    by = {o["id"]: o for o in result["orders"]}
    # o3 was placed first, so under FCFS it takes stock and o2 waits.
    assert by["o3"]["pOnTime"] == 1 and by["o2"]["pOnTime"] == 0


def test_minimum_remaining_shelf_life():
    # P1 expires 25 days out: only 4 days after o1's committed day plus 21.
    s = snapshot(lots=[("P1", DAY + 25, 4), ("P2", DAY + 100, 10)])
    by = {o["id"]: o for o in simulate(s, runs=3)["orders"]}
    assert by["o1"]["pOnTime"] == 0
    s = snapshot(lots=[("P1", DAY + 27, 4), ("P2", DAY + 100, 10)])
    by = {o["id"]: o for o in simulate(s, runs=3)["orders"]}
    assert by["o1"]["pOnTime"] == 1 and by["o2"]["pOnTime"] == 0  # day 6 + 21 = 27, not after 27


def test_overdue_delivery_draws_only_possible_delays():
    # ETA was 5 days ago; history has delays -2..8. Only 5..8 are still possible.
    s = snapshot(inbound=[{"id": "s1", "kind": "transit", "supplier": "S1", "part": "P1", "qty": 10, "base": DAY - 5}],
                 offsets={"S1": {"transit": list(range(-2, 9))}})
    prep = prepare(s)
    assert sorted(prep["inbound"][0]["ok"]) == [5, 6, 7, 8]


def test_expedite_measures_the_gain():
    s = snapshot(offsets={"S1": {"transit": [-6, 0, 3]}})
    base, options = expedite_options(s, runs=200)
    assert options and options[0]["inbound"] == "s1"
    # No later than its ETA (day 10) still misses o3's day 7, and an early
    # arrival stays early: the action changes nothing, and says so.
    assert abs(options[0]["gainOrders"]) < 1e-9
    s = snapshot(inbound=[{"id": "s1", "kind": "transit", "supplier": "S1", "part": "P1", "qty": 10, "base": DAY + 6}],
                 offsets={"S1": {"transit": [0, 4]}})
    base, options = expedite_options(s, runs=400)
    assert 0.3 < options[0]["gainOrders"] < 0.7  # half the futures were late, now none


def test_same_seed_same_answer():
    s = snapshot(offsets={"S1": {"transit": [-6, 0, 3]}}, handling=[-1, 0, 2])
    assert simulate(s, runs=50, seed=7) == simulate(s, runs=50, seed=7)


def test_goal_respects_accepted_orders():
    s = snapshot()
    # By day 20 the shipment is in: 4 + 10 = 14 P1, accepted orders take 6, 8 left: 4 baskets of A.
    g = goal(s, "A", 4, DAY + 20, runs=10)
    assert g["pReach"] == 1 and g["max90"] == 4
    g = goal(s, "A", 5, DAY + 20, runs=10)
    assert g["pReach"] == 0 and g["bottleneck"] == "P1"
    # Before the shipment, nothing is free: the third accepted order still needs P1.
    g = goal(s, "A", 1, DAY + 8, runs=10)
    assert g["max90"] == 0


def test_order_by_uses_the_pessimistic_lead_time():
    assert order_by(DAY + 20, [3, 4, 5, 6, 7, 8, 9, 10, 11, 20]) == DAY + 20 - 20
    assert order_by(DAY + 20, [5] * 10) == DAY + 15


def test_run_once_reports_unshipped_orders():
    s = snapshot(horizon=DAY + 8)
    prep = prepare(s)
    import random
    result, _, _, _ = run_once(prep, random.Random(1))
    assert result["o3"][0] is None and result["o3"][2] == "P1"


def test_plan_is_net_of_placed_orders_and_spread_over_the_week():
    s = snapshot(forecast=[{"product": "A", "start": DAY + 5, "days": 2, "qty": 7}])
    chunks = plan_chunks(s)
    # o1 (day 5) and o2 (day 6) already took 2 of the 7: 5 left, 3 on day 5, 2 on day 6.
    assert [(c["due"], c["units"]) for c in chunks] == [(DAY + 5, 3), (DAY + 6, 2)]


def test_plan_comes_after_accepted_orders_and_fills_in_part():
    s = snapshot(lots=[("P1", DAY + 100, 8), ("P2", DAY + 100, 10)],
                 forecast=[{"product": "A", "start": DAY + 8, "days": 1, "qty": 3}])
    r = simulate(s, runs=3)
    # 8 P1: three accepted orders take 6, the plan gets 1 basket on time,
    # the other 2 wait for shipment s1 on day 10.
    assert [o["pOnTime"] for o in r["orders"]] == [1, 1, 1]
    week = r["plan"][0]
    assert week["planned"] == 3 and week["onTimeMean"] == 1 and week["lateMean"] == 2
    assert week["shortPart"] == "P1"
    assert r["lateBasketsBySupplier"] == {"S1": 2.0}


def test_plan_never_served_without_supply():
    s = snapshot(inbound=[], forecast=[{"product": "A", "start": DAY + 8, "days": 1, "qty": 3}])
    r = simulate(s, runs=3)
    assert r["plan"][0]["neverMean"] == 3 and r["shortBasketsByPart"] == {"P1": 3.0}


def test_plan_never_takes_parts_a_waiting_order_needs():
    # o3 waits for P1; the plan wants B (only P2). o3 also needs 1 P2: the plan
    # must leave it, even though o3 is not ready yet.
    s = snapshot(lots=[("P1", DAY + 100, 4), ("P2", DAY + 100, 4)],
                 forecast=[{"product": "B", "start": DAY + 1, "days": 1, "qty": 5}])
    r = simulate(s, runs=3)
    assert r["plan"][0]["onTimeMean"] == 1  # 4 P2 - 2 taken by o1, o2 - 1 held for o3
    assert [o["pParts"] for o in r["orders"]] == [1, 1, 0]
    assert r["orders"][2]["shipP50"] == DAY + 10


def test_a_part_short_for_a_big_basket_still_serves_a_small_one():
    # 5 P2: o1 and o2 take 2, 1 is held for o3, 2 are free. C needs 3 per
    # basket (none), B needs 1 per basket (both free units).
    bom = {"A": [("P1", 2), ("P2", 1)], "B": [("P2", 1)], "C": [("P2", 3)]}
    s = snapshot(bom=bom, inbound=[], lots=[("P1", DAY + 100, 4), ("P2", DAY + 100, 5)],
                 forecast=[{"product": "C", "start": DAY + 1, "days": 1, "qty": 1},
                           {"product": "B", "start": DAY + 2, "days": 1, "qty": 2}])
    plan = {w["product"]: w for w in simulate(s, runs=2)["plan"]}
    assert plan["C"]["onTimeMean"] == 0 and plan["B"]["onTimeMean"] == 2


def test_row_order_does_not_change_the_answer():
    s = snapshot(offsets={"S1": {"transit": [3, -6, 0]}}, handling=[2, -1, 0],
                 inbound=[{"id": "s2", "kind": "transit", "supplier": "S1", "part": "P2", "qty": 5, "base": DAY + 3},
                          {"id": "s1", "kind": "transit", "supplier": "S1", "part": "P1", "qty": 10, "base": DAY + 10}])
    t = snapshot(offsets={"S1": {"transit": [0, 3, -6]}}, handling=[0, 2, -1],
                 inbound=list(reversed(s["inbound"])), orders=list(reversed(s["orders"])),
                 lots=list(reversed(s["lots"])))
    assert simulate(s, runs=30, seed=3) == simulate(t, runs=30, seed=3)


def test_goal_report_points_to_supplier_and_order_by_day():
    from basketodds.goalplan import goal_report
    s = snapshot(lead_times={"S1|P1": [3, 4, 5, 6, 7, 8, 9, 10, 11, 12]})
    r = goal_report(s, "A", 6, DAY + 20, runs=20)
    # 8 P1 free by day 20 (see test_goal_respects_accepted_orders): 4 baskets, 6 asked.
    assert r["verdict"] == "no" and r["max90"] == 4 and r["bottleneck"] == "P1"
    p1 = next(p for p in r["parts"] if p["part"] == "P1")
    assert p1["shortP50"] == 4
    assert p1["coming"] == [{"supplier": "S1", "units": 10, "unitsLikelyByDue": 10, "deliveries": 1}]
    assert p1["orderMore"][0]["supplier"] == "S1" and p1["orderMore"][0]["orderBy"] == DAY + 20 - 12
    # No more supply is planned, so there is no later day that makes 6.
    assert r["earliestDayForQty"] is None


def test_earliest_day_waits_for_the_shipment():
    from basketodds.goalplan import earliest_day
    # 4 baskets of A are free only once shipment s1 lands on day 10.
    assert earliest_day(snapshot(), "A", 4, DAY + 1, DAY + 40, runs=10) == DAY + 10
    assert earliest_day(snapshot(), "A", 5, DAY + 1, DAY + 40, runs=10) is None


def test_waste_counts_stock_that_can_no_longer_ship():
    # P2: 10 units expiring on day 30. o1 and o2 take 2. o3 is only ready on
    # day 10 (its P1 arrives then), and by then the lot has 20 days left, one
    # short of the 21-day rule: o3 cannot take it. 8 left, expired on day 40.
    s = snapshot(lots=[("P1", DAY + 100, 4), ("P2", DAY + 30, 10)])
    w = simulate(s, runs=2)["wasteByPart"]
    assert w["P2"] == {"strandedMean": 8, "expiredMean": 8}
    # P1 (shipment s1, 10 units, fresh for 200 days) is never wasted.
    assert "P1" not in w
    # A lot that expires 10 days after the horizon cannot ship to a store
    # (less than 21 days left) but has not expired yet.
    s = snapshot(lots=[("P1", DAY + 100, 4), ("P2", DAY + 50, 10)])
    assert simulate(s, runs=2)["wasteByPart"]["P2"] == {"strandedMean": 7, "expiredMean": 0}


def test_shelf_loss_splits_expired_under21_and_projected():
    from basketodds.shelf import shelf_loss
    s = snapshot(lots=[("P1", DAY - 1, 5), ("P1", DAY + 21, 3), ("P1", DAY + 22, 4), ("P2", DAY + 100, 10)],
                 unit_cost={"P1": 2.0})
    rows = {r["part"]: r for r in shelf_loss(s, {"P1": {"strandedMean": 9.5, "expiredMean": 8.0}})}
    p1 = rows["P1"]
    # Day -1 is expired; day 21 is too soon (same rule as the lot API); day 22 ships.
    assert (p1["expiredLots"], p1["expiredUnits"], p1["under21Lots"], p1["under21Units"], p1["usableUnits"]) == (1, 5, 1, 3, 4)
    assert p1["expiredValue"] == 10.0 and p1["under21Value"] == 6.0
    # Loss is what expires; the rest of the stranded stock is only reported.
    assert p1["projectedExpiredValue"] == 16.0 and p1["strandedUnits"] == 1.5
    assert rows["P2"]["unitCost"] == 0 and rows["P2"]["projectedExpiredUnits"] == 0


def test_expired_stock_is_traced_to_the_delivery_it_came_in():
    # s1 brings 10 P1 on day 10 that expire on day 25. That is less than 21
    # days after day 10, so not even o3 can use them: all 10 expire unused by
    # day 40, and the loss is traced back to s1.
    s = snapshot(fresh_life={"P1": 15, "P2": 200})
    r = simulate(s, runs=2)
    assert r["expiredByInbound"] == {"s1": 10}
    # Fresh enough: o3 takes 2, the other 8 are still in date on day 40.
    s = snapshot(fresh_life={"P1": 60, "P2": 200})
    assert simulate(s, runs=2)["expiredByInbound"] == {}


def test_goal_with_purchase_buys_the_shortfall_in_time():
    from basketodds.goalplan import goal_report
    s = snapshot(lead_times={"S1|P1": [3, 4, 5, 6, 7, 8, 9, 10, 11, 12]})
    r = goal_report(s, "A", 6, DAY + 20, runs=20)
    buy = r["purchase"]
    # 4 P1 short in every future; ordered from S1 on its last safe day, it lands by day 20.
    # Ordered on the day the slowest past delivery (12 days) still lands by day 20.
    o = buy["orders"][0]
    assert {k: o[k] for k in ("part", "supplier", "units", "orderOn", "orderBy", "orderFrom", "arriveBy90", "value")} == {
        "part": "P1", "supplier": "S1", "units": 4, "orderOn": DAY + 8, "orderBy": DAY + 8,
        "orderFrom": None, "arriveBy90": DAY + 20, "value": 0.0}
    # Lands from day 12 (fast, 4 days) to day 20 (slow, 12 days); a fast delivery is
    # the oldest on the goal day, so it has the least shelf life left.
    assert o["arriveFrom"] == DAY + 12 and o["mrsl"] == 21
    assert o["shelfLeftFast"] == DAY + 12 + o["freshLife"] - (DAY + 20)
    assert o["shelfLeftSlow"] == o["freshLife"] and o["shelfLeftFast"] < o["shelfLeftSlow"]
    assert buy["pReach"] == 1.0 and buy["max90"] == 6 and buy["tooLate"] == []
    # Without the purchase the answer is unchanged: buying is tested, never assumed.
    assert r["pReach"] == 0.0


def test_goal_with_purchase_says_when_no_order_can_arrive():
    from basketodds.goalplan import goal_report
    s = snapshot(lead_times={"S1|P1": [9, 10, 11, 12]})
    # Due in 8 days, the supplier needs 12 in 9 of 10 orders: too late to buy.
    r = goal_report(s, "A", 5, DAY + 8, runs=10)
    assert r["purchase"]["orders"] == [] and r["purchase"]["tooLate"] == ["P1"]
    assert r["purchase"]["pReach"] == r["pReach"]


def test_goal_with_purchase_warns_when_buying_now_is_too_early():
    from basketodds.goalplan import goal_report
    s = snapshot(lead_times={"S1|P1": [3, 4, 5, 6, 7, 8, 9, 10, 11, 12]}, fresh_life={"P1": 30, "P2": 200})
    r = goal_report(s, "A", 6, DAY + 30, runs=10)
    # A delivery lasts 30 days and must keep 21 on day 30: arriving before day 21 is
    # too early, so with a fast lead (4 days in 1 of 10 orders) not before day 17.
    o = r["purchase"]["orders"][0]
    assert o["orderFrom"] == DAY + 30 + 21 - 30 - 4 and o["orderBy"] == DAY + 30 - 12
    assert o["orderOn"] == DAY + 18


def test_goal_with_purchase_orders_on_the_safe_day_not_the_last_one():
    from basketodds.goalplan import goal_report
    # Lead mostly 3 days: 19 of 20 past orders took 3, the slowest seen took 12.
    s = snapshot(lead_times={"S1|P1": [3] * 19 + [12]})
    r = goal_report(s, "A", 6, DAY + 20, runs=20)
    o = r["purchase"]["orders"][0]
    assert o["orderBy"] == DAY + 17 and o["orderOn"] == DAY + 8
    assert r["purchase"]["pReach"] == 1.0


def test_quick_goal_skips_the_earliest_day_search():
    from basketodds.goalplan import goal_report
    s = snapshot(lead_times={"S1|P1": [3, 4, 5, 6, 7, 8, 9, 10, 11, 12]})
    r = goal_report(s, "A", 6, DAY + 20, runs=300, quick=True)
    assert r["runs"] == 100 and r["earliestDayForQty"] is None and r["purchase"]["pReach"] == 1.0


def test_reach_table_floor_and_first_day_a_purchase_helps():
    from basketodds.reach import reach_table
    s = snapshot(lead_times={"S1|P1": [3, 4, 5, 6, 7, 8, 9, 10, 11, 12], "S1|P2": [2]})
    t = reach_table(s, runs=10)
    a = t["products"]["A"]
    # Today 4 P1 and 10 P2 on hand; the three accepted orders hold 6 P1 and 3 P2, so A is 0.
    assert a["kits"][0][10] == 0
    # Day 10: shipment s1 brings 10 P1; after the orders, 8 P1 and 7 P2 are free: 4 baskets.
    assert a["kits"][10][10] == 4
    # A purchase placed today helps from the day its slowest part arrives (P1, 12 days).
    assert a["buyArrives"] == t["days"][12]
    assert t["parts"]["P1"]["fastestSupplier"] == "S1" and t["parts"]["P1"]["leadDaysP90"] == 12


def test_goal_purchase_humidity_on_arrival_reads_the_dock_forecast():
    from basketodds.goalplan import _humidity

    def query(sql, *p):
        if "SC_Data.Product" in sql:
            return [("Cookies", 55, 65)]
        if "MAX(readingHour)" in sql:
            return [(_iso_day(DAY + 6) + " 23:00:00",)]
        return [(71, _iso_day(DAY + 3) + " 14:00:00")]

    h = _humidity(query, "P1", DAY + 2, DAY + 4)
    assert h["level"] == "act" and h["peakHumidity"] == 71 and h["category"] == "Cookies"
    assert h["partlyBeyondForecast"] is False
    # Arriving after the last forecast hour: no number is made up.
    late = _humidity(query, "P1", DAY + 9, DAY + 12)
    assert late["level"] == "beyondForecast" and late["peakHumidity"] is None


def _iso_day(day):
    import datetime
    return datetime.date.fromordinal(day).isoformat()


def test_goal_purchase_splits_past_a_suppliers_shown_capacity():
    from basketodds.goalplan import goal_report
    lead = {"S1|P1": [3, 4, 5, 6, 7, 8, 9, 10, 11, 12], "S2|P1": [3, 4, 5, 6, 7, 8, 9, 10, 11, 12]}
    s = snapshot(lead_times=lead)
    # 4 short: S1 has shown 3 a week, so the 4th goes to S2.
    s["capacity"] = {"S1|P1": 3, "S2|P1": 2}
    buy = goal_report(s, "A", 6, DAY + 20, runs=10)["purchase"]
    assert sorted((o["supplier"], o["units"]) for o in buy["orders"]) == [("S1", 3), ("S2", 1)]
    assert buy["overCapacity"] == []
    s["capacity"] = {"S1|P1": 1, "S2|P1": 1}
    buy = goal_report(s, "A", 6, DAY + 20, runs=10)["purchase"]
    assert sum(o["units"] for o in buy["orders"]) == 2 and buy["overCapacity"] == [{"part": "P1", "units": 2}]


def test_buy_plan_splits_a_purchase_past_the_suppliers_shown_capacity():
    from basketodds.buyplan import split_by_capacity
    lot = {"supplier": "S1", "orderBy": DAY + 5, "leadP90": 7, "lead": [7], "units": 10, "unitsTypical": 8,
           "unitsLate": 2, "alternatives": [{"supplier": "S2", "orderBy": DAY + 4, "leadP90": 8, "lead": [8]},
                                            {"supplier": "S3", "orderBy": DAY + 3, "leadP90": 9, "lead": [9]}]}
    out = split_by_capacity([lot], "P1", {"S1|P1": 6, "S2|P1": 3, "S3|P1": 0})
    assert [(o["supplier"], o["units"], o["orderBy"]) for o in out] == [("S1", 6, DAY + 5), ("S2", 3, DAY + 4)]
    assert out[-1]["beyondCapacity"] == 1 and out[0]["unitsLate"] == 2 and out[1]["unitsLate"] == 0
    # Within capacity, or with no record, nothing changes.
    assert split_by_capacity([lot], "P1", {"S1|P1": 10}) == [lot]
    assert split_by_capacity([lot], "P1", {}) == [lot]


def test_parts_of_one_truck_arrive_on_the_same_day():
    two = [{"id": "SHIP|t|P1", "kind": "transit", "supplier": "S1", "part": "P1", "qty": 10, "base": DAY + 1},
           {"id": "SHIP|t|P2", "kind": "transit", "supplier": "S1", "part": "P2", "qty": 10, "base": DAY + 1}]
    prep = prepare(snapshot(inbound=two, offsets={"S1": {"transit": list(range(0, 9))}}))
    import random as r
    from basketodds.travel import same_luck
    for seed in range(30):
        rng, luck = r.Random(seed), {}
        a, b = (draw_day(i, same_luck(rng, luck, truck(i))) for i in prep["inbound"])
        assert a == b
