# The build in one page

The full diary, with every decision and every mistake, is in Portuguese: [DIARIO.md](DIARIO.md).
This is the short version.

**The question.** The contest asks whether Sam would use this on a Monday morning in December. A list of
what is late does not answer that. We set out to say which store orders will ship on time, with what
chance, and what Sam can do today about the rest, and to prove each number.

| When | What we built | What we learned |
|---|---|---|
| Dec 7 | One-command install, on-time KPIs, next lot API, humidity with SCO issues, the simulation, the buy plan, the backtest | The SCO loader skips `BOM.csv`; SCO's own cubes judge lateness with the real clock, so the same data gives other numbers each day. We pin the business date |
| Dec 8 | Undo, audit trail field by field, runnable API page, storm week dataset, SCO issue analysis, Power BI, IPM package | The KPI and issue APIs expect a web request and stop when called from inside IRIS |
| Dec 9 | Order promising: a new order is checked against every accepted one and becomes an SCO sales order | Saved goals looked good and helped nobody: a store asks for an order, not a goal. We replaced them |
| Dec 9 and 10 | Today as a list by the hour, printable, each tick saying what it writes | The first screen showed everything and said little. One fact now has one number on every screen |
| Dec 10 and after | The delay engine rebuilt | See below |
| Dec 14 | Sam's choice acts inside SCO; the quoted numbers are checked by the build | An analysis that only recommends leaves the work to Sam. Now SCO waits for the answer and carries it out |
| Dec 14 | "Here" at the dock receives the delivery in SCO; the missing part of the first sentence is an SCO issue with options | The app said the orders could ship and SCO's stock did not know. A day's figures and a live stock need a clear line between them: the next morning's run |

## The mistake that taught us most

Our first engine added a past delay to each ETA. It looked reasonable, and the backtest said no: when it
gave 96%, only 77% came true. We could have capped the number. Instead we looked for the cause: in this
data a trip takes about three days whatever the ETA says, so an ETA one day after shipping is met 21% of
the time and one six days after, 99%. The engine now counts days on the road, the trucks still travelling
included. The error went from 0.207 to 0.180, and when it says 96%, 97% comes true.

A second one almost got through. The daily simulation kept using the old model because SCO writes
"Delivered" and our code compared it with "DELIVERED". Every check passed. It showed only when we compared
the output before and after and found them identical. The build now fails if a shipment is not using the
travel times.

A third one we found by attacking our own first sentence. Trucks out longer than any past trip were drawn
as arriving at once, so the latest trucks were the most certain. They now start their trip over.

A fourth: one drawer said skipping an order delays 83 baskets and, below, that doing nothing delays 131.
Both sums were right, but the first sentence described another one. Every check compared a number with the
database, and none compared two sentences of the app. One does now, and it fails the build.

An outside review said "over 99%" assumes trucks are independent. Before changing the model we measured
it: two trucks of one supplier both missed the day in 6.1% of the pairs, two of different suppliers in
6.2%. They are not late together in this data, so the model stays and the proof is on the Proof screen.
On the way we found a real defect: the simulation drew each line of one truck on its own day. A truck now
has one draw, and its parts come together.

## What we would do next

- Test the odds on mornings that nobody has looked at yet, as soon as there is newer data.
- Use real rack positions and a sensor in each zone instead of an estimate per zone.
