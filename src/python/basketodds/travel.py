"""How long a supplier's shipments travel, from the day they leave.

The contest history shows that the trip takes about three days whatever the ETA
says: an ETA one day after shipping is met 21% of the time, one six days after
99%. So a shipment's arrival is drawn from the days its supplier's shipments
take from shipping to the dock, not from "ETA plus a past delay".

Counting only the shipments that arrived would make the trips look shorter than
they are, because the slow ones are still on the road. Each shipment still
travelling therefore counts as "at least this many days" (Kaplan-Meier).
"""

from collections import Counter

POOL_SIZE = 400


def travel_pool(arrived, waiting, size=POOL_SIZE):
    """Days from shipping to the dock as a list of `size` equally likely values.

    arrived: days each delivered shipment took. waiting: for each shipment still
    on the road, the fewest days it can still take. Empty without deliveries."""
    if not arrived:
        return []
    seen = Counter(arrived)
    alive, steps = 1.0, []
    for days in sorted(seen):
        at_risk = sum(n for d, n in seen.items() if d >= days) + sum(1 for w in waiting if w >= days)
        gone = alive * seen[days] / at_risk
        steps.append((days, gone))
        alive -= gone
    # What is left is on the road longer than any delivery took: the longest known time.
    longest = max([max(seen)] + list(waiting))
    steps.append((longest, alive))
    pool, upto = [], 0.0
    for days, share in steps:
        upto += share
        pool += [days] * (int(round(upto * size)) - len(pool))
    return pool


def supplier_travel(shipments, as_of):
    """{supplier: pool} from dicts with supplier, shipped and arrived (None on the
    road). A shipment on the road can still arrive on as_of itself."""
    arrived, waiting = {}, {}
    for s in shipments:
        if s["shipped"] is None:
            continue
        if s["arrived"] is not None:
            arrived.setdefault(s["supplier"], []).append(s["arrived"] - s["shipped"])
        else:
            waiting.setdefault(s["supplier"], []).append(max(0, as_of - s["shipped"]))
    return {k: travel_pool(v, waiting.get(k, [])) for k, v in arrived.items()}


def delays(pool, shipped, eta):
    """The pool as days before or after the ETA, the form the simulation draws."""
    return [shipped + d - eta for d in pool]
