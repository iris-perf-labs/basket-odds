"""Tests for the travel times (run: python -m pytest tests/python)."""

import os
import sys
from collections import Counter

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "src", "python"))

from basketodds.odds import _eligible_offsets  # noqa: E402
from basketodds.travel import Trips, chance_by, chance_enough, delays, supplier_travel, travel_pool  # noqa: E402


def shares(pool):
    return {d: n / len(pool) for d, n in Counter(pool).items()}


def test_with_nothing_on_the_road_the_pool_is_the_past():
    assert shares(travel_pool([1, 3, 3, 5], [])) == {1: 0.25, 3: 0.5, 5: 0.25}


def test_shipments_on_the_road_make_the_trips_longer():
    # 2 arrived after 1 day, 2 are on the road with at least 2 days: half took 1.
    # The other half takes longer than any delivery did: the longest trip (1) and another one (1).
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
    assert set(t["A"].pool) == {2} and set(t["B"].pool) == {5} and "C" not in t


def test_the_eta_does_not_move_the_arrival():
    # Shipped on day 100, trips of 2 to 4 days, today is day 101.
    for eta in (101, 110):
        ok, _ = _eligible_offsets({"supplier": "A", "kind": "transit", "base": eta,
                                   "pool": delays(Trips([2, 3, 4], [2, 3, 4], 4), 100, eta, 101)}, {}, 101)
        assert [eta + d for d in ok] == [102, 103, 104]


def test_the_latest_truck_is_not_the_most_certain_one():
    # Trips take 2 to 4 days. One truck left 3 days ago, the other 9: longer than any delivery took.
    trips = Trips([2, 3, 4], [2, 3, 4], 4)
    chance = {}
    for out in (3, 9):
        shipped, eta = 100 - out, 99
        ok, _ = _eligible_offsets({"supplier": "A", "kind": "transit", "base": eta,
                                   "pool": delays(trips, shipped, eta, 100)}, {}, 100)
        chance[out] = chance_by(ok, eta, 102)
    assert chance[3] == 1.0
    assert abs(chance[9] - 1 / 3) < 1e-9  # its trip starts over: 2 days in 1 of 3


def test_chance_by_a_day_is_the_share_of_the_arrivals_left():
    # ETA day 10, arrivals 1 day before to 2 after: 2 of 4 are in by day 10.
    assert chance_by([-1, 0, 1, 2], 10, 10) == 0.5
    assert chance_by([], 10, 10) is None


def test_chance_enough_needs_the_units_not_the_trucks():
    # Any of two trucks is enough: only both missing fails.
    assert abs(chance_enough([(100, 0.5), (60, 0.5)], 50) - 0.75) < 1e-9
    # Both are needed.
    assert abs(chance_enough([(30, 0.5), (30, 0.5)], 50) - 0.25) < 1e-9
    assert chance_enough([], 50) == 0.0
    assert chance_enough([(10, 1.0)], 50) == 0.0


def test_the_lines_of_one_truck_come_together():
    # Two trucks at 50% each: 75% that one comes. Two lines of one truck: 50%, they come together.
    assert abs(chance_enough([(10, 0.5, "T1"), (10, 0.5, "T2")], 10) - 0.75) < 1e-9
    assert abs(chance_enough([(10, 0.5, "T1"), (10, 0.5, "T1")], 10) - 0.5) < 1e-9
    # Lines of one truck with different chances (never in the app, kept consistent): nested.
    two = [(10, 0.9, "T1"), (10, 0.6, "T1")]
    assert abs(chance_enough(two, 10) - 0.9) < 1e-9 and abs(chance_enough(two, 20) - 0.6) < 1e-9


def test_same_luck_is_one_draw_per_truck():
    import random
    from basketodds.travel import same_luck
    rng, luck = random.Random(1), {}
    a, b, c = same_luck(rng, luck, "S1"), same_luck(rng, luck, "S1"), same_luck(rng, luck, "S2")
    assert a == b and a != c and 0 <= a < 1
