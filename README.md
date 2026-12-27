# Basket Odds

**23 of 140 store orders wait for 50 Candy Canes. Whom does Sam call, and will they be here Monday?**

Basket Odds answers on one screen: call Cocoa Ridge Chocolatiers, whose delivery is 5 days late; nine
deliveries carry the part and any one is enough, so one is almost sure to be here by Monday: in 224 past
cases with several trucks, one always came.
The other 117 orders can ship. Many tools list what is late. This one says **how likely** it is to come,
what to do about it, and shows how often it was right.

**TL;DR:** for each order, the odds it ships on time, the call that raises them and a backtest of how
often those odds came true. Built on Supply Chain Orchestrator with Embedded Python, Power BI and an
OpenAPI page. Run it with `docker compose up -d --build` ([Run it](#run-it)), or try the
[online demo](https://basket-odds-demo.developer.iris-cloud.app/basketodds/app/index.html).

![Today in Basket Odds: the day in one sentence, the warehouse dashboard and the day's list](https://raw.githubusercontent.com/iris-perf-labs/basket-odds/main/docs/img/today.png)

**Watch it:** [a 4-minute video on YouTube](https://youtu.be/PYfAHTq7xsA) (also [in this repository](https://github.com/iris-perf-labs/basket-odds/blob/main/docs/video/basket-odds.mp4)) of Sam's Monday: the first line, the dock, a late supplier, a purchase, a promised order and the proof.

**Try it:** [the online demo](https://basket-odds-demo.developer.iris-cloud.app/basketodds/app/index.html) (one-click sign-in as Sam or as a read-only viewer).
**Read about it:** [what the app does for Sam](https://community.intersystems.com/post/odds-not-dates-which-holiday-orders-will-really-ship-time) and [how the odds were backtested](https://community.intersystems.com/post/when-it-says-96-does-96-happen-backtesting-odds-supply-chain-orchestrator-data).

## What it does for Sam

- **The morning.** The day as a list by the hour: what to receive, pick, write off, move and whom to
  call. Every line says what its tick writes.
- **"Can I promise this order?"** A store wants 1,500 Chocolate Deluxe baskets:

  | Wanted by | Answer |
  |---|---|
  | Dec 23 | **Yes**, if Sam orders 1,574 Dark Chocolate Santas (about $5,100) by Dec 16: 91% on the first estimate, 95% when checked against every accepted order. Without them, 0% |
  | Dec 16 | **Refused.** 0%, and no purchase can arrive in time. 575 baskets would be safe |

  It is also refused when an order already accepted would pay for it. A promised order becomes a real
  sales order in InterSystems Supply Chain Orchestrator (SCO), checked again every morning.
- **SCO asks, Sam chooses, SCO acts.** Each missing part, late supplier and humid zone is an SCO issue whose analysis
  lists the options with their cost and the baskets still late, and waits. Sam picks one; SCO wakes the
  analysis, which does it (asks the supplier, places the purchase orders, marks the lots moved) and closes the issue.
  For a missing part, SCO's own Scenario Analysis also tries the three options on snapshots of its data
  and counts, by SCO's dates, the units at the dock by the shipping day; Sam's choice is kept on that run.

![The missing Candy Canes opened: the options SCO's issue analysis weighed, each with its cost and the baskets still late, waiting for Sam's choice](https://raw.githubusercontent.com/iris-perf-labs/basket-odds/main/docs/img/choice.png)

- **The season.** As things are, about 5,400 of 10,341 baskets would ship on time. With the ten
  purchases the app suggests (about $80,000), about 9,500 would.

## Can you trust the odds?

We replayed 16 past mornings with only what was known then: 3,092 questions on 1,386 deliveries.
Read it as a check, not a blind test: we improved the engine after seeing these same mornings. The blind
part is the last bullet.

- Will it arrive by its expected day? Deliveries given 90% or more (96% on average) did **97%** of the time.
- Will a part be here by the next working day, overdue trucks included, as in the first sentence of the
  app? At least one of its deliveries was, in **224 of 224** cases (the 14 mornings whose answer is known). One truck alone is less sure: given
  90% or more (96% on average), 89% came. So Sam is told to count on several, not on one. No part was
  missed in those 224: that shows it was never wrong, and only says a miss is rarer than 1.3% (95% sure).
- Are the trucks of one supplier late together? That would make "any one of nine" too hopeful. In the
  same replay two trucks of one supplier both missed the day in **6.1%** of the pairs, two of different
  suppliers in 6.2%. So each truck is drawn on its own; the parts on one truck come together.
- Brier score (0 is perfect): **0.180**, against 0.269 for each supplier's usual on-time share.
- **On mornings it never learned from.** The travel times were learned once, on the middle morning of the
  replay (December 3, a fixed rule), frozen, and the 7 mornings after were asked with them: Brier
  **0.206**, against 0.329 for each supplier's share and 0.238 for the best single number known only
  afterwards. A part had a delivery here by the next working day in **80 of 80** cases (a miss rarer than
  3.7%, 95% sure). One truck given 90% or more (96% on average) came 84% of the time, so on unseen
  mornings a single truck is too hopeful by about 12 points: count on several.
- This tests deliveries on the road, not whole store orders: the stock of a past day cannot be rebuilt
  from the data.

How: every morning a simulation plays the season 500 times from the SCO data (travel time of each
supplier's trucks, shelf life, purchases on the way, baskets exploded into parts). Every suggestion is
measured before Sam acts, approved by a person, and can be undone.

## Run it

You need Docker with a recent Compose (tested with Docker 29 and Compose v5.1), about 4 GB of free
memory and 10 GB of disk. The first build downloads the SCO image and the contest dataset (pinned
commit, SHA-256 checked), runs the first simulation and checks itself: about 10 minutes after the
download. After that it runs offline.

```sh
git clone https://github.com/iris-perf-labs/basket-odds.git
cd basket-odds
docker compose up -d --build
sh scripts/smoke.sh         # waits for the app, then prints SMOKE: OK
```

Open http://localhost:52773/basketodds/app/index.html and click `sam` (approves) or `viewer` (reads
only): the page fills in the demo password. No setup file is needed.

- Port 52773 taken? `WEB_PORT=52780 docker compose up -d`, and use that port in the links.
- Your own passwords: copy `.env.example` to `.env` before the build. The ports listen on 127.0.0.1 only,
  so the public demo password (`holiday-demo`) and the one-click sign-in work only on your own machine. Anyone
  you let reach the app needs a password from you: with one in `.env` the sign-in page offers nothing, unless
  you run an online demo with `BO_DEMO_PUBLIC=1`, whose day starts over every night.
- On Windows, run the smoke test from Git Bash or WSL.
- Management Portal: http://localhost:52773/csp/sys/UtilHome.csp, user `SuperUser`, password from
  `docker exec basket-odds cat /home/irisowner/app/admin-password.txt`.
- Already have an SCO? `zpm "install basket-odds"`, with two steps before it: [Install with IPM](#install-with-ipm).

## Monday morning in 2 minutes

Sign in as `sam`; the "2-minute tour" bar walks you through the same steps.

1. **Today.** Read the sentence at the top, then mark a delivery "Here" at the dock: the 23 waiting
   orders join the pick list. "Here" receives it in SCO: the shipment shows delivered and its lines
   become stock lots, through SCO's own Data API. Undo takes them out again.
2. **Suppliers.** Under "SCO waits for your choice", open a delivery, compare the options and choose.
3. **Promise.** Try the 1,500 baskets above, for Dec 23 and for Dec 16.
4. **Humidity.** The humid hours per zone, the lots each one exposes and what to do.
5. **Proof and History.** The chance given against what really happened, and every decision with who,
   when and why, each one undoable.

![The simulator: chance without buying, chance if you buy, and what to order](https://raw.githubusercontent.com/iris-perf-labs/basket-odds/main/docs/img/simulator.png)

## The four contest tasks

| Task | What we built | In the app |
|---|---|---|
| 1. Supplier on-time KPI | A cube on SCO supply shipments and two Business KPIs, against the requested and the committed day, plus an issue KPI: SCO opens one issue per delivery past the committed day, and Sam's call or the dock receipt closes it with the note: [Cube/SupplierDelivery.cls](https://github.com/iris-perf-labs/basket-odds/blob/main/src/BasketOdds/Cube/SupplierDelivery.cls), [Setup/KPIs.cls](https://github.com/iris-perf-labs/basket-odds/blob/main/src/BasketOdds/Setup/KPIs.cls) | Suppliers |
| 2. Next lot API | `GET /api/basketodds/v1/lots/next?item=`: first expiring first, only lots with more than 21 days left (a lot with exactly 21 days left is held back and does not ship; the organizers said either reading is fine). With no `asOf` it answers for the business date and adds `lotOnShipDay`, the lot for Monday: [API/Lots.cls](https://github.com/iris-perf-labs/basket-odds/blob/main/src/BasketOdds/API/Lots.cls) | Stock |
| 3. Humidity | Open-Meteo forecast for the coordinates SCO holds for the warehouse, fetched by an operation of the SCO production (HTTP outbound adapter, so each call is in the message trace) and loaded by an SCO Data Integration pipeline, estimated per zone, a KPI and one SCO issue per humid spell: [DI](https://github.com/iris-perf-labs/basket-odds/tree/main/src/BasketOdds/DI), [Humidity/Assess.cls](https://github.com/iris-perf-labs/basket-odds/blob/main/src/BasketOdds/Humidity/Assess.cls) | Humidity |
| 4. Dashboard | Late orders, on-time, shelf life, revenue and humidity in the SCO User Portal: [docs/DASHBOARD.md](https://github.com/iris-perf-labs/basket-odds/blob/main/docs/DASHBOARD.md) | Today: "See the SCO dashboard" runs the six saved widgets live through `GET /dashboard`, "Open it in SCO" opens it |

**Two days.** The data is of Friday, December 11, 2026 (the business date, fixed); Sam plans the trucks of
the next working day, Monday, December 14. Figures are read on Friday and counted to Monday: what ships
Monday, the chance a truck is here by Monday, and the lot to pick on Monday (the next-lot API with no `asOf`
answers for Friday, like the data, and gives Monday's lot as `lotOnShipDay`). Something received or ordered after Friday is in SCO at once and in the numbers from the next
morning's run.

**Counting.** Every count uses the day an order was promised (committed), which gives 140 orders to ship by
Monday, 50 Candy Canes short. Counted by the day the store first asked for, the numbers are different.

## For judges: where to look

| Criterion | Where |
|---|---|
| Complexity | A Monte Carlo engine in plain Python run inside IRIS ([basketodds](https://github.com/iris-perf-labs/basket-odds/tree/main/src/python/basketodds), [Engine/Odds.cls](https://github.com/iris-perf-labs/basket-odds/blob/main/src/BasketOdds/Engine/Odds.cls)), its backtest ([Engine/Backtest.cls](https://github.com/iris-perf-labs/basket-odds/blob/main/src/BasketOdds/Engine/Backtest.cls)), and a BPL analysis that waits for a person and acts ([SCO/AnalysisProcess.cls](https://github.com/iris-perf-labs/basket-odds/blob/main/src/BasketOdds/SCO/AnalysisProcess.cls), [SCO/Choice.cls](https://github.com/iris-perf-labs/basket-odds/blob/main/src/BasketOdds/SCO/Choice.cls)) |
| Usability | [src/web/app](https://github.com/iris-perf-labs/basket-odds/tree/main/src/web/app): plain HTML and JavaScript, no build step, works on a phone, a "?" on every number |
| Clarity | [How it works, in detail](https://github.com/iris-perf-labs/basket-odds/blob/main/docs/DETAILS.md): our rules, the limits and the SCO behaviour we met. [The build in one page](https://github.com/iris-perf-labs/basket-odds/blob/main/docs/DIARY.md) |
| Developer experience | A build that checks itself and fails if a number moves, the ones quoted here included; over 80 smoke checks; pytest; a runnable [API page](http://localhost:52773/basketodds/api-docs/index.html) that cannot drift from the routes |
| Trust | Undo, and an audit trail kept field by field; the app and SQL refuse to change or delete it ([Data/FieldChange.cls](https://github.com/iris-perf-labs/basket-odds/blob/main/src/BasketOdds/Data/FieldChange.cls)) |

**Limits worth knowing.** "Today" is fixed at Friday, December 11, 2026, the day of the data (see "Two days" above). The weather is a
recorded forecast by default. Humidity per zone is estimated, and the data has no rack positions. The
rest is in "How it works, in detail", linked above.

## Install with IPM

For an SCO instance that already runs. The package [basket-odds](https://pm.community.intersystems.com/packages/basket-odds/latest/manifest)
is in the community registry. Tested on a clean `supplychainorchestrator-community:2026.1-1.7.3` container.

1. Open a terminal: `docker exec -it <sco container> iris session IRIS`. The SCO image has no IPM, so install it in `%SYS`
   and tell it where the registry is:

```objectscript
zn "%SYS"
set r=##class(%Net.HttpRequest).%New(),r.Server="pm.community.intersystems.com",r.SSLConfiguration="ISC.FeatureTracker.SSL.Config"
do r.Get("/packages/zpm/latest/installer"),$system.OBJ.LoadStream(r.HttpResponse.Data,"c")
zpm "enable -map -ns SC"
zn "SC"
zpm "repo -r -n registry -url https://pm.community.intersystems.com/"
```

2. Set SCO's two analysis queues to 5 seconds. The package uses the same value, but it cannot restart those two
   services while IPM is installing; without this step the install stops with `ErrJobNotStopped`:

```objectscript
set p=##class(Ens.Config.Production).%OpenId("SC.Core.BP.SCDefaultProduction")
for i=1:1:p.Items.Count() { set it=p.Items.GetAt(i) if $extract(it.Name,1,5)="Queue" { for j=1:1:it.Settings.Count() { set:it.Settings.GetAt(j).Name="CallInterval" it.Settings.GetAt(j).Value=5 } } }
do p.%Save(),##class(Ens.Director).UpdateProduction(60)
```

3. Install (3 to 10 minutes; it downloads the contest dataset):

```objectscript
zpm "install basket-odds"
```

**Check that it worked.** The install ends with `CHECK: OK` and `Activate SUCCESS`, and `zpm "list"` shows
`basket-odds 1.0.0`. More in [docs/IPM.md](https://github.com/iris-perf-labs/basket-odds/blob/main/docs/IPM.md).

## Bonus

| Bonus Title | Proof | Added |
|---|---|---|
| Build Your Own Dataset | "Storm week": weather, a sensor per zone and 21 delayed shipments, switched on with `sh scripts/scenario.sh storm-week`. [data/scenarios/storm-week](https://github.com/iris-perf-labs/basket-odds/blob/main/data/scenarios/storm-week/README.md) | + |
| Business Intelligence Visualization | A four-page Power BI report on six read-only SQL views whose numbers match the API. [docs/POWERBI.md](https://github.com/iris-perf-labs/basket-odds/blob/main/docs/POWERBI.md) | + |
| Embedded Python | The simulation, the backtest and order promising run inside IRIS. [Engine/Odds.cls](https://github.com/iris-perf-labs/basket-odds/blob/main/src/BasketOdds/Engine/Odds.cls) | + |
| Docker Container Usage | [docker-compose.yml](https://github.com/iris-perf-labs/basket-odds/blob/main/docker-compose.yml), with a healthcheck that calls the API and hard limits | + |
| IPM Package Deployment | `zpm "install basket-odds"` ([in the registry](https://pm.community.intersystems.com/packages/basket-odds/latest/manifest)); commands and how to check it: [Install with IPM](#install-with-ipm). [module.xml](https://github.com/iris-perf-labs/basket-odds/blob/main/module.xml), [docs/IPM.md](https://github.com/iris-perf-labs/basket-odds/blob/main/docs/IPM.md) | + |
| Implement an InterSystems Community Idea | [DPI-I-978](https://ideas.intersystems.com/ideas/DPI-I-978): every change to a purchase or a promised order is kept field by field, changes made by SQL included. Also [DPI-I-767](https://ideas.intersystems.com/ideas/DPI-I-767): an OpenAPI description built from the real route map, with a page that runs each route | + |
| Find a Bug in Supply Chain Orchestrator | [sco-bug-reports #54](https://github.com/intersystems-community/sco-bug-reports/issues/54) and [#55](https://github.com/intersystems-community/sco-bug-reports/issues/55) | + |
| Video | [YouTube](https://youtu.be/PYfAHTq7xsA) (also [docs/video/basket-odds.mp4](https://github.com/iris-perf-labs/basket-odds/blob/main/docs/video/basket-odds.mp4)): Sam's Monday in 4 minutes, narrated, with captions | + |
| Online Demo | [basket-odds-demo.developer.iris-cloud.app](https://basket-odds-demo.developer.iris-cloud.app/basketodds/app/index.html): the full app on the demo data, one-click sign-in | + |
| First Article on DC | [Odds, not dates: which holiday orders will really ship on time?](https://community.intersystems.com/post/odds-not-dates-which-holiday-orders-will-really-ship-time) | + |
| Second Article on DC | [When it says 96%, does 96% happen?](https://community.intersystems.com/post/when-it-says-96-does-96-happen-backtesting-odds-supply-chain-orchestrator-data) | + |

## Credits

Built for the InterSystems Holiday Rush Supply Chain contest.
Weather: Open-Meteo (CC BY 4.0). License: [LICENSE](https://github.com/iris-perf-labs/basket-odds/blob/main/LICENSE).
