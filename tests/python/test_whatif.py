"""Tests for the purchase preview (run: python -m pytest tests/python)."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "src", "python"))
sys.path.insert(0, os.path.dirname(__file__))

from basketodds.whatif import lead_pool, preview, sentence  # noqa: E402
from test_buyplan import DAY, snapshot  # noqa: E402


def test_buying_the_missing_part_in_time_adds_baskets_and_wastes_nothing():
    # P1: 5 on hand, 70 planned from day 7. 70 units ordered today from S1
    # (lead 2 to 4 days) arrive before the plan is due.
    p = preview(snapshot(), "P1", "S1", 70, DAY, runs=20)
    assert p["leadTimesFromSupplier"] is True
    assert p["gain"]["basketsOnTime"] > 0
    assert p["unitsExpiredUnused"] == 0
    assert p["arriveBy90"] <= DAY + 4
    assert p["value"] == 140.0


def test_too_late_a_purchase_gains_nothing():
    # Ordered after the horizon's last due day: nothing it brings is in time.
    p = preview(snapshot(), "P1", "S1", 70, DAY + 30, runs=20)
    assert p["gain"]["basketsOnTime"] == 0


def test_buying_more_than_can_be_used_shows_the_waste():
    # P2 lasts 25 days: 500 units cannot all be used before they expire.
    p = preview(snapshot(), "P2", "S1", 500, DAY, runs=20)
    assert p["unitsExpiredUnused"] > 0
    assert p["gain"]["expiredValue"] > 0


def test_a_supplier_without_history_borrows_the_part_lead_times():
    pool, own = lead_pool(snapshot(), "S9", "P1")
    assert (pool, own) == ([2, 3, 4], False)
    p = preview(snapshot(), "P1", "S9", 70, DAY, runs=5)
    assert "never delivered this part" in sentence(p)
