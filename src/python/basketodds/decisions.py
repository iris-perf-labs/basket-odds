"""Decisions already approved in Basket Odds that SCO does not show yet.

The engine reads SCO, but between "approved here" and "ordered in SCO" there
are days in which a planner could buy the same thing twice. So:

  buy, approved, not yet matched to an SCO purchase order line:
      counted as a delivery on the way. It is ordered on its order-by day
      (today if that has passed) and arrives after a lead time drawn from the
      supplier's past for the part. Once matched to a purchase order line,
      SCO has it and this stops counting (it would count twice).
  reduce, approved, not yet done in SCO:
      the open purchase order line counts only the units to keep.

Everything else (expedite, discard) changes nothing in the simulation until
SCO shows it: those are requests, not facts.
"""


def apply_decisions(snapshot, decisions):
    """decisions: dicts with uid, kind, status, supplier, part, units,
    orderBy (day or None), ref (purchase order line uid for reduce), keep."""
    as_of = snapshot["as_of"]
    lead = snapshot.get("lead_times", {})
    keep = {}
    for d in decisions:
        if d["status"] != "approved":
            continue
        if d["kind"] == "buy":
            pool = lead.get("%s|%s" % (d["supplier"], d["part"])) or \
                [x for k, v in sorted(lead.items()) if k.endswith("|" + d["part"]) for x in v] or [0]
            snapshot["inbound"].append({
                "id": "ACT|%s" % d["uid"], "kind": "approved", "supplier": d["supplier"], "part": d["part"],
                "qty": int(d["units"]), "base": max(d["orderBy"] or as_of, as_of), "pool": sorted(pool),
                "ref": d["uid"]})
        elif d["kind"] == "reduce":
            keep["PO|%s" % d["ref"]] = int(d["keep"])
    for item in snapshot["inbound"]:
        if item["id"] in keep:
            item["qty"] = min(item["qty"], keep[item["id"]])
    snapshot["inbound"] = [i for i in snapshot["inbound"] if i["qty"] > 0]
    return snapshot
