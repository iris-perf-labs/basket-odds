"""Tests for the travel times (run: python -m pytest tests/python)."""

import os
import sys
from collections import Counter

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "src", "python"))

from basketodds.odds import _eligible_offsets  # noqa: E402
from basketodds.travel import delays, supplier_travel, travel_pool  # noqa: E402


def shares(pool):
    return {d: n / len(pool) for d, n in Counter(pool).items()}


def test_with_nothing_on_the_road_the_pool_is_the_past():
    assert shares(travel_pool([1, 3, 3, 5], [])) == {1: 0.25, 3: 0.5, 5: 0.25}


def test_shipments_on_the_road_make_the_trips_longer():
    # 2 arrived after 1 day, 2 are on the road with at least 2 days: half took 1.
    assert shares(travel_pool([1, 1], [2, 2])) == {1: 0.5, 2: 0.5}
    # One on the road for at least 2 days: its share goes to the 3-day trips.
    assert shares(travel_pool([1, 3], [2])) == {1: 0.3325, 3: 0.6675}


def test_no_delivery_gives_no_pool_and_the_pool_has_its_size():
    assert travel_pool([], [3]) == []
    assert len(travel_pool([1, 2, 2, 4, 6, 7, 7], [0, 1, 5, 9], size=400)) == 400


def test_each_supplier_has_its_own_trips():
    t = supplier_travel([{"supplier": "A", "shipped": 10, "arrived": 12},
                         {"supplier": "B", "shipped": 10, "arrived": 15},
                         {"supplier": "C", "shipped": 14, "arrived": None}], 15)
    assert set(t["A"]) == {2} and set(t["B"]) == {5} and "C" not in t


def test_the_eta_does_not_move_the_arrival():
    # Shipped on day 100, trips of 2 to 4 days, today is day 101.
    for eta in (101, 110):
        ok, _ = _eligible_offsets({"supplier": "A", "kind": "transit", "base": eta,
                                   "pool": delays([2, 3, 4], 100, eta)}, {}, 101)
        assert [eta + d for d in ok] == [102, 103, 104]
