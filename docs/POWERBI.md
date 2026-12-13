# Power BI

Basket Odds publishes six read-only SQL views in the schema `BasketOdds_BI`, made for BI tools.
Each one already joins the names (customer, basket, part, supplier) and reads the latest finished
simulation run, so a report never mixes two runs. The installer checks that the views show the
same numbers as the API (`BasketOdds.Setup.BICheck`).

| View | One row per | Use it for |
|---|---|---|
| `BasketOdds_BI.Orders` | open store order | chance to ship on time, band (Safe, At risk, Unlikely, Late), what holds it |
| `BasketOdds_BI.PlanWeeks` | basket and week of the demand plan | baskets on time, late, with no parts |
| `BasketOdds_BI.BuyPlan` | purchase to place | part, supplier, order by, arrives by, value |
| `BasketOdds_BI.LineCuts` | open purchase line to cut | units that would expire before use |
| `BasketOdds_BI.ShelfLoss` | item | value expired, under 21 days, expiring unused |
| `BasketOdds_BI.PromisedOrders` | store order promised through Basket Odds | chance at the promise and at the morning check, status |

## Connect

1. Start the app (`docker compose up -d`). The superserver port is published on
   `127.0.0.1:1972` (change it with `SUPERSERVER_PORT` in `.env`).
2. Install the InterSystems IRIS ODBC driver for Windows (64-bit) from the InterSystems WRC or
   the IRIS community kit.
3. In Power BI Desktop: Get data, "InterSystems IRIS", server `localhost`, port `1972`,
   namespace `SC`. Sign in as `viewer` with the demo password (`holiday-demo`, or `BO_DEMO_PASSWORD` if you set one). This user only reads: over ODBC it has SELECT
   and nothing else, so a report cannot change a decision or its audit trail. Writing is a
   right of the REST API, granted only while a request runs there.
4. Pick the tables under `BasketOdds_BI`.

## The report

`powerbi/BasketOdds.pbix` answers one question for Sam: what to do this week so the baskets ship.
Open it, then Transform data, Edit parameters if IRIS is not on `127.0.0.1:1972`
(`IrisServer`, `IrisPort`), and Refresh. Power BI asks once for the ODBC user and password:
`viewer` and the demo password. The file keeps the data of the last refresh, never the password.
If a refresh stops with "License Violation", the IRIS Community edition has run out of
connections (the refresh opens one per table at once): close other SQL clients and refresh again.

| Page | What it shows |
|---|---|
| This week | open orders, orders expected on time, orders already late, plan on time share, stock expiring unused; baskets by chance band; the orders least likely to ship and the part that holds them |
| Demand plan | baskets per week on time, late and with no parts, filtered by basket; the part that runs short per basket and week |
| Buy and cut | purchases to place (part, supplier, order by, arrives by, value) and open purchase lines to cut |
| Shelf life | value expired, under 21 days and expiring unused, per item |

The cards read the same numbers as the API on the same run (504 open orders, 308.9 expected on
time, 51.1% of the plan on time, $892,470 expiring unused on the demo data).

### Source of the report

The report is also kept as a Power BI project (`powerbi/BasketOdds.pbip`): the model in TMDL
and the pages in PBIR, plain text a reviewer can read in a diff. `scripts/make-powerbi.py` writes
that project from one list of tables, measures and visuals; open the `.pbip` in Power BI Desktop
and save as `.pbix` to rebuild the file. The tables load with `Odbc.Query` and the InterSystems
IRIS ODBC driver, one `SELECT * FROM BasketOdds_BI.<view>` each, so the report holds no logic of
its own: every rule stays in IRIS, where the API and the tests check it. The look comes from a theme in the project
(`StaticResources/RegisteredResources/BasketOdds.json`) with the colours of the app: green for on
time, amber for at risk or late, red for no parts or money lost.
