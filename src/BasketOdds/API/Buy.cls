/// Buy plan: what to buy, from whom and by when so the accepted orders and the
/// demand plan ship on time without stock that expires unused, which open
/// purchase lines to reduce, and the effect of both measured in the full
/// simulation. Comes from the newest odds run (BuyLine, BuyCut, BuyNeed).
Class BasketOdds.API.Buy
{

/// item: optional part, to add its day-by-day need.
ClassMethod Report(item As %String = "") As %DynamicObject
{
    set item = $zconvert($zstrip(item, "<>W"), "U")
    if (item '= "") && (item '? 1.32(1AN,1"-",1"_")) {
        throw ##class(BasketOdds.API.Error).New(400, "item must be a part id, for example ?item=PART008")
    }
    set runId = ##class(BasketOdds.Engine.Odds).LatestRun()
    if runId = "" {
        throw ##class(BasketOdds.API.Error).New(404, "No odds run yet: run BasketOdds.Engine.Odds")
    }
    set run = ##class(BasketOdds.Data.OddsRun).%OpenId(runId)
    set asOf = run.asOf

    set buys = []
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT b.partId, p.name, b.lineNo, b.needDay, b.arriveBy, b.coversTo, "
        _ "b.units, b.unitsTypical, b.unitsLate, b.supplierId, b.orderBy, b.leadDaysP90, b.alternatives, b.unitCost, "
        _ "b.value, b.expiredUnits, b.capacityPerWeek, b.unitsBeyondCapacity FROM BasketOdds_Data.BuyLine b LEFT JOIN SC_Data.Product p ON p.uid = b.partId "
        _ "WHERE b.oddsRun = ? ORDER BY b.orderBy, b.partId, b.lineNo", runId)
    while rs.%Next() {
        if rs.supplierId = "" {
            set action = "No supplier has delivered this part before: find a source to have it by " _ $zdate(rs.arriveBy, 3) _ "."
        } else {
            set action = $select(rs.orderBy <= asOf: "Order today", 1: "Order by " _ $zdate(rs.orderBy, 3))
                _ " from " _ rs.supplierId _ ": " _ $fnumber(rs.units, ",", 0) _ " units, to arrive by "
                _ $zdate(rs.arriveBy, 3) _ " (90% of its past deliveries took " _ rs.leadDaysP90 _ " days or less)."
            set:rs.unitsLate>0 action = action _ " " _ $fnumber(rs.unitsLate, ",", 0) _ " units were due earlier and ship late."
            set:rs.unitsBeyondCapacity>0 action = action _ " " _ $fnumber(rs.unitsBeyondCapacity, ",", 0) _ " more units are needed than any supplier in time has taken in a week: find another source."
        }
        do buys.%Push({
            "item": (rs.partId), "itemName": (rs.name), "purchase": (+rs.lineNo),
            "neededFrom": ($zdate(rs.needDay, 3)), "arriveBy": ($zdate(rs.arriveBy, 3)),
            "coversDueDatesTo": ($zdate(rs.coversTo, 3)),
            "units": (+rs.units), "unitsTypical": (+rs.unitsTypical), "unitsLate": (+rs.unitsLate),
            "supplier": (rs.supplierId), "orderBy": ($select(rs.orderBy = "": "", 1: $zdate(rs.orderBy, 3))),
            "leadDaysP90": (rs.leadDaysP90), "alsoInTime": (rs.alternatives),
            "unitCost": (+rs.unitCost), "value": (+rs.value), "expiredUnitsChecked": (+rs.expiredUnits),
            "capacityPerWeek": ($select(rs.capacityPerWeek = "": "", 1: +rs.capacityPerWeek)), "unitsBeyondCapacity": (+rs.unitsBeyondCapacity),
            "action": (action)
        })
    }

    set cuts = []
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT c.orderLineRef, c.supplierId, c.partId, p.name, c.units, "
        _ "c.plannedDay, c.cutUnits, c.keepUnits, c.expiredMean, c.value FROM BasketOdds_Data.BuyCut c "
        _ "LEFT JOIN SC_Data.Product p ON p.uid = c.partId WHERE c.oddsRun = ? ORDER BY c.value DESC", runId)
    while rs.%Next() {
        do cuts.%Push({
            "purchaseOrderLine": (rs.orderLineRef), "supplier": (rs.supplierId), "item": (rs.partId),
            "itemName": (rs.name), "units": (+rs.units), "requestedShip": ($zdate(rs.plannedDay, 3)),
            "reduceBy": (+rs.cutUnits), "keep": (+rs.keepUnits), "value": (+rs.value),
            "action": ($select(rs.keepUnits = 0: "Cancel the line", 1: "Reduce the line to " _ $fnumber(rs.keepUnits, ",", 0) _ " units")
                _ " with " _ rs.supplierId _ ": in 9 futures out of 10 at least " _ $fnumber(rs.cutUnits, ",", 0)
                _ " units would expire before any basket can use them.")
        })
    }

    set answer = {
        "asOf": ($zdate(asOf, 3)),
        "horizon": ($zdate(run.horizon, 3)),
        "rules": [
            "Demand per part comes from the baskets: accepted store orders (an order already late is due today), then the demand plan net of the orders already placed, through the recipe (BOM).",
            "A lot counts for a due day only if it is in the warehouse by then and still has 21 days of shelf life after it. First expiring first.",
            "Quantities are enough in 9 of the simulated futures out of 10 (supplier delays drawn from their past deliveries).",
            "One purchase only serves due days until its shelf life drops under 21 days: a later need is a new purchase, not a bigger one.",
            "Order day: the supplier's 90th percentile lead time for the part, counted back from the arrival day. Among suppliers still in time, the one that can be ordered last.",
            "Assumed: the supplier accepts the quantity (the data has no supplier capacity). Value at the average unit cost of the part."
        ],
        "oddsRun": (runId),
        "check": (##class(%DynamicObject).%FromJSON(run.buyCheck)),
        "checkMeaning": "Full simulation, same futures: orders and baskets on time and shelf-life loss (US dollars) now, with the purchases, with the reductions, and with both.",
        "buy": (buys),
        "reduce": (cuts)
    }
    if item '= "" {
        set days = []
        set rs = ##class(BasketOdds.API.SQL).Run("SELECT dueDay, demand, needTypical, needP90 FROM BasketOdds_Data.BuyNeed "
            _ "WHERE oddsRun = ? AND partId = ? ORDER BY dueDay", runId, item)
        while rs.%Next() {
            do days.%Push({"day": ($zdate(rs.dueDay, 3)), "due": (+rs.demand),
                "stillToArriveTypical": (+rs.needTypical), "stillToArriveWith90": (+rs.needP90)})
        }
        if days.%Size() = 0 {
            throw ##class(BasketOdds.API.Error).New(404, "No demand for item " _ item _ " in this run")
        }
        set answer.item = item
        set answer.byDay = days
        set answer.byDayMeaning = "Per due day: units of the item due, and units that still have to arrive, from today to that day, so everything due so far ships on time."
    }
    quit answer
}

}
