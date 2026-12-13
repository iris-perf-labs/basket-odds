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
        ship("h1", "S", 0, 1, 1),     # took 1 day, known from day 1
        ship("h2", "S", 0, 2, 4),     # took 4 days, known from day 4
        ship("q", "S", 3, 5, 5),      # the question: left on day 3, 2 days to its ETA
    ]
    points, _ = arrival_backtest(shipments, D + 3, D + 6)
    by_cutoff = {p["cutoff"] - D: p for p in points if p["id"] == "q"}
    # Day 3: h1 took 1 day; h2 (at least 4 days) and q itself (at least 1) are on the
    # road: one of three took 1 day, so about a third is the chance by the ETA.
    assert round(by_cutoff[3]["chance"], 2) == 0.33
    # Day 4: h2 took 4 days, and q has at least 2 to go: only 4 is left, too late.
    assert by_cutoff[4]["chance"] == 0
    # Shipments that are not asked: h2 on day 3 has an ETA already past.
    assert all(p["id"] == "q" for p in points)
    assert all(p["outcome"] == 1 for p in points)


def test_a_delivery_not_arrived_only_keeps_the_days_it_can_still_take():
    shipments = [ship("h%d" % i, "S", 0, 1, d) for i, d in enumerate((1, 3, 3, 5))] + [ship("q", "S", 4, 7, 8)]
    # On day 5 the trips took 1, 3, 3 and 5 days. q left on day 4 and is not here:
    # at least 2 days, so 3, 3 or 5. Its ETA allows 3: 2 of 3.
    points, _ = arrival_backtest(shipments, D + 5, D + 7)
    assert round([p["chance"] for p in points if p["id"] == "q"][0], 2) == 0.67


def test_each_supplier_share_is_kept_as_a_second_yardstick():
    shipments = [ship("a", "A", 0, 1, 1), ship("b", "B", 0, 1, 2), ship("q", "A", 2, 4, 4)]
    points, summary = arrival_backtest(shipments, D + 3, D + 5)
    q = [p for p in points if p["id"] == "q"][0]
    assert (q["base"], q["baseSupplier"]) == (0.5, 1)
    assert summary["brierSupplier"] == 0 and summary["brierHindsight"] == 0


def test_scores():
    pts = [{"id": 1, "cutoff": 1, "chance": 0.8, "base": 0.5, "outcome": 1},
           {"id": 2, "cutoff": 1, "chance": 0.2, "base": 0.5, "outcome": 0}]
    s = summarize(pts)
    assert s["brier"] == 0.04 and s["brierBase"] == 0.25 and s["skill"] == 0.84
    assert [b["cameTrue"] for b in s["bands"]] == [0.0, 1.0]
