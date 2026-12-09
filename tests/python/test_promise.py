"""Order promising (run: python -m pytest tests/python)."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "src", "python"))

from basketodds.odds import simulate  # noqa: E402
from basketodds.promise import NEW, _new_order, promise_check  # noqa: E402
from test_odds import DAY, snapshot  # noqa: E402


def test_promise_that_fits_takes_nothing_from_accepted_orders():
    # P1 = 4 units: o1 and o2 take 2 each; a new B basket needs only P2, which is plentiful.
    r = promise_check(snapshot(), "C1", "B", 3, DAY + 4, runs=5)
    assert r["chance"] == 1 and r["harmed"] == [] and r["canPromise"]


def test_promise_due_first_takes_the_parts_of_a_later_order():
    # A new A basket due on day 4 goes ahead of o1 and o2 (earliest committed day first)
    # and takes 2 of the 4 units of P1: o2 now waits for the shipment on day 10.
    r = promise_check(snapshot(), "C1", "A", 1, DAY + 4, runs=5)
    assert r["chance"] == 1
    assert [h["order"] for h in r["harmed"]] == ["o2"]
    assert r["harmed"][0]["before"] == 1 and r["harmed"][0]["after"] == 0
    assert not r["canPromise"] and "1 accepted order" in r["why"]


def test_promise_due_last_waits_and_harms_nobody():
    # Due after every accepted order: it gets P1 only from the shipment on day 10.
    r = promise_check(snapshot(), "C1", "A", 1, DAY + 12, runs=5)
    assert r["harmed"] == [] and r["chance"] == 1 and r["canPromise"]


def test_promise_too_soon_cannot_be_made():
    r = promise_check(snapshot(), "C1", "A", 1, DAY + 8, runs=5)
    assert r["chance"] == 0 and not r["canPromise"] and "under 90%" in r["why"]


def test_new_order_does_not_change_the_luck_of_accepted_orders():
    # Random handling delays: the accepted orders draw the same delays with or without
    # a new order, which draws from its own stream.
    s = snapshot(handling=[0, 1, 2, 3])
    base = simulate(s, runs=50, seed=7, with_plan=False)
    s2 = dict(s, orders=s["orders"] + [_new_order(s, "C1", "B", 1, DAY + 30)])
    after = simulate(s2, runs=50, seed=7, with_plan=False)
    before = {o["id"]: (o["pOnTime"], o["shipP50"], o["shipP90"]) for o in base["orders"]}
    for o in after["orders"]:
        if o["id"] != NEW:
            assert (o["pOnTime"], o["shipP50"], o["shipP90"]) == before[o["id"]]


def test_past_day_is_refused():
    try:
        promise_check(snapshot(), "C1", "B", 1, DAY - 1, runs=3)
    except ValueError:
        return
    raise AssertionError("a committed day in the past must be refused")


def test_recheck_finds_the_order_and_says_when_it_is_gone():
    from basketodds.promise import recheck
    s = snapshot()
    r = recheck(s, "o3", runs=5)
    # o3 (day 7) waits for the shipment on day 10 with or without the check.
    assert r["chance"] == 0
    assert recheck(s, "missing", runs=5) is None


def test_cached_check_is_the_same_answer():
    class Memo(dict):
        def set(self, k, v):
            self[k] = v
    memo = Memo()
    first = promise_check(snapshot(), "C1", "A", 1, DAY + 4, runs=5, cache=memo)
    assert any(k.startswith("base|") for k in memo)
    again = promise_check(snapshot(), "C1", "A", 1, DAY + 4, runs=5, cache=memo)
    assert first == again
    # Other data, other key: a cached answer never stands for changed data.
    other = promise_check(snapshot(lots=[("P1", DAY + 100, 40), ("P2", DAY + 100, 10)]), "C1", "A", 1, DAY + 4, runs=5, cache=memo)
    assert other["harmed"] == [] and len([k for k in memo if k.startswith("base|")]) == 2


def test_fingerprint_ignores_row_order():
    from basketodds.promise import fingerprint
    s = snapshot()
    assert fingerprint(s) == fingerprint(dict(s, orders=list(reversed(s["orders"]))))
    assert fingerprint(s) != fingerprint(snapshot(handling=[0, 1]))


def test_store_does_not_change_the_odds():
    a = promise_check(snapshot(), "C1", "A", 1, DAY + 4, runs=5)
    b = promise_check(snapshot(), "C2", "A", 1, DAY + 4, runs=5)
    assert (a["chance"], a["chanceShips"], a["harmed"]) == (b["chance"], b["chanceShips"], b["harmed"])
