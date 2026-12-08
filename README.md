# Basket Odds

**What are the odds each holiday basket ships on time, and what should Sam do today to raise them?**

Basket Odds runs on InterSystems Supply Chain Orchestrator (SCO). Every morning it simulates the
season day by day, 500 times, from the real SCO data: supplier delays drawn from each supplier's
own history, lots leaving 21 days before they expire, purchase orders still to arrive, baskets
exploded into parts by the bill of materials. Out come numbers Sam can act on:

- the chance each open store order ships on its committed day, and the part that holds it;
- what to buy, from whom, and by when, checked so that none of it expires unused;
- open purchase lines to cut because the units would expire before any basket uses them;
- a goal simulator: "1,500 Chocolate Deluxe baskets by Dec 23, can we?" with the chance with
  what is in stock and on order, the chance if Sam buys for it, what to order, from whom, on which
  day (and not before which day, so it does not expire first).

Every suggestion is measured before Sam acts ("+81 baskets on time"), approved by a person, written
to an audit trail and opened as an SCO issue. Late suppliers, goals at risk and humid spells are
raised as SCO issues too, and SCO's own issue analysis runs them through a Basket Odds business
process that leaves a one-line recommendation from the simulation on each one. A backtest checks the odds against what really
happened, and a data health page shows which SCO rows the numbers rest on.

## Run it

Needs Docker with Compose. The first build downloads the SCO image and the contest dataset
(pinned commit, checked by SHA-256); after that everything runs offline.

```sh
cp .env.example .env        # then set your own two passwords in .env
docker compose up -d --build
sh scripts/smoke.sh         # waits for the app, then prints SMOKE: OK
```

- The app: http://localhost:52773/basketodds/app/index.html (sign in as sam to approve, or viewer to read)
- Management Portal: http://localhost:52773/csp/sys/UtilHome.csp (SuperUser, `BO_ADMIN_PASSWORD`)
- API: http://localhost:52773/api/basketodds/v1/status (viewer or sam, `BO_DEMO_PASSWORD`)
- API documentation you can run: http://localhost:52773/basketodds/api-docs/index.html (sign in
  on the page as viewer or sam); the same description for Postman or Swagger UI is
  `/api/basketodds/v1/openapi.json`

Demo users: `sam` (planner, can approve) and `viewer` (reads only). No default password survives
the build.

## For judges: where to look

| What | Where |
|---|---|
| The app Sam works in: today's decisions, goals and simulator, orders, purchases, suppliers, humidity, expiry, accuracy, history | `src/web/app/` (plain HTML and JavaScript on the REST API, no build step) |
| The simulation engine (plain Python, tested with pytest) | `src/python/basketodds/` |
| How it runs inside IRIS (Embedded Python) | `src/BasketOdds/Engine/Odds.cls` |
| Installer and the checks it runs at build time | `src/BasketOdds/Setup/` |
| REST API | `src/BasketOdds/API/REST.cls`, every route described in `src/BasketOdds/API/Docs.cls` |
| Backtest of the odds | `src/BasketOdds/Engine/Backtest.cls`, `/backtest` |
| Data health rules | `src/BasketOdds/Engine/Health.cls`, `/health` |
| Approvals, undo, audit trail and SCO issues | `src/BasketOdds/Engine/Actions.cls`, `/actions`, `/actions/{uid}/undo` |
| SCO issue analysis: the decision tree SCO runs on our issues | `src/BasketOdds/SCO/AnalysisProcess.cls` (BPL), `src/BasketOdds/SCO/AnalysisContext.cls` |
| Who is signed in and what they may do, the run behind the numbers, the "?" of every number | `src/BasketOdds/API/Session.cls`, `src/BasketOdds/API/Explain.cls`, `/me`, `/status`, `/explain` |
| Stock coverage per part: on hand, on the way, last day covered | `src/BasketOdds/API/Stock.cls`, `/stock` |
| Change a suggested purchase or plan your own, measured before saving | `src/python/basketodds/whatif.py`, `/buy/preview` |
| Build diary, in Portuguese (every decision and why) | `docs/DIARIO.md` |

## The four contest tasks

1. **Supplier on-time KPI**: a cube on SCO supply shipments and two Business KPIs, on time against
   the requested date and against the committed date.
2. **Next lot API**: `GET /api/basketodds/v1/lots/next?item=` picks first-expiring lots, skips
   expired ones and the ones with fewer than 21 days left.
3. **Humidity**: the Open-Meteo forecast for Harrisburg, PA comes in through an SCO Data
   Integration pipeline (a snapshot keeps it offline), is estimated per warehouse zone, feeds a
   Business KPI and opens one SCO issue per humid spell.
4. **Dashboard**: a "Basket Odds" dashboard in the SCO analytics User Portal, built by the
   installer: late store orders, supplier on-time, shelf life, revenue by product and zone
   humidity, plus the `LateStoreOrders` KPI. Details and a Workbench layout:
   [docs/DASHBOARD.md](docs/DASHBOARD.md).

## Tests

- `sh scripts/smoke.sh`: 54 checks against the running app, reads and refusals, plus every GET
  example of the API description.
- `sh scripts/unit-tests.sh`: the installer checks as IRIS `%UnitTest`, one line per test.
- `pytest tests/python`: the engine outside IRIS.

The build itself fails if a check fails: loaded row counts, KPI values recomputed by SQL, odds
against their own run summary, backtest, data health, approvals, shaped purchases, goals and the
SCO issue analysis of every issue Basket Odds raises.

## Other ways in

- IPM, into the SC namespace of an SCO you already run: [docs/IPM.md](docs/IPM.md)
- Power BI: a four-page report (`powerbi/BasketOdds.pbix`, with its source as a Power BI project) on six read-only SQL views: [docs/POWERBI.md](docs/POWERBI.md)

## Bonus

| Bonus | How |
|---|---|
| Docker | one `docker compose up`, healthcheck that calls the API |
| Embedded Python | the simulation, backtest and goal planner run inside IRIS |
| IPM | `module.xml`, verified on a clean SCO |
| BI visualization | Power BI report `powerbi/BasketOdds.pbix` (this week, demand plan, buy and cut, shelf life) on six read-only SQL views; its numbers match the API. Source in TMDL and PBIR, written by `scripts/make-powerbi.py`. See docs/POWERBI.md |
| Own dataset | "storm week": a winter storm at the warehouse as input data (weather in the pipeline's CSV, one humidity sensor per zone, 21 delayed supply shipments in SCO columns), switched on and off with `sh scripts/scenario.sh storm-week` or `base`; zones with a sensor use the reading, and `/status` shows how far the estimate is from each sensor. See [data/scenarios/storm-week/README.md](data/scenarios/storm-week/README.md) |
| Community Idea DPI-I-978, audit trail at the field level | every change to a purchase or a goal is kept field by field (old value, new value, who, when), also changes made by SQL; the rows cannot be edited or deleted, and the detail of an action or goal lists them as `fieldHistory` |
| Community Idea DPI-I-767, interactive API documentation | `/openapi.json` describes every route in OpenAPI 3, built from the real route map; the page `/basketodds/api-docs/index.html` signs in and runs each route with its example, and every field of the answer shows its meaning. A check fails the build if a route is missing from the description or the description lists a route that does not exist |

## Choices we made

The contest data does not settle everything, so some rules are ours. Each one is in the code with
the reason, and in the diary:

- "On time" means shipped on or before the committed day.
- A lot can go to a store only with 21 days of shelf life left.
- "Today" is Friday, December 11, 2026, the day of the data snapshot, set in one place
  (`BasketOdds.Config`).
- A suggestion counts as on the way as soon as Sam approves it, so it is never suggested twice.
- The container runs with hard limits (4 GB of memory, 2 CPUs, rotated logs) set in
  `docker-compose.yml`.

## Credits

Built for the InterSystems Holiday Rush Supply Chain contest, with the help of AI coding tools.
Weather: Open-Meteo. License: see `LICENSE`.
