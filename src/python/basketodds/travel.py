"""How long a supplier's shipments travel, from the day they leave.

The contest history shows that the trip takes about three days whatever the ETA
says: an ETA one day after shipping is met 21% of the time, one six days after
99%. So a shipment's arrival is drawn from the days its supplier's shipments
take from shipping to the dock, not from "ETA plus a past delay".

Counting only the shipments that arrived would make the trips look shorter than
they are, because the slow ones are still on the road. Each shipment still
travelling therefore counts as "at least this many days" (Kaplan-Meier).

No delivery in the history took more than a week, yet some trucks have been out
longer. The history cannot say when those come, and it must not call the latest
trucks the most certain ones. They are drawn as if the trip started over.
"""

from collections import Counter, namedtuple

POOL_SIZE = 400

# pool: days from shipping to the dock, equally likely. arrived: the days of the
# deliveries that did arrive, for a trip that starts over. longest: the longest of them.
Trips = namedtuple("Trips", "pool arrived longest")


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
    # What is left travels longer than any delivery did: the longest trip, then another one.
    longest = max(seen)
    steps += [(longest + days, alive * seen[days] / len(arrived)) for days in sorted(seen)]
    pool, upto = [], 0.0
    for days, share in steps:
        upto += share
        pool += [days] * (int(round(upto * size)) - len(pool))
    return pool


def supplier_travel(shipments, as_of):
    """{supplier: Trips} from dicts with supplier, shipped and arrived (None on the
    road). A shipment on the road can still arrive on as_of itself."""
    arrived, waiting = {}, {}
    for s in shipments:
        if s["shipped"] is None:
            continue
        if s["arrived"] is not None:
            arrived.setdefault(s["supplier"], []).append(s["arrived"] - s["shipped"])
        else:
            waiting.setdefault(s["supplier"], []).append(max(0, as_of - s["shipped"]))
    return {k: Trips(travel_pool(v, waiting.get(k, [])), sorted(v), max(v)) for k, v in arrived.items()}


def delays(trips, shipped, eta, as_of):
    """The arrivals a shipment can have, as days before or after the ETA, the form the
    simulation draws. On the road longer than any delivery took: a new trip from as_of."""
    if as_of - shipped > trips.longest:
        return [as_of + d - eta for d in trips.arrived]
    return [shipped + d - eta for d in trips.pool]


def chance_by(draws, base, day):
    """Share of the arrivals a shipment can still draw that are on the dock by a day."""
    return sum(1 for d in draws if base + d <= day) / len(draws) if draws else None


def chance_enough(shipments, need):
    """Chance that the shipments arriving bring at least `need` units, from (units, chance,
    truck) triples, drawn as in the simulation (same_luck): the lines of one truck come
    together, different trucks each on their own luck."""
    groups = {}
    for s in shipments:
        units, chance = s[0], s[1]
        groups.setdefault(s[2] if len(s) > 2 else object(), []).append((units, chance))
    odds = {0: 1.0}  # units so far, capped at need -> chance
    for trucks in groups.values():
        # One draw u for the supplier: a truck is here when u falls under its chance, so the
        # likelier trucks come first and a truck is never here while a likelier one is not.
        trucks.sort(key=lambda t: -t[1])
        came, steps = 0, []
        for i, (units, chance) in enumerate(trucks):
            nxt_chance = trucks[i + 1][1] if i + 1 < len(trucks) else 0.0
            came += units
            steps.append((came, chance - nxt_chance))
        steps.append((0, 1.0 - trucks[0][1]))
        nxt = {}
        for have, p in odds.items():
            for units, q in steps:
                if q > 0:
                    got = min(need, have + units)
                    nxt[got] = nxt.get(got, 0.0) + p * q
        odds = nxt
    return odds.get(need, 0.0)


def same_luck(rng, cache, truck):
    """The one draw (0 to 1) a truck has in a simulated future: every part it carries comes
    on the same day. Different trucks draw on their own, of one supplier too: in the contest
    history two trucks of one supplier missed the day together no more often than two trucks
    of different suppliers (backtest.py, same_supplier)."""
    if truck not in cache:
        cache[truck] = rng.random()
    return cache[truck]
