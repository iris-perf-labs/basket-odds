# How it works, in detail

What the README leaves out: the rules we chose, the proof behind the numbers, the limits and the
SCO behaviour we met. Every rule is also in the code, with its reason.

## The choice on an SCO issue

Every part that store orders wait for, every late supplier and every humid spell is an SCO issue. SCO starts our analysis for it
([SCO/AnalysisProcess.cls](../src/BasketOdds/SCO/AnalysisProcess.cls), a BPL decision tree), which saves
the options it weighed as SCO action scenarios and then **waits**: the analysis and the issue are in
SCO's own "workflow" state, and a task sits in the IRIS workflow inbox.

Sam chooses in the app, which answers through SCO's own workflow call. The analysis wakes up, carries the option out with
the same rules, records and undo as any other decision ([SCO/Choice.cls](../src/BasketOdds/SCO/Choice.cls)),
and reports the result; SCO closes the issue. The right to approve is checked for the person who answers;
an answer sent straight to SCO that does not say who gave it is refused.

| Issue | Option | What happens |
|---|---|---|
| Missing part | Call the supplier first | The supplier of the delivery longest past its day is asked to have it at the dock on the shipping day; followed until SCO shows the delivery |
| Missing part | Buy a backup | A purchase order for the missing units is placed in SCO with the supplier that delivers the part soonest |
| Missing part | Do nothing | Recorded as rejected, with the reason Sam must give |
| Late supplier | Hold the date | The supplier is asked to deliver by the planned day; followed until SCO shows the delivery |
| Late supplier | Buy per the buy plan | This week's purchases of the part are approved and their purchase orders placed in SCO, once, however many issues point at them |
| Late supplier | Do nothing | Recorded as rejected, with the reason Sam must give |
| Humidity | Protect the lots | The check is recorded and, where the advice is to move them, the lots are marked in the core racks |
| Humidity | Watch the zone, Do nothing | The check is recorded, the lots stay |

Undo in History opens the issue again and asks SCO for a new analysis, so the options come back with
the numbers of that moment. A promised order at risk is decided on its own screen (another day or
another quantity), so its analysis recommends and does not wait. SCO takes about 5 seconds to carry
out a choice, its own pause between the answer and the action.

The table that holds the options is an SCO internal class, so a new SCO version may need a look there.

### SCO's Scenario Analysis of a missing part

For each missing part SCO also runs its own Scenario Analysis (`scsam`, template `BasketOddsShortage`,
[SCO/WhatIf.cls](../src/BasketOdds/SCO/WhatIf.cls)). Each option is a transformation rule that SCO
applies to its own snapshot of the data; the real tables are not touched.

| Rule | In the option's snapshot |
|---|---|
| Do nothing | Nothing changes |
| Call the supplier first | The ETA of the delivery to call becomes the shipping day, if it was later |
| Buy a backup | A purchase order of the missing units, asked for the day the fastest supplier delivers in 9 orders of 10 |

A validation rule leaves out an option that is not possible (no delivery to call about, no supplier to
buy from). Four impact rules measure each snapshot: units of the part on trucks whose ETA is by the
shipping day, units still short, US$ of new purchases, and steps for Sam (0 to do nothing, 1 for a call or
a purchase). The recommendation rule ([SCO/WhatIfRule.cls](../src/BasketOdds/SCO/WhatIfRule.cls), a
business rule) keeps the option with fewer units short, then less money, then less to do.

It answers another question than the odds: **if every date in SCO holds**, is enough here? SCO counts a
truck by its ETA; the odds count how often trucks like these really came by then. Purchase orders not
shipped yet are left out of SCO's count (only trucks on the road and the backup count), so it never
counts the same units twice. The app shows the two
apart, under the options. When Sam chooses, the run is resolved with the snapshot of that option: SCO
keeps it, drops the others and calls the template's call action
([SCO/WhatIfAction.cls](../src/BasketOdds/SCO/WhatIfAction.cls)), which only reports success, since the app
has already done what the option says. A new data day, or an undo, resolves the old run with no option
and starts a new one. SCO's own snapshot clean-up task (`SC.Core.Tasks.DeleteOldSnapshots`) is not
scheduled in the image; the install schedules it every night.

The build checks it ([Setup/WhatIfCheck.cls](../src/BasketOdds/Setup/WhatIfCheck.cls)): the template is
in SCO, every open shortage has a finished run, "do nothing" counts the same units as a direct count on
the real tables, the numbers of the options agree with each other, and no snapshot purchase reached the
real tables.

![A humid zone opened: the humidity, the lots it exposes and the options](img/humidity.png)

## Receiving a delivery

"Here" at the dock receives the delivery in SCO ([SCO/Receipt.cls](../src/BasketOdds/SCO/Receipt.cls)),
through SCO's own Data API: the supply shipment becomes Delivered with its arrival time, and each of its
lines becomes a lot of SCO stock. The contest data has no expiry day on a delivery, so a new lot gets the
life of the freshest lot of its item, the rule the simulation uses; Sam can type the day on the label instead.

- The orders that wait for the part join the pick list, and the SCO issue of the missing part closes.
- The season's figures stay on the day of the data and count the new lots from the next morning's run. A
  morning run is a snapshot: mixing in half a day of receipts would give numbers nobody could check.
- Undo deletes the lots and puts the shipment back on the road. If stock has left those lots, it refuses.
- The purchase order's own status in SCO is left as it is: closing an order is the buyer's work.

## Placing a purchase

Approving a purchase places the purchase order in SCO ([SCO/Order.cls](../src/BasketOdds/SCO/Order.cls)),
through the same Data API: one order, one line, with the uid of the decision. One whose order day comes
later waits, and the morning run places it on that day.

- Until the next morning's run the approval counts as the delivery on the way, then the order does. The
  build checks that the units are never counted twice.
- Undo takes the order out of SCO. If it shipped or someone changed it there, it refuses.
- The order is a record in SCO: sending it to the supplier is the job of the company's own EDI or email.

## Choices we made

The contest data does not settle everything, so some rules are ours. Each one is in the code with
the reason, and in the diary:

- **On time.** A store order is on time if it ships on or before its committed day. A supplier
  delivery is measured both ways, against the requested and the committed day.
- A lot can go to a store only with more than 21 days of shelf life left on the day it ships. One
  that expires on day 21 itself stays, in the API, the pick list and the simulation alike. Asked in the
  contest announcement whether that lot ships, the organizers answered that either reading is fine; we keep
  the stricter one, so a basket never leaves with exactly three weeks.
- A shipment on the road arrives as its supplier's trucks usually do, counted from the day it left.
  In the data a trip takes about three days whatever the ETA says. An ETA the supplier gives Sam on
  a call counts instead.
- A suggestion counts as on the way as soon as Sam approves it, so it is never suggested twice.
- A late delivery is an SCO issue opened by SCO itself: the issue KPI `LateDeliveries` (shipped, past the
  committed day, not received) on our supplier cube, one issue per delivery. Logging the call or receiving
  the delivery closes it with the note and the decision uid; undo opens it again. A closed one stays
  closed: SCO counts it as known and does not raise it again.
- No analysis waits for Sam on a closed issue: SCO ends them when an issue closes, and the morning run
  ends any left over with SCO's own `terminateWorkflow` (`Choice.EndOrphans`).
- The next-lot API with no `asOf` picks for the business date (Friday), the day of the data, and adds
  `lotOnShipDay`, the lot the same rule picks on the shipping day (Monday), the one the app shows; the
  Stock tab asks with `asOf` set to Monday. With `asOf` it picks for that day only.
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
  ([travel.py](../src/python/basketodds/travel.py)): when it says 96%, 97% comes true. Lower down it
  is still too cautious (25% given, 37% came true at the furthest point).
- **On mornings it never learned from.** The engine above was shaped while looking at those
  mornings, so the backtest also runs a test it never saw (`held_out` in
  [backtest.py](../src/python/basketodds/backtest.py)): the travel times and on-time shares are
  learned once, on the middle morning of the replay (Dec 3; the rule is fixed, the day is not
  picked), frozen, and the 7 mornings after are asked with them. Brier 0.206, against 0.329 for each
  supplier's share and 0.238 for the best single number known afterwards; a part had a delivery here
  by the next working day in 80 of 80 cases; one truck given 90% or more (96% on average) came 84% of
  the time. A count with no miss only bounds the miss rate: below 1.3% for the 224 cases of the full
  replay and 3.7% for these 80, 95% sure (exact binomial bound). The build checks these numbers.
- **By the next working day, overdue trucks included.** The question behind the first sentence of the
  app is another one: will it be here three days from now, late trucks too? Asked on the 14 mornings
  whose answer is known: 4,512 questions, 67% given, 74% came true; the trucks already past their
  expected day, 79% given, 86% came true. For each part, at least one of its deliveries came in 224
  of 224 cases. The weak spot: one truck given 90% or more (96% on average) came 89% of the time.
- **The latest trucks.** No delivery in the history took more than 7 days, yet 12 trucks have been out
  longer. The history cannot say when they come, so they are drawn as if the trip started over. A first
  version had them arrive at once, which made the latest trucks the most certain ones.
- **The build checks itself.** 25 groups of checks run on every build and fail it if a number is
  off: loaded row counts, KPI values recomputed by SQL, odds against their own run summary,
  travel times, backtest, data health, approvals and undo, receipts at the dock, purchases, promised orders, the BI views against the API, the
  dashboard against SQL, the API description against the routes, and the SCO issue analysis of
  every issue Basket Odds raises, every option Sam can choose, the numbers the README quotes, and the same fact told in two places
  (a screen, an SCO issue, an option), which must be the same number. Several also plant a wrong value and must catch it.
- **Tests.** `sh scripts/smoke.sh` (over 80 checks against the running app, reads and refusals, plus
  every GET example of the API description), `sh scripts/unit-tests.sh` (the installer checks as
  IRIS `%UnitTest`) and `pytest tests/python` (the engine outside IRIS).
  [.github/workflows/ci.yml](../.github/workflows/ci.yml) runs all three from a clean clone.

## Limitations

- The audit trail refuses updates and deletes from the app and from SQL. An administrator with direct
  access to the database files or globals can still change it, as in any database without a signed log.
- The chance that one of several deliveries comes treats each truck as independent, and the lines of one
  truck as one. We measured it: on the 16 past mornings, two trucks of one supplier both missed the day in
  6.1% of the pairs, two of different suppliers in 6.2%, so one supplier's trucks are not late together in
  this data. Something that stops every road at once (a storm, a strike) is not in that number. The 224
  answers behind "any one of nine" had no miss at all, so they show it was never wrong, not how often a
  "99%" fails.
- We changed the engine after seeing the first backtest on these same 16 mornings, so the new score
  is not a test on days nobody had looked at. The data has no later days, so the held-out check above
  (learned on Dec 3, asked on the 7 mornings after) is the closest to one, and it scores a little
  worse: Brier 0.206 against 0.180.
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
| Completing an issue workflow reads `EnsLib_Workflow.TaskResponse` as the signed-in user, so a planner without that table gets a 500 | One `GRANT SELECT` on it for the approver role |
| When an analysis starts to wait, SCO copies its severity and urgency over the issue's, blank ones included | The analysis takes both from the issue first, and a check reads them back |
| SCO queues issue analyses one every 30 seconds | The installer sets its queue to every 5, so the options are there when Sam looks |
| Scenario Analysis rule names accept letters and digits only, and a template update needs each rule, then each component, then the template synced apart | Rule names like `BOCallSupplier`; `WhatIf.Install` syncs in that order, so a rebuild updates the template in place |
| SCO's snapshot clean-up task exists but is not scheduled in the image | The install schedules it every night at 03:15 |
| SCO's predicted inventory still counts expired lots | The engine leaves them out and suggests writing them off |
| IPM does not install in `SC` or `USER` on the SCO Community image (sco-bug-reports issue 33) | Install it in `%SYS` and map it into `SC` ([docs/IPM.md](IPM.md)) |
