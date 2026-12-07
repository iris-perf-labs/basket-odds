"""Tests for the buy plan (run: python -m pytest tests/python)."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "src", "python"))

from basketodds.buyplan import buy_lots, buy_plan, net_part  # noqa: E402
from basketodds.odds import simulate  # noqa: E402

DAY = 1000


def test_net_part_counts_only_lots_with_21_days_left_and_traces_waste():
    lots = [[DAY + 25, 10, ""], [DAY + 100, 5, ""]]
    arrivals = [(DAY + 10, DAY + 60, 20, "PO|x")]
    demands = [(DAY + 2, 0, 3), (DAY + 8, 0, 6), (DAY + 12, 1, 10)]
    short, waste = net_part(lots, arrivals, demands, 21, DAY + 40)
    # Day 2: the lot that expires on day 25 still has 23 days: ok.
    # Day 8: it has 17, not 21: only the 5 fresh units count, 1 short.
    assert dict(short) == {DAY + 8: 1}
    # The 7 units left in the day-25 lot expire unused. The delivery: 20 - 10
    # used on day 12 = 10 left, expiring on day 60, after the horizon.
    assert dict(waste) == {"": 7}


def test_buy_lots_do_not_buy_more_than_one_shelf_life_can_use():
    curve = [{"day": DAY + d, "demand": 10, "needP50": 10 * (d + 1), "needP90": 10 * (d + 1)} for d in range(20)]
    lots = buy_lots(curve, "P1", fresh_life=30, mrsl=21, as_of=DAY, lead_times={"S1|P1": [1, 2, 3]})
    # 30 days of life minus 21 days for the store: one delivery serves 9 due days.
    for lot in lots:
        assert lot["coversTo"] - lot["arriveBy"] <= 8
    assert sum(lot["units"] for lot in lots) == 200
    # Lead time 90th percentile is 3 days: the first need (today) cannot be
    # met before day 3, and those units are reported as late.
    assert lots[0]["arriveBy"] == DAY + 3 and lots[0]["unitsLate"] == 30
    assert lots[0]["orderBy"] == DAY and lots[0]["supplier"] == "S1"


def test_buy_lots_picks_the_supplier_that_can_be_ordered_last():
    curve = [{"day": DAY + 20, "demand": 5, "needP50": 5, "needP90": 5}]
    lots = buy_lots(curve, "P1", 200, 21, DAY, {"S1|P1": [8, 9, 10], "S2|P1": [2, 3, 4], "S3|P1": [30]})
    assert lots[0]["supplier"] == "S2" and lots[0]["orderBy"] == DAY + 16
    assert [o["supplier"] for o in lots[0]["alternatives"]] == ["S1"]


def snapshot():
    return {
        "as_of": DAY,
        "horizon": DAY + 30,
        "mrsl_days": 21,
        "rule": "EDD",
        "bom": {"A": [("P1", 1), ("P2", 1)]},
        "lots": [("P1", DAY + 200, 5), ("P2", DAY + 200, 50)],
        "orders": [{"id": "o1", "placed": DAY - 3, "committed": DAY + 4, "lines": {"A": 5}}],
        "forecast": [{"product": "A", "start": DAY + 7, "days": 7, "qty": 70}],
        "inbound": [
            # Nobody needs this much P2 before it expires: a line to cut.
            {"id": "PO|l1", "kind": "po", "supplier": "S1", "part": "P2", "qty": 40, "base": DAY + 2, "ref": "l1"},
        ],
        "offsets": {"S1": {"po": [0]}},
        "fresh_life": {"P1": 200, "P2": 25},
        "handling": [0],
        "lead_times": {"S1|P1": [2, 3, 4]},
        "unit_cost": {"P1": 2.0, "P2": 1.0},
    }


def test_buy_plan_buys_what_is_missing_cuts_what_expires_and_proves_it():
    r = buy_plan(snapshot(), runs=20, check_runs=20)
    # P1: the 5 on hand go to o1; the plan needs 70 more.
    # P2: the 40 on order arrive on day 2 and expire on day 27. First expiring
    # first, o1 (due day 4) takes 5 of them; the other 35 can only serve due
    # days up to 5 (21 days for the store) and the plan is due from day 7, so
    # they expire unused: cut 35. The 50 on hand serve 50 of the 70 planned:
    # buy 20.
    assert [(b["part"], b["units"]) for b in r["buys"]] == [("P1", 70), ("P2", 20)]
    assert r["buys"][0]["orderBy"] <= DAY + 7 - 4
    assert [(c["ref"], c["cut"]) for c in r["cuts"]] == [("l1", 35)]
    check = r["check"]
    assert check["withBuys"]["basketsOnTime"] > check["now"]["basketsOnTime"]
    assert check["withCuts"]["basketsOnTime"] == check["now"]["basketsOnTime"]
    assert check["withCuts"]["expiredValue"] < check["now"]["expiredValue"]
    assert check["newPurchasesExpired"] == 0


def test_a_cut_to_zero_removes_the_delivery():
    s = snapshot()
    before = simulate(s, runs=5)
    after = simulate(s, runs=5, changes={"qty": {"PO|l1": 0}})
    assert "PO|l1" in before["expiredByInbound"] and "PO|l1" not in after["expiredByInbound"]
