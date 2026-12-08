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
| `BasketOdds_BI.Goals` | saved basket goal | chance and status from the morning check |

## Connect

1. Start the app (`docker compose up -d`). The superserver port is published on
   `127.0.0.1:1972` (change it with `SUPERSERVER_PORT` in `.env`).
2. Install the InterSystems IRIS ODBC driver for Windows (64-bit) from the InterSystems WRC or
   the IRIS community kit.
3. In Power BI Desktop: Get data, "InterSystems IRIS", server `localhost`, port `1972`,
   namespace `SC`. Sign in as `viewer` with `BO_DEMO_PASSWORD`. This user only reads: over ODBC it has SELECT
   and nothing else, so a report cannot change a decision or its audit trail. Writing is a
   right of the REST API, granted only while a request runs there.
4. Pick the tables under `BasketOdds_BI`.

## The report

`powerbi/BasketOdds.pbix` answers one question for Sam: what to do this week so the baskets ship.

- Orders at risk: count by band, and the list of "At risk" and "Unlikely" orders with what holds them.
- Demand plan by week: on time, late and no parts, per basket.
- Buy plan: purchases on a timeline from order by to arrives by, with value.
- Shelf life: where the money expires.
