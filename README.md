# Basket Odds

**What are the odds each holiday basket ships on time, and what should Sam do today to raise them?**

![Today in Basket Odds: the day in one sentence, the warehouse dashboard and the day's list, each line saying what its tick does](docs/img/today.png)

**Online demo:** coming soon. **Video:** coming soon. Until then, one command runs it all: see
[Run it](#run-it).

## TL;DR

- **The morning, answered.** 117 of 140 store orders can ship Monday; the other 23 wait for 50
  Candy Canes that are already on their way. Sam gets the day as a list, hour by hour.
- **The season, answered.** As things are, about 5,400 of 10,341 baskets would ship on time. With
  the ten purchases the app suggests (about $80,000), about 9,500 would.
- **Can I promise this order?** Pick a basket, a quantity and a day: the app gives the chance, what
  to buy and by when, and refuses if an order already accepted would pay for it. Accepted, it
  becomes a real sales order in InterSystems Supply Chain Orchestrator (SCO).
- **Odds you can check.** We replayed 16 past mornings with only what was known then. Deliveries
  given 90% or more (99% on average) came on time 96% of the time, and the error is 33% lower than
  with the usual on-time share.

How: every morning a simulation plays the season 500 times from the SCO data (how long each
supplier's trucks take, shelf life, purchase orders on the way, baskets exploded into parts). Every
suggestion is measured before Sam acts, approved by a person, kept in an audit trail and opened as
an SCO issue.

## Monday morning in 2 minutes

Run it (next section), sign in as `sam`, then:

1. **Today.** One sentence answers the morning: "117 of 140 store orders can ship Monday. The
   other 23 ship once 50 Candy Canes (12 ct) come in at the dock". A second line looks at the whole
   season and says how often the odds came true in the past. Below it, the Task 1 to 4 KPIs and the
   day's list by the hour, from the dock at 07:30 to the kit bench. Each line says what its tick
   writes. The "2-minute tour" bar walks you through the steps below.
2. **Work the list.** Mark a delivery "Here" at the dock and the 23 waiting orders join the pick
   list. Open "Purchase decisions (10:00)": why each purchase, from which supplier, by when, what
   it is worth. Approve it: it goes to History and to an SCO issue, and the next run counts it as
   on the way, so it is never suggested twice.
3. **Promise an order.** Pick a basket, a quantity and a day: the chance with what is in stock and
   on order, the chance if Sam buys, and what to order, from whom and on which day, with the shelf
   life left on the day and the dock humidity when it lands. "Check and promise" runs the new order
   against every accepted store order on the same futures; if one of them would lose 5 points or
   more, it is refused. Promised, it becomes an SCO sales order, checked every morning.
4. **Humidity.** The humid spells per zone, the lots each one exposes and the SCO issue it opened.
   SCO's own issue analysis carries our recommendation and the options we weighed, saved as SCO
   action scenarios with their cost, baskets still late and feasibility.
5. **Proof and History.** The backtest (the chance given against what really happened) and every
   decision with who, when and why, each one undoable.

![The simulator: chance without buying, chance if you buy, and what to order](docs/img/simulator.png)

## Run it

You need Docker with a recent Compose (tested with Docker 29 and Compose v5.1), about 4 GB of free memory for the container and about 10 GB of free
disk (the SCO image alone is 5.7 GB). The first build downloads the SCO image and the contest
dataset (pinned commit, checked by SHA-256), runs the first simulation and checks itself: about 10
minutes after the download. After that everything runs offline.

```sh
git clone https://github.com/iris-perf-labs/basket-odds.git
cd basket-odds
docker compose up -d --build
sh scripts/smoke.sh         # waits for the app, then prints SMOKE: OK
```

No setup file needed. The sign-in page offers the two demo accounts: click `sam` (approves) or
`viewer` (reads only) and it fills in the user and the password (`holiday-demo`). The factory
`SYS` password does not survive the build: the Management Portal users get a random password.
To choose your own passwords, copy `.env.example` to `.env` before the build. The ports listen on
127.0.0.1 only and the sign-in is HTTP Basic without TLS: keep it that way. Port 52773 taken
by another IRIS? Run `WEB_PORT=52780 docker compose up -d` (and use that port in the links below). On Windows, run
the smoke test from Git Bash or WSL.

- The app: http://localhost:52773/basketodds/app/index.html
- API documentation you can run: http://localhost:52773/basketodds/api-docs/index.html (the same
  description for Postman or Swagger UI is `/api/basketodds/v1/openapi.json`)
- Management Portal: http://localhost:52773/csp/sys/UtilHome.csp (`SuperUser`; the password is in
  the container: `docker exec basket-odds cat /home/irisowner/app/admin-password.txt`)
- SCO dashboard: Management Portal, namespace `SC`, Analytics > User Portal, folder Basket Odds

## For judges: where to look

| Criterion | Where to see it |
|---|---|
| Complexity | A Monte Carlo engine in plain Python ([src/python/basketodds](src/python/basketodds)) run inside IRIS with Embedded Python ([Engine/Odds.cls](src/BasketOdds/Engine/Odds.cls)); a rolling-origin backtest ([Engine/Backtest.cls](src/BasketOdds/Engine/Backtest.cls)); a BPL decision tree inside SCO's issue analysis ([SCO/AnalysisProcess.cls](src/BasketOdds/SCO/AnalysisProcess.cls)) that saves the options it weighed as SCO action scenarios, each with its cost, baskets still late and feasibility ([SCO/AnalysisContext.cls](src/BasketOdds/SCO/AnalysisContext.cls); the scenario table is an SCO internal class, so a new SCO version may need a look) |
| Applicability | The four contest tasks, each with its code (next section), and a buyer's daily routine: what to buy, cut, rush or move, measured before it is approved |
| Usability | The app ([src/web/app](src/web/app)), plain HTML and JavaScript on the REST API with no build step; a 2-minute tour; a "?" on every number that says what it means and how it is computed; works on a phone |
| Clarity | One page of choices and their reasons (below); the build diary with every decision ([docs/DIARIO.md](docs/DIARIO.md), in Portuguese) |
| Developer experience | One `docker compose up`; a build that checks itself and fails if a number does not match; over 80 smoke checks; pytest; an OpenAPI description that cannot drift from the routes |
| Trust | Approvals with a required note for checks, undo, and an audit trail kept field by field that cannot be edited ([Engine/Actions.cls](src/BasketOdds/Engine/Actions.cls)) |

Other places worth a look: REST routes in [API/REST.cls](src/BasketOdds/API/REST.cls), each one
described in [API/Docs.cls](src/BasketOdds/API/Docs.cls); data health rules in
[Engine/Health.cls](src/BasketOdds/Engine/Health.cls); a purchase changed or planned by hand and
measured before saving in [whatif.py](src/python/basketodds/whatif.py); the installer and its
checks in [src/BasketOdds/Setup](src/BasketOdds/Setup).

## The four contest tasks

1. **Supplier on-time KPI.** A cube on SCO supply shipments
   ([Cube/SupplierDelivery.cls](src/BasketOdds/Cube/SupplierDelivery.cls)) and two Business KPIs,
   on time against the requested date and against the committed date
   ([Setup/KPIs.cls](src/BasketOdds/Setup/KPIs.cls)). In the app: **Suppliers** (Task 1).
2. **Next lot API.** `GET /api/basketodds/v1/lots/next?item=` picks the first-expiring lot, skipping
   expired lots and lots that do not have more than 21 days left: one that expires on day 21 itself
   is too soon ([API/Lots.cls](src/BasketOdds/API/Lots.cls)).
   In the app: **Stock and lots** (Task 2).
3. **Humidity.** The Open-Meteo forecast for Harrisburg, PA comes in through an SCO Data
   Integration pipeline ([src/BasketOdds/DI](src/BasketOdds/DI)), is estimated per warehouse zone,
   feeds a Business KPI and opens one SCO issue per humid spell, with the lots it exposes and what
   to do ([Humidity/Assess.cls](src/BasketOdds/Humidity/Assess.cls)). In the app: **Humidity**
   (Task 3).
4. **Dashboard.** A "Basket Odds" dashboard in the SCO analytics User Portal, built by the
   installer: late store orders, supplier on-time, shelf life, revenue by product and zone
   humidity, plus the `LateStoreOrders` and `StockNotStoreReady` (stock expiring before it can
   reach a store) KPIs. Details: [docs/DASHBOARD.md](docs/DASHBOARD.md). In the app: the
   warehouse dashboard on **Today** (Task 4), with a link to the SCO dashboard.

## How we know the numbers are right

- **Backtest.** Every day from Nov 25 to Dec 10, the engine knew only the deliveries that had
  arrived by then and gave each shipment in transit its chance; the real arrival said yes or no.
  3,092 questions on 1,386 shipments. Brier score (0 is perfect):

  | Forecast | Brier score |
  |---|---|
  | Basket Odds | **0.180** |
  | Best single number for everyone, known only afterwards | 0.243 |
  | Each supplier's own on-time share so far | 0.269 |
  | On-time share of all deliveries so far | 0.269 |

- **What the backtest changed.** Our first version added a past delay to the ETA. It scored 0.207,
  and when it said 96%, 77% came true. The backtest showed why: an ETA one day after shipping is
  met 21% of the time, one six days after 99%, because a trip takes about three days either way.
  Now the engine counts days on the road, the trucks still travelling included
  ([travel.py](src/python/basketodds/travel.py)): when it says 99%, 96% comes true. Lower down it
  is still too cautious (25% given, 37% came true at the furthest point).
- **The build checks itself.** 21 groups of checks run on every build and fail it if a number is
  off: loaded row counts, KPI values recomputed by SQL, odds against their own run summary,
  travel times, backtest, data health, approvals and undo, purchases, promised orders, the BI views against the API, the
  dashboard against SQL, the API description against the routes, and the SCO issue analysis of
  every issue Basket Odds raises. Several also plant a wrong value and must catch it.
- **Tests.** `sh scripts/smoke.sh` (over 80 checks against the running app, reads and refusals, plus
  every GET example of the API description), `sh scripts/unit-tests.sh` (the installer checks as
  IRIS `%UnitTest`) and `pytest tests/python` (the engine outside IRIS).
  [.github/workflows/ci.yml](.github/workflows/ci.yml) runs all three from a clean clone.

## Limitations

- We changed the engine after seeing the first backtest on these same 16 mornings, so the new score
  is not a test on days nobody had looked at. The data has no later ones.
- The backtest measures shipments on the road only, the input with the most uncertainty, not whole store
  orders: the stock of a past day cannot be rebuilt lot by lot from the data.
- "Today" is fixed at Friday, December 11, 2026, the day of the data snapshot, so the story is the
  same for everyone who runs it. It is set in one place (`BasketOdds.Config`).
- A supplier's capacity is the most units of a part it delivered in one week so far, not a
  contract. A part with no history from a supplier gets no purchase from it.
- Humidity per zone is estimated from the outdoor forecast (the dock opens for every truck, the
  core is far from the doors); a zone with a sensor uses the reading instead. The dataset has no
  rack positions, so a lot is placed by zone, not by shelf.
- The weather is a recorded forecast by default, again for a repeatable story. For the live
  forecast: `set ^BasketOdds.Config("weatherMode")="live"` in the `SC` namespace, then
  `sh scripts/scenario.sh base`. If the internet fails it falls back to the recording and says so.
- The engine runs once a day (06:00) and on demand; a what-if or a changed purchase is simulated on
  request, with 100 futures, in about 1.5 seconds, and a promise check (the new order against every
  accepted one, with and without the purchases it needs) in 3 to 6 seconds.

## SCO behaviour we worked around

| What we found | What we did |
|---|---|
| The SCO loader skips `BOM.csv` from the contest dataset | Rewrite its headers and load it with `LoadBOM` |
| The built-in cubes judge lateness with the real clock, so their numbers change every day | Our own cubes and KPIs use the business date |
| The KPI and issue APIs expect a REST request: called from inside IRIS, saving a KPI or an issue stops with `<UNDEFINED> %response`, and reading a KPI value needs a `%request`, which `GetKpiValue` then dumps into the output | Create a `%CSP.Response` first and read the HTTP status from it; read KPI values with SCO's own MDX builder and an empty `%CSP.Request` |
| SCO rounds percentages up (89.5% shows as 90, just outside an alert band) | Our screens use the raw counts |
| An issue description holds 128 characters and its data 512 | The full record stays in our `HumiditySpell` table under the issue's uid |
| SCO's predicted inventory still counts expired lots | The engine leaves them out and suggests writing them off |
| IPM does not install in `SC` or `USER` on the SCO Community image (sco-bug-reports issue 33) | Install it in `%SYS` and map it into `SC` ([docs/IPM.md](docs/IPM.md)) |

## Bonus

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | "Storm week": a winter storm at the warehouse as input data (weather, a humidity sensor per zone, 21 delayed supply shipments), switched on with `sh scripts/scenario.sh storm-week`. [data/scenarios/storm-week](data/scenarios/storm-week/README.md) | + |
| Business Intelligence Visualization | A four-page Power BI report, [powerbi/BasketOdds.pbix](powerbi/BasketOdds.pbix), on six read-only SQL views whose numbers match the API; source as a Power BI project. [docs/POWERBI.md](docs/POWERBI.md) | + |
| Embedded Python | The simulation, backtest and order promising run inside IRIS: [Engine/Odds.cls](src/BasketOdds/Engine/Odds.cls), [src/python/basketodds](src/python/basketodds) | + |
| Docker Container Usage | [Dockerfile](Dockerfile), [docker-compose.yml](docker-compose.yml) with a healthcheck that calls the API and hard limits | + |
| IPM Package Deployment | [module.xml](module.xml), [docs/IPM.md](docs/IPM.md) | + |
| Online Demo | [DEMO_URL] | |
| Implement an InterSystems Community Idea | [DPI-I-978](https://ideas.intersystems.com/ideas/DPI-I-978), audit trail at the field level: every change to a purchase or a promised order is kept field by field (old value, new value, who, when), also changes made by SQL, and cannot be edited | + |
| Find a Bug in Supply Chain Orchestrator | [sco-bug-reports #54](https://github.com/intersystems-community/sco-bug-reports/issues/54) and [#55](https://github.com/intersystems-community/sco-bug-reports/issues/55) | + |
| Complete the Survey | [SURVEY_DONE] | |
| First Article on Developer Community | [ARTICLE_1_URL] | |
| Second Article on Developer Community | [ARTICLE_2_URL] | |
| Video | [VIDEO_URL] | |

The interactive API documentation also answers Community Idea
[DPI-I-767](https://ideas.intersystems.com/ideas/DPI-I-767): an OpenAPI 3 description built from
the real route map, and a page that signs in and runs each route.

## Choices we made

The contest data does not settle everything, so some rules are ours. Each one is in the code with
the reason, and in the diary:

- **On time.** A store order is on time if it ships on or before its committed day. A supplier
  delivery is measured both ways, against the requested and the committed day.
- A lot can go to a store only with more than 21 days of shelf life left on the day it ships. One
  that expires on day 21 itself stays, in the API, the pick list and the simulation alike.
- A shipment on the road arrives as its supplier's trucks usually do, counted from the day it left.
  In the data a trip takes about three days whatever the ETA says. An ETA the supplier gives Sam on
  a call counts instead.
- A suggestion counts as on the way as soon as Sam approves it, so it is never suggested twice.
- A promise needs the parts of the new order ready on its committed day in 9 of 10 futures, and no
  accepted order may lose 5 points or more. The chance it also ships that day (past handling
  delays) is shown beside it but does not decide: a promise cannot change the handling.
- A promised order is a real SCO sales order (`dataSource` BasketOdds, same uid), not a table of
  our own, so SCO and every later simulation see the stock it takes. Cancelling it sets the sales
  order to CANCELLED.
- The what-if in the simulator competes only with accepted store orders, not with the demand plan:
  it is the plan being tested.
- The container runs with hard limits (4 GB of memory, 2 CPUs, rotated logs) set in
  `docker-compose.yml`.

## Other ways in

- IPM, into the `SC` namespace of an SCO you already run: [docs/IPM.md](docs/IPM.md)
- Power BI: [docs/POWERBI.md](docs/POWERBI.md)
- The warehouse view, with each humid spell and the lots it exposes:

![Warehouse humidity: forecast per zone, hour by hour, and a humid zone opened with its lots and what to do](docs/img/humidity.png)

## Credits

Built for the InterSystems Holiday Rush Supply Chain contest, with the help of AI coding tools.
Weather: Open-Meteo (CC BY 4.0). License: see [LICENSE](LICENSE).
