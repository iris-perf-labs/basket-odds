# Basket Odds dashboard in SCO

Task 4 asks for a dashboard in SCO. The installer builds one in the SCO analytics User Portal
(IRIS BI), so it is there right after `docker compose up`, with no manual step.

## Open it

From the app: on **Today**, next to "Warehouse dashboard", **See the SCO dashboard** shows the six widgets live:
`GET /api/basketodds/v1/dashboard` opens this saved dashboard and runs the query of each widget's saved pivot
on the cubes as they are now, so the numbers are SCO's, not a copy. **Open it in SCO** opens the dashboard
itself in a new tab (SCO asks to sign in once).

Or: 1. Management Portal, namespace `SC`, **Analytics > User Portal**.
2. Folder **Basket Odds**, dashboard **Basket Odds**.

Direct link on the default port: `http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Basket%20Odds/Basket%20Odds.dashboard`

The `sam` and `viewer` demo users can open it: their role holds `%Ens_Portal` and
`%DeepSee_Portal` for use only, so they see the dashboard but cannot edit it.

## What it shows

Every number uses the business date of the dataset, never the real clock, so it does not drift
from one day to the next.

| Widget | Cube | Question it answers |
|---|---|---|
| Late store orders by customer | `BOSalesOrders` | Which stores already wait past the committed day? |
| Open store orders by ship timing | `BOSalesOrders` | How many orders and baskets are late, due this week, later? |
| Supplier on-time delivery | `BOSupplierDelivery` | Who delivers on the requested and on the committed day? |
| Stock on hand by shelf life | `BOShelfLife` | How many units can still ship to a store (more than 21 days left)? |
| Revenue by product | `SalesOrderLineCube` (built into SCO) | Which baskets bring the revenue? |
| Humidity hours by zone, next 7 days | `BOZoneHumidity` | Which zone gets humid, and how badly? |

`BOSalesOrders` exists because the built-in `SalesOrderCube` judges late orders with the real
clock. Ours uses the same open-order rule as the odds run: status Open or PartialShip and at least
one line with baskets left to ship. The same cube feeds the SCO KPI `LateStoreOrders`.

## Checked on every build

`BasketOdds.Setup.Dashboard.Check` runs after the install and as an IRIS `%UnitTest`:

- every widget points to a saved pivot, and every pivot query runs and returns rows;
- open and late orders in the cube equal a plain SQL count and the latest odds run (504 and 82);
- negative test: a widget pointing to a missing pivot and a shifted late count must both be
  reported, or the check fails.

## SCO Workbench

The same view as Workbench tiles, over the SCO KPIs and our cubes:
[workbench-dashboard.json](workbench-dashboard.json). Send it with `PUT /api/dashboard/layout`
on a Workbench connected to this instance.
