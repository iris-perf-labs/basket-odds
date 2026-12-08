/// Glossary behind the "?" next to every number: what it means and how it is
/// computed, by field name as the API answers it. GET /explain lists them all,
/// ?field= answers one. BasketOdds.Setup.ExplainCheck keeps it complete.
Class BasketOdds.API.Explain
{

ClassMethod Glossary() As %DynamicObject
{
    set g = {}
    do g.%Set("approvedHere", {"meaning": "Units of purchases approved in Basket Odds that SCO does not show as a purchase order yet.", "how": "Sum of units of buy actions with status approved. They already count as on the way in the simulation."})
    do g.%Set("baskets", {"meaning": "Number of baskets: in a goal, the baskets asked for; in an order, the baskets it still has to ship.", "how": "Goal: as typed. Order: units ordered minus units already shipped, summed over the lines with something left."})
    do g.%Set("basketsOnTime", {"meaning": "Baskets shipped by their due day: store orders by the committed day and demand plan baskets by the end of their week.", "how": "Average over the simulated futures (same futures with and without a change, so the difference is the change)."})
    do g.%Set("bias", {"meaning": "How far the humidity estimate of a zone is from its sensor, on average, with the sign: positive means the sensor reads damper than the estimate.", "how": "Average of reading minus estimate, in percentage points of relative humidity, over the hours with a sensor reading."})
    do g.%Set("breaking", {"meaning": "Rows of the table that break this data rule.", "how": "Count of rows matching the rule in SCO, run by the data health check."})
    do g.%Set("brier", {"meaning": "Brier score of the arrival odds in the backtest: 0 is perfect, lower is better.", "how": "Average of (chance given - what happened)^2 over every question asked in the past, where what happened is 1 or 0."})
    do g.%Set("brierPlainShare", {"meaning": "Brier score of the plain guess: the share of on-time deliveries of the supplier, the same for every shipment.", "how": "Same formula as brier, with the supplier's past on-time share as the chance."})
    do g.%Set("buyValue", {"meaning": "Value of the purchases the buy plan suggests, in US dollars.", "how": "Sum of units x average unit cost of the part, for purchases with a known supplier."})
    do g.%Set("cameTrue", {"meaning": "In this band of chances, the share of questions that came true.", "how": "Questions whose chance fell in the band; count of the ones that happened divided by the count. Close to meanChance means calibrated."})
    do g.%Set("chance", {"meaning": "Chance of making it, from 0 to 1.", "how": "Share of the simulated futures in which it happens (for a goal: the baskets are ready by the day)."})
    do g.%Set("chanceShort", {"meaning": "Chance that this part is what is missing for the goal.", "how": "Share of the simulated futures in which this part is short on the goal day."})
    do g.%Set("covered", {"meaning": "Parts covered until the horizon in 9 futures out of 10.", "how": "Parts with no due day short in the 90% need of the newest run."})
    do g.%Set("cutValue", {"meaning": "Value of the purchase order units the plan suggests to cut, in US dollars.", "how": "Sum of units to cut x average unit cost of the part."})
    do g.%Set("cutoffs", {"meaning": "Past dates the backtest stood on to ask its questions.", "how": "Number of distinct cutoff dates: on each one, only what was known that day was used."})
    do g.%Set("daysCovered90", {"meaning": "Days the part lasts, counting the business date as day 1, in 9 futures out of 10.", "how": "From the newest run: days until the first due day that would ship late with what is on hand and on the way. 0 means short already."})
    do g.%Set("daysLeft", {"meaning": "Days of shelf life left on the business date.", "how": "Expiration day minus the business date."})
    do g.%Set("deliveries", {"meaning": "Deliveries on the way for this part.", "how": "Shipments in transit, open purchase order lines and approved purchases for the part."})
    do g.%Set("due", {"meaning": "Units of the part due that day.", "how": "Accepted store orders and the demand plan, through the recipes (BOM)."})
    do g.%Set("dueToHorizon", {"meaning": "Units of the part due from today to the horizon.", "how": "Accepted store orders and the demand plan, through the recipes (BOM), from the newest run."})
    do g.%Set("expired", {"meaning": "Units already past their expiration date on the business date, still counted as stock in SCO.", "how": "Sum of quantity of lots whose expiration day is before the business date."})
    do g.%Set("expiredUnits", {"meaning": "Units already expired on the business date.", "how": "Sum of quantity of lots whose expiration day is before the business date."})
    do g.%Set("expiredUnitsChecked", {"meaning": "Units of this purchase that expire unused, checked in the full simulation.", "how": "Average over the futures of the units of this purchase still in stock when they expire."})
    do g.%Set("expiredValue", {"meaning": "Shelf-life loss in US dollars: stock that expires unused before the horizon.", "how": "Average over the futures of expired units x average unit cost of the part."})
    do g.%Set("from", {"meaning": "Lower end of the band of chances.", "how": "Bands of 0.1: from is included, to is not (the last band includes 1)."})
    do g.%Set("futures", {"meaning": "Simulated futures behind the odds.", "how": "Number of Monte Carlo runs; each draws supplier delays from their past deliveries."})
    do g.%Set("futuresForOptions", {"meaning": "Simulated futures used to measure options (buy plan, expedite).", "how": "Fewer than the odds run, the same seed, so options are compared on the same futures."})
    do g.%Set("gainBaskets", {"meaning": "Baskets that ship on time in addition if this delivery arrives by the planned day.", "how": "Simulation with and without the delivery forced to its planned day, same futures; the difference."})
    do g.%Set("gainOrders", {"meaning": "Store orders that ship on time in addition if this delivery arrives by the planned day.", "how": "Simulation with and without the delivery forced to its planned day, same futures; the difference."})
    do g.%Set("inTransit", {"meaning": "Units shipped by suppliers and not delivered yet.", "how": "Sum of shipped quantity of SCO supply shipments with status SHIPPED."})
    do g.%Set("keep", {"meaning": "Units the purchase order line keeps after the cut.", "how": "Units still to come on the line minus the units to cut."})
    do g.%Set("leadDaysP90", {"meaning": "Days from order to arrival that 9 of 10 past deliveries of this supplier did not exceed.", "how": "90th percentile of order placed to arrival, from SCO deliveries of this part by this supplier."})
    do g.%Set("leadTimesSeen", {"meaning": "Past deliveries the arrival estimate is drawn from.", "how": "Count of past lead times of the supplier for the part, or of the part's other suppliers when it has none."})
    do g.%Set("lotsChecked", {"meaning": "Lots of the item looked at to pick the next one.", "how": "Lots in stock with quantity above 0."})
    do g.%Set("meanAbsError", {"meaning": "Typical gap between the humidity estimate of a zone and its sensor, in percentage points.", "how": "Average of the absolute difference between reading and estimate over the hours with a sensor reading."})
    do g.%Set("meanChance", {"meaning": "Average chance given to the questions in this band.", "how": "Mean of the chances in the band; compare with cameTrue."})
    do g.%Set("minDays", {"meaning": "Days of shelf life a lot needs to go to a store.", "how": "21 by default; can be changed with ?minDays=."})
    do g.%Set("missingByHorizon90", {"meaning": "Units still to buy so everything due until the horizon ships on time, in 9 futures out of 10.", "how": "90% need on the last due day of the newest run (BuyNeed)."})
    do g.%Set("mostTypical", {"meaning": "Most baskets ready by the day in the typical future.", "how": "Median over the futures of the baskets that can be built by the day."})
    do g.%Set("mostWith90", {"meaning": "Most baskets ready by the day in 9 futures out of 10.", "how": "10th percentile over the futures of the baskets that can be built by the day."})
    do g.%Set("need", {"meaning": "Units of the part needed for the goal.", "how": "Baskets x units of the part per basket (recipe)."})
    do g.%Set("newPurchasesExpired", {"meaning": "Units of the suggested purchases that would expire unused.", "how": "Full simulation with the purchases; average over the futures."})
    do g.%Set("onHand", {"meaning": "Units in SCO stock with an expiration date.", "how": "Sum of quantity of the lots with quantity above 0."})
    do g.%Set("onOrder", {"meaning": "Units on open purchase orders not shipped yet.", "how": "Per open or partly shipped purchase order line: quantity minus shipped, when above 0."})
    do g.%Set("ordersOnTime", {"meaning": "Store orders shipped by their committed day.", "how": "Average over the simulated futures (same futures with and without a change)."})
    do g.%Set("otherUsableLots", {"meaning": "Other lots of the item that could also go to a store.", "how": "Lots with enough shelf life besides the one picked."})
    do g.%Set("peakMeasured", {"meaning": "Highest relative humidity the zone sensor read, in percent.", "how": "Maximum of the sensor readings of the zone loaded with the scenario."})
    do g.%Set("perBasket", {"meaning": "Units of the part in one basket.", "how": "From the recipe (BOM) of the product."})
    do g.%Set("points", {"meaning": "Questions in this band of chances.", "how": "Count of backtest questions whose chance fell in the band."})
    do g.%Set("projectedExpiredUnits", {"meaning": "Units expected to expire unused by the horizon.", "how": "Average over the simulated futures of units left in stock past their expiration."})
    do g.%Set("projectedExpiredValue", {"meaning": "Value expected to expire unused by the horizon, in US dollars.", "how": "projectedExpiredUnits x average unit cost of the part."})
    do g.%Set("purchase", {"meaning": "Number of the purchase for the part, in arrival order.", "how": "1 is the first purchase to arrive; a later need is a new purchase, not a bigger one."})
    do g.%Set("quantity", {"meaning": "Units in the lot.", "how": "From SCO stock."})
    do g.%Set("questions", {"meaning": "Questions asked in the backtest.", "how": "One per shipment and cutoff: will it arrive by its target day?"})
    do g.%Set("readings", {"meaning": "Hourly sensor readings of the zone in use.", "how": "Count of zone-hours where a sensor reading replaced the estimate."})
    do g.%Set("reduceBy", {"meaning": "Units to cut from the purchase order line.", "how": "Units that expire before any basket can use them in 9 futures out of 10."})
    do g.%Set("rows", {"meaning": "Rows in the table.", "how": "Count in SCO."})
    do g.%Set("rowsLooked", {"meaning": "Rows the rule looked at.", "how": "Count of rows the rule applies to."})
    do g.%Set("rowsToFix", {"meaning": "Rows that break at least one rule.", "how": "Sum over the rules of the rows breaking them; a row breaking two rules counts twice."})
    do g.%Set("rowsWithFindings", {"meaning": "Rows that break a data rule, all tables together.", "how": "Sum of rows breaking each rule in the newest data health check."})
    do g.%Set("rules", {"meaning": "Data rules checked.", "how": "Rules of the data health check, per table or in total."})
    do g.%Set("rulesWithFindings", {"meaning": "Data rules with at least one row breaking them.", "how": "Count of rules with findings in the newest data health check."})
    do g.%Set("runs", {"meaning": "Simulated futures behind this answer.", "how": "Number of Monte Carlo runs, same seed as the odds run."})
    do g.%Set("score", {"meaning": "Data health of the table, 100 means nothing to fix.", "how": "Share of rows that break no rule; a row breaking two rules counts twice, so the score can only be lower than the truth."})
    do g.%Set("seconds", {"meaning": "Time the simulation run took.", "how": "Wall-clock seconds from start to end of the run."})
    do g.%Set("seed", {"meaning": "Seed of the random draws.", "how": "Fixed, so the same data gives the same answer."})
    do g.%Set("share", {"meaning": "Share of the rows that break the rule, in percent.", "how": "breaking / rowsLooked x 100."})
    do g.%Set("shelfLifeDaysForStores", {"meaning": "Days of shelf life a lot needs to go to a store.", "how": "21, the rule of the contest."})
    do g.%Set("shipments", {"meaning": "Supply shipments the backtest asked about.", "how": "Distinct delivered shipments that had a question at one of the cutoffs."})
    do g.%Set("short", {"meaning": "Parts that run out within 7 days in 1 future out of 10.", "how": "Parts whose first short due day in the 90% need is within 7 days of the business date."})
    do g.%Set("shortTypical", {"meaning": "Units of the part missing in the typical future.", "how": "Median over the futures of units short on the day."})
    do g.%Set("shortWith90", {"meaning": "Units of the part missing in 1 future out of 10.", "how": "90th percentile over the futures of units short on the day."})
    do g.%Set("skill", {"meaning": "How much better the odds are than the plain guess: 1 is perfect, 0 is no better, below 0 is worse.", "how": "1 - brier / brier of the plain guess."})
    do g.%Set("stillToArriveTypical", {"meaning": "Units that still have to arrive, from today to that day, in the typical future.", "how": "Median over the futures of the cumulative short of the part."})
    do g.%Set("stillToArriveWith90", {"meaning": "Units that still have to arrive, from today to that day, in 9 futures out of 10.", "how": "90th percentile over the futures of the cumulative short of the part."})
    do g.%Set("storeReady", {"meaning": "Units with more than 21 days of shelf life left: they can still go to a store.", "how": "Sum of quantity of lots expiring more than 21 days after the business date."})
    do g.%Set("strandedUnits", {"meaning": "Units that cannot go to a store anymore but have not expired by the horizon.", "how": "Average over the futures of units under 21 days of shelf life and not expired."})
    do g.%Set("to", {"meaning": "Upper end of the band of chances.", "how": "Bands of 0.1: from is included, to is not (the last band includes 1)."})
    do g.%Set("under21Days", {"meaning": "Units with 21 days of shelf life or less: no longer for a store.", "how": "Sum of quantity of lots expiring from the business date to 21 days after it."})
    do g.%Set("under21Units", {"meaning": "Units with 21 days of shelf life or less: no longer for a store.", "how": "Sum of quantity of lots expiring from the business date to 21 days after it."})
    do g.%Set("under21Value", {"meaning": "Value of the units with 21 days of shelf life or less, in US dollars.", "how": "under21Units x average unit cost of the part."})
    do g.%Set("unitCost", {"meaning": "Average unit cost of the part, in US dollars.", "how": "Total value / total quantity of the SCO purchase order lines of the part."})
    do g.%Set("units", {"meaning": "Units of the part.", "how": "As suggested, decided or asked for."})
    do g.%Set("unitsExpiredUnused", {"meaning": "Units of this purchase that expire unused.", "how": "Average over the futures of units of the purchase still in stock when they expire."})
    do g.%Set("unitsLate", {"meaning": "Units due before this purchase can arrive: they ship late.", "how": "Units due before the arrival day of the purchase."})
    do g.%Set("unitsLikelyByDue", {"meaning": "Units on the way likely to arrive by the goal day.", "how": "Per delivery: units x chance it arrives by the day, summed."})
    do g.%Set("unitsTypical", {"meaning": "Units needed in the typical future (half the futures need more).", "how": "Median of the need over the futures."})
    do g.%Set("usableUnits", {"meaning": "Units with enough shelf life to go to a store.", "how": "Sum of quantity of lots expiring more than 21 days after the business date."})
    do g.%Set("value", {"meaning": "Value in US dollars.", "how": "Units x average unit cost of the part."})
    do g.%Set("watch", {"meaning": "Parts that run out after 7 days but before the horizon, in 1 future out of 10.", "how": "Parts whose first short due day in the 90% need is after the first week."})
    do g.%Set("with", {"meaning": "Value with the change being tested.", "how": "Same simulation and futures as without; see the field it belongs to."})
    do g.%Set("without", {"meaning": "Value without the change being tested.", "how": "Same simulation and futures as with; see the field it belongs to."})
    quit g
}

ClassMethod Report(field As %String = "") As %DynamicObject
{
    set g = ..Glossary()
    set field = $zstrip(field, "<>W")
    if field = "" {
        quit {"fields": (g), "note": "Same field name can appear in several answers; the meaning is the same."}
    }
    if 'g.%IsDefined(field) {
        throw ##class(BasketOdds.API.Error).New(404, "No explanation for " _ field)
    }
    quit {"field": (field), "meaning": (g.%Get(field).meaning), "how": (g.%Get(field).how)}
}

}
