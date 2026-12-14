"""Tests for the pick list of the next shipping day (run: python -m pytest tests/python)."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "src", "python"))

from basketodds.wave import next_work_day, shortages, wave  # noqa: E402

BOM = {"BASKET": [("COOKIE", 2), ("BOX", 1)]}


def lot(name, item, units, expires, zone="CORE"):
    return {"lot": name, "item": item, "units": units, "expires": expires, "zone": zone}


def order(uid, due, baskets, late=0):
    return {"id": uid, "customer": "Store " + uid, "due": due, "late": late, "lines": {"BASKET": baskets}}


def test_next_work_day_skips_the_weekend():
    assert next_work_day("2026-12-11").isoformat() == "2026-12-14"  # Friday -> Monday
    assert next_work_day("2026-12-14").isoformat() == "2026-12-15"


def test_fefo_and_the_21_day_rule_counted_from_the_shipping_day():
    lots = [lot("late", "COOKIE", 100, "2027-02-01"), lot("soon", "COOKIE", 100, "2027-01-10"),
            lot("too-soon", "COOKIE", 100, "2027-01-03"), lot("box", "BOX", 50, "2028-01-01", "DOCK")]
    w = wave([order("A", "2026-12-14", 10)], BOM, lots, "2026-12-14")
    picks = w["orders"][0]["picks"]
    # 2027-01-03 is 20 days after Monday: never offered. The earliest usable lot goes first.
    assert [(p["lot"], p["take"]) for p in picks if p["item"] == "COOKIE"] == [("soon", 20)]
    assert [(p["lot"], p["zone"], p["take"]) for p in picks if p["item"] == "BOX"] == [("box", "DOCK", 10)]


def test_day_21_itself_is_too_soon_and_a_lot_without_expiry_is_left_out():
    lots = [lot("day21", "COOKIE", 100, "2027-01-04"), lot("day22", "COOKIE", 100, "2027-01-05"),
            lot("none", "COOKIE", 100, None), lot("box", "BOX", 50, "2028-01-01")]
    w = wave([order("A", "2026-12-14", 1)], BOM, lots, "2026-12-14")
    assert [p["lot"] for p in w["orders"][0]["picks"] if p["item"] == "COOKIE"] == ["day22"]


def test_late_is_counted_against_the_shipping_day():
    lots = [lot("a", "COOKIE", 100, "2027-02-01"), lot("box", "BOX", 50, "2028-01-01")]
    w = wave([order("SUN", "2026-12-13", 1), order("MON", "2026-12-14", 1)], BOM, lots, "2026-12-14")
    assert [(o["id"], o["late"]) for o in w["orders"]] == [("SUN", 1), ("MON", 0)]


def test_a_lot_runs_out_and_the_next_one_follows():
    lots = [lot("a", "COOKIE", 15, "2027-01-10"), lot("b", "COOKIE", 100, "2027-02-01"), lot("box", "BOX", 50, "2028-01-01")]
    w = wave([order("A", "2026-12-14", 10)], BOM, lots, "2026-12-14")
    assert [(p["lot"], p["take"]) for p in w["orders"][0]["picks"] if p["item"] == "COOKIE"] == [("a", 15), ("b", 5)]
    assert w["parts"][1]["units"] == 20 and [x["take"] for x in w["parts"][1]["lots"]] == [15, 5]


def test_an_order_ships_whole_or_waits_and_keeps_the_stock_for_the_next():
    lots = [lot("a", "COOKIE", 30, "2027-02-01"), lot("box", "BOX", 50, "2028-01-01")]
    big, small = order("BIG", "2026-12-10", 20, late=1), order("SMALL", "2026-12-14", 5)
    w = wave([small, big], BOM, lots, "2026-12-14")
    rows = {o["id"]: o for o in w["orders"]}
    assert [o["id"] for o in w["orders"]] == ["BIG", "SMALL"]  # late first
    assert not rows["BIG"]["complete"] and rows["BIG"]["picks"] == []
    assert rows["BIG"]["short"] == [{"item": "COOKIE", "units": 10}]
    assert rows["SMALL"]["complete"] and sum(p["take"] for p in rows["SMALL"]["picks"]) == 15


def test_waiting_orders_say_if_the_deliveries_due_by_the_shipping_day_cover_them():
    lots = [lot("a", "COOKIE", 4, "2027-02-01"), lot("box", "BOX", 50, "2028-01-01")]
    orders = [order("A", "2026-12-10", 1, late=1), order("B", "2026-12-11", 3), order("C", "2026-12-12", 5)]
    arr = [{"shipment": "S1", "supplier": "X", "item": "COOKIE", "units": 8, "eta": "2026-12-13"},
           {"shipment": "S2", "supplier": "Y", "item": "BOX", "units": 9, "eta": "2026-12-13"}]
    w = wave(orders, BOM, lots, "2026-12-14", arrivals=arr)
    rows = {o["id"]: o for o in w["orders"]}
    assert rows["A"]["complete"] and not rows["A"]["onArrival"]
    assert rows["B"]["short"] == [{"item": "COOKIE", "units": 4}] and rows["B"]["onArrival"]  # 4 of the 8 arriving
    assert not rows["C"]["onArrival"]  # needs 10 more, 4 left on the truck
    assert [a["shipment"] for a in w["arrivals"]] == ["S1"]  # only what a waiting order misses


def test_never_takes_more_than_the_lot_has_and_a_product_without_recipe_waits():
    lots = [lot("a", "COOKIE", 40, "2027-02-01"), lot("box", "BOX", 20, "2028-01-01")]
    orders = [order(str(i), "2026-12-14", 5) for i in range(5)]
    orders.append({"id": "X", "customer": "", "due": "2026-12-14", "late": 0, "lines": {"UNKNOWN": 1}})
    w = wave(orders, BOM, lots, "2026-12-14")
    taken = {}
    for o in w["orders"]:
        for p in o["picks"]:
            taken[p["lot"]] = taken.get(p["lot"], 0) + p["take"]
    assert taken["a"] <= 40 and taken["box"] <= 20
    assert sum(o["complete"] for o in w["orders"]) == 4
    assert not [o for o in w["orders"] if o["id"] == "X"][0]["complete"]


def test_shortage_calls_the_latest_delivery_and_buys_from_the_quickest_supplier():
    def arrival(uid, committed):
        return {"item": "COOKIE", "shipment": uid, "supplier": "S-" + uid, "units": 30, "committed": committed, "chance": 0.7}
    short = [{"item": "COOKIE", "units": 6}]
    w = {"shipDay": "2026-12-14", "arrivals": [arrival("new", "2026-12-13"), arrival("old", "2026-12-09")],
         "enough": [{"item": "COOKIE", "chance": 0.91}],
         "orders": [{"baskets": 3, "short": short}, {"baskets": 2, "short": short}, {"baskets": 9, "short": []}]}
    (s,) = shortages(w, {"SLOW|COOKIE": [9] * 10, "FAST|COOKIE": [4] * 10, "FAST|BOX": [1]}, {"COOKIE": 2.5})
    assert (s["units"], s["orders"], s["baskets"], s["deliveries"], s["chance"]) == (12, 2, 5, 2, 0.91)
    assert (s["call"]["shipment"], s["call"]["daysLate"]) == ("old", 5)
    assert s["buy"] == {"supplier": "FAST", "arrives": "2026-12-18", "cost": 30.0}


def test_shortage_without_a_delivery_has_no_one_to_call():
    w = {"shipDay": "2026-12-14", "arrivals": [], "enough": [], "orders": [{"baskets": 1, "short": [{"item": "BOX", "units": 1}]}]}
    (s,) = shortages(w, {}, {})
    assert s["chance"] == 0.0 and "call" not in s and "buy" not in s
