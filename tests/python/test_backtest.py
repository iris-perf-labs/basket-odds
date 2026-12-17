"""Tests for the delivery backtest (run: python -m pytest tests/python)."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "src", "python"))

from basketodds.backtest import arrival_backtest, held_out, miss_bound, summarize, window_backtest  # noqa: E402

D = 1000


def ship(i, supplier, shipped, eta, arrived):
    return {"id": i, "supplier": supplier, "shipped": D + shipped, "eta": D + eta,
            "arrived": None if arrived is None else D + arrived}


def test_only_what_was_known_on_the_cutoff_is_used():
    shipments = [
        ship("h1", "S", 0, 1, 2),     # took 2 days, known from day 2
        ship("h2", "S", 0, 2, 4),     # took 4 days, known from day 4
        ship("q", "S", 3, 5, 5),      # the question: left on day 3, 2 days to its ETA
    ]
    points, _ = arrival_backtest(shipments, D + 3, D + 6)
    by_cutoff = {p["cutoff"] - D: p for p in points if p["id"] == "q"}
    # Day 3: h1 took 2 days, h2 is on the road for at least 4: one of two takes 2 days,
    # in time for q. h2 counts as the longest trip and another one, 4 days: too late.
    assert by_cutoff[3]["chance"] == 0.5
    # Day 4: h2 took 4 days, and q itself is still out after 2: one of three takes 2.
    assert round(by_cutoff[4]["chance"], 2) == 0.33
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


def test_the_next_working_day_question_asks_the_overdue_trucks_too():
    past = [ship("h%d" % i, "S", 0, 1, d) for i, d in enumerate((1, 2, 3, 4))]
    late = ship("late", "S", 3, 4, 6)     # past its ETA on day 4, here on day 6
    due = ship("due", "S", 4, 7, 9)       # not due on day 4, not here by day 7
    r = window_backtest(past + [late, due], {"late": {"P"}, "due": {"P"}}, D + 4, D + 7, 3)
    assert r["every"]["questions"] == 2 and r["overdue"]["questions"] == 1
    assert r["every"]["cameTrue"] == 0.5 and r["overdue"]["cameTrue"] == 1
    # One of the two is enough for the part, so its chance is at least the best of them.
    assert r["anyOfPart"]["questions"] == 1 and r["anyOfPart"]["cameTrue"] == 1 and r["anyOfPart"]["most"] == 2
    assert r["anyOfPart"]["meanChance"] >= r["overdue"]["meanChance"]
    # Each answer must be known today: no morning is asked past the last one that leaves 3 days.
    assert r["cutoffs"] == 1


def test_a_saturated_count_gives_only_a_bound():
    # None missed in n: about 3 / n (the rule of three); some missed: above the share missed.
    assert abs(miss_bound(224, 0) - 0.0133) < 0.0005 and abs(miss_bound(80, 0) - 0.0368) < 0.0005
    assert miss_bound(100, 5) > 0.05 and miss_bound(0, 0) is None


def test_the_held_out_mornings_never_learn_from_themselves():
    # Learned on the middle morning (day 5 of 0..10): trips of 2 days. After it, every truck
    # takes 6 days; a replay that kept learning would follow, the held-out one must not.
    early = [ship("e%d" % i, "S", 0, 2, 2) for i in range(4)]
    slow = [ship("s%d" % i, "S", 5 + i, 7 + i, 11 + i) for i in range(4)]
    r = held_out(early + slow, {}, D, D + 10, 3)
    assert r["learnedOn"] == D + 5 and r["firstMorning"] == D + 6 and r["cutoffs"] == 4
    # Frozen on 2-day trips, it said these would be on time; none was.
    assert r["questions"] > 0 and r["brier"] > 0.5
