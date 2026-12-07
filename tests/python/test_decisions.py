"""Approved decisions count before SCO shows them (run: python -m pytest tests/python)."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "src", "python"))

from basketodds.buyplan import buy_plan  # noqa: E402
from basketodds.decisions import apply_decisions  # noqa: E402
from test_buyplan import DAY, snapshot  # noqa: E402


def approved(**kw):
    d = {"uid": "A1", "kind": "buy", "status": "approved", "supplier": "S1", "part": "P1", "units": 70,
         "orderBy": DAY + 1, "ref": None, "keep": 0}
    d.update(kw)
    return d


def test_an_approved_buy_is_not_suggested_again():
    before = buy_plan(snapshot(), runs=20, check_runs=5)
    assert ("P1", 70) in [(b["part"], b["units"]) for b in before["buys"]]
    after = buy_plan(apply_decisions(snapshot(), [approved()]), runs=20, check_runs=5)
    assert "P1" not in [b["part"] for b in after["buys"]]
    # And the baskets it pays for are on time with it.
    assert after["check"]["now"]["basketsOnTime"] >= before["check"]["withBuys"]["basketsOnTime"] - 1


def test_an_approved_buy_arrives_after_the_supplier_lead_time_from_its_order_day():
    s = apply_decisions(snapshot(), [approved(orderBy=DAY - 5)])
    item = [i for i in s["inbound"] if i["id"] == "ACT|A1"][0]
    # Order-by day already passed: ordered today, lead times 2 to 4 days.
    assert item["base"] == DAY and item["pool"] == [2, 3, 4] and item["kind"] == "approved"


def test_an_approved_reduction_keeps_only_those_units_and_is_not_suggested_again():
    s = apply_decisions(snapshot(), [approved(uid="R1", kind="reduce", ref="l1", keep=5)])
    assert [i["qty"] for i in s["inbound"] if i["id"] == "PO|l1"] == [5]
    after = buy_plan(s, runs=20, check_runs=5)
    assert after["cuts"] == []


def test_rejected_or_finished_decisions_change_nothing():
    for status in ("rejected", "ordered", "arrived", "done", "cancelled"):
        s = apply_decisions(snapshot(), [approved(status=status)])
        assert s == snapshot()


def test_day_reads_iso_dates_timestamps_and_horolog_numbers():
    import datetime

    from basketodds.source import day
    d = datetime.date(2026, 12, 11).toordinal()
    assert day("2026-12-11") == d and day("2026-12-11 09:00:00") == d and day(67915) == d and day("67915") == d


def test_null_safe_writes_null_for_none():
    from basketodds.store import null_safe
    seen = []
    run = null_safe(lambda sql, *p: seen.append((sql, p)))
    run("INSERT INTO T (a, b, c) VALUES (?, ?, ?)", 1, None, "x")
    run("SELECT ?", 2)
    assert seen == [("INSERT INTO T (a, b, c) VALUES (?, NULL, ?)", (1, "x")), ("SELECT ?", (2,))]
