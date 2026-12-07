"""Tests for the delivery backtest (run: python -m pytest tests/python)."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "src", "python"))

from basketodds.backtest import arrival_backtest, summarize  # noqa: E402

D = 1000


def ship(i, supplier, shipped, eta, arrived):
    return {"id": i, "supplier": supplier, "shipped": D + shipped, "eta": D + eta,
            "arrived": None if arrived is None else D + arrived}


def test_only_what_was_known_on_the_cutoff_is_used():
    shipments = [
        ship("h1", "S", 0, 1, 1),     # on time, known from day 1
        ship("h2", "S", 0, 2, 4),     # 2 days late, known from day 4
        ship("q", "S", 2, 5, 5),      # the question: in transit from day 2, ETA day 5
    ]
    points, _ = arrival_backtest(shipments, D + 2, D + 6)
    by_cutoff = {p["cutoff"] - D: p for p in points if p["id"] == "q"}
    # Day 2 and 3: only h1 is known (h2 still travelling): 100% on time.
    assert by_cutoff[2]["chance"] == 1 and by_cutoff[3]["chance"] == 1
    # Day 4: h2 arrived 2 days late: one of two on time.
    assert by_cutoff[4]["chance"] == 0.5
    # Shipments that are not asked: h2 on days 2-3 has an ETA already past.
    assert all(p["id"] == "q" for p in points)
    assert all(p["outcome"] == 1 for p in points)


def test_a_delivery_not_arrived_only_keeps_delays_it_can_still_have():
    shipments = [ship("h%d" % d, "S", 0, 1, 1 + d) for d in (0, 0, 3)] + [ship("q", "S", 4, 6, 8)]
    # On day 5 the history is 0, 0, +3 days. q's ETA is day 6, so every delay
    # is still possible: 2 of 3 on time.
    points, _ = arrival_backtest(shipments, D + 5, D + 6)
    assert [round(p["chance"], 3) for p in points if p["id"] == "q"] == [0.667]


def test_scores():
    pts = [{"id": 1, "cutoff": 1, "chance": 0.8, "base": 0.5, "outcome": 1},
           {"id": 2, "cutoff": 1, "chance": 0.2, "base": 0.5, "outcome": 0}]
    s = summarize(pts)
    assert s["brier"] == 0.04 and s["brierBase"] == 0.25 and s["skill"] == 0.84
    assert [b["cameTrue"] for b in s["bands"]] == [0.0, 1.0]
