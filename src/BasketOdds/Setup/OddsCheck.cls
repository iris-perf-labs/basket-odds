/// Checks the newest odds run against plain SQL, computed here without the
/// engine's code:
///   - one row per open store order that still has something to ship, with
///     the same number of baskets left, and the same orders already late;
///   - the demand plan still open (plan minus orders placed for that week,
///     spread over the days, from the business date to the horizon), per
///     product and week;
///   - every basket of the plan is counted once: on time + late + never = planned;
///   - chances are between 0 and 1, parts-on-time is never below on-time, and
///     an order already late has no chance of being on time.
Class BasketOdds.Setup.OddsCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK
    try {
        set errors = ""
        set runId = ##class(BasketOdds.Engine.Odds).LatestRun()
        if runId = "" {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "No odds run to check"))
        }
        set run = ##class(BasketOdds.Data.OddsRun).%OpenId(runId)
        set asOf = run.asOf, horizon = run.horizon

        // Open orders with something left to ship, straight from the SCO tables.
        // %EXACT: IRIS groups strings in upper case, and the uids are lower case.
        set sql = "SELECT %EXACT(o.uid) AS uid, o.committedShipDate, SUM(l.quantity - ISNULL((SELECT SUM(s.quantityShipped) "
            _ "FROM SC_Data.SalesShipmentLine s WHERE s.salesOrderLineId = l.uid), 0)) AS baskets "
            _ "FROM SC_Data.SalesOrder o JOIN SC_Data.SalesOrderLine l ON l.salesOrderId = o.uid "
            _ "WHERE o.orderStatus IN ('OPEN', 'PARTIALSHIP') "
            _ "AND l.quantity > ISNULL((SELECT SUM(s.quantityShipped) FROM SC_Data.SalesShipmentLine s "
            _ "WHERE s.salesOrderLineId = l.uid), 0) GROUP BY %EXACT(o.uid)"
        set rs = ##class(%SQL.Statement).%ExecDirect(, sql)
        set orders = 0, late = 0, baskets = 0
        kill byOrder
        while rs.%Next() {
            set orders = orders + 1, baskets = baskets + rs.baskets
            set committed = ##class(BasketOdds.Cube.Fn).Day(rs.committedShipDate)
            set:committed<asOf late = late + 1
            set byOrder(rs.uid) = rs.baskets
        }
        &sql(SELECT COUNT(*), SUM(baskets), SUM(CASE WHEN alreadyLate = 1 THEN 1 ELSE 0 END)
             INTO :gotOrders, :gotBaskets, :gotLate FROM BasketOdds_Data.OrderOdds WHERE oddsRun = :runId)
        if (gotOrders '= orders) || (gotBaskets '= baskets) || (gotLate '= late) {
            set errors = errors _ $listbuild("orders engine " _ gotOrders _ "/" _ gotBaskets _ "/" _ gotLate
                _ " sql " _ orders _ "/" _ baskets _ "/" _ late _ " (orders/baskets/already late)")
        }
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT orderUid, baskets FROM BasketOdds_Data.OrderOdds WHERE oddsRun = ?", runId)
        set wrong = 0
        while rs.%Next() {
            set:$get(byOrder(rs.orderUid))'=rs.baskets wrong = wrong + 1
        }
        if wrong {
            set errors = errors _ $listbuild(wrong _ " orders with a different number of baskets left")
        }

        // The part named as the cause is a real part of a recipe, or empty.
        &sql(SELECT COUNT(*) INTO :badPart FROM BasketOdds_Data.OrderOdds WHERE oddsRun = :runId AND blockingPart IS NOT NULL
             AND blockingPart NOT IN (SELECT itemId FROM SC_Data.BOM))
        &sql(SELECT COUNT(*) INTO :badShort FROM BasketOdds_Data.PlanOdds WHERE oddsRun = :runId AND shortPart IS NOT NULL
             AND shortPart NOT IN (SELECT itemId FROM SC_Data.BOM))
        if badPart || badShort {
            set errors = errors _ $listbuild(badPart _ " orders and " _ badShort _ " plan weeks name a cause that is not a part")
        }

        // Chances that cannot be.
        &sql(SELECT COUNT(*) INTO :bad FROM BasketOdds_Data.OrderOdds WHERE oddsRun = :runId
             AND (pOnTime < 0 OR pOnTime > 1 OR pParts < 0 OR pParts > 1 OR pOnTime > pParts
                  OR (alreadyLate = 1 AND pOnTime > 0)))
        if bad {
            set errors = errors _ $listbuild(bad _ " orders with impossible chances")
        }

        // Demand plan still open, per product and week.
        kill placed
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT orderUid, committedShip FROM BasketOdds_Data.OrderOdds WHERE oddsRun = ?", runId)
        while rs.%Next() {
            set lines = ##class(%SQL.Statement).%ExecDirect(, "SELECT l.productId, l.quantity - ISNULL((SELECT SUM(s.quantityShipped) "
                _ "FROM SC_Data.SalesShipmentLine s WHERE s.salesOrderLineId = l.uid), 0) AS rest "
                _ "FROM SC_Data.SalesOrderLine l WHERE l.salesOrderId = ?", rs.orderUid)
            while lines.%Next() {
                set:lines.rest>0 placed(lines.productId, rs.committedShip) = $get(placed(lines.productId, rs.committedShip)) + lines.rest
            }
        }
        kill want, planDay
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, startDate, timeFrameDays, quantity FROM SC_Data.DemandPlan")
        while rs.%Next() {
            set start = ##class(BasketOdds.Cube.Fn).Day(rs.startDate), days = rs.timeFrameDays
            set already = 0
            for d = start:1:start + days - 1 {
                set already = already + $get(placed(rs.productId, d))
            }
            set rest = rs.quantity - already
            set:rest<0 rest = 0
            for i = 0:1:days - 1 {
                set day = start + i
                set units = rest \ days + (i < (rest # days))
                if (units > 0) && (day >= asOf) && (day <= horizon) {
                    set want(rs.productId, start) = $get(want(rs.productId, start)) + units
                    set planDay(rs.productId, day) = $get(planDay(rs.productId, day)) + units
                }
            }
        }
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, weekStart, planned, onTimeMean, lateMean, neverMean "
            _ "FROM BasketOdds_Data.PlanOdds WHERE oddsRun = ?", runId)
        set weeks = 0, mismatch = "", leak = 0
        kill seen
        while rs.%Next() {
            set weeks = weeks + 1, seen(rs.productId, rs.weekStart) = 1
            if $get(want(rs.productId, rs.weekStart)) '= rs.planned {
                set mismatch = mismatch _ $listbuild(rs.productId _ " " _ $zdate(rs.weekStart, 3) _ " engine " _ rs.planned _ " sql " _ $get(want(rs.productId, rs.weekStart)))
            }
            // Rounded to one decimal each, so allow a little.
            set:$zabs(rs.onTimeMean + rs.lateMean + rs.neverMean - rs.planned)>0.2 leak = leak + 1
        }
        set p = ""
        for {
            set p = $order(want(p))
            quit:p=""
            set w = ""
            for {
                set w = $order(want(p, w))
                quit:w=""
                set:'$data(seen(p, w)) mismatch = mismatch _ $listbuild(p _ " " _ $zdate(w, 3) _ " missing in the engine")
            }
        }
        if mismatch '= "" {
            set errors = errors _ $listbuild("plan: " _ $listtostring(mismatch, ", "))
        }
        if leak {
            set errors = errors _ $listbuild(leak _ " plan weeks where on time + late + never differs from planned")
        }

        // Shelf life: lots expired and under 21 days per item, unit cost, and
        // what cannot be (stock already expired always ends up as loss; a
        // purchase line cannot lose more units than it has).
        kill shelf
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT %EXACT(productId) AS item, expirationDate, quantity "
            _ "FROM SC_Data.ProductInventory WHERE quantity > 0")
        while rs.%Next() {
            set day = ##class(BasketOdds.Cube.Fn).Day(rs.expirationDate)
            set kind = $select(day < asOf: "expired", day <= (asOf + run.mrslDays): "under21", 1: "usable")
            set shelf(rs.item, kind) = $get(shelf(rs.item, kind)) + rs.quantity
            set:kind'="usable" shelf(rs.item, kind, "lots") = $get(shelf(rs.item, kind, "lots")) + 1
        }
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT %EXACT(productId) AS item, SUM(value) / SUM(quantity) AS cost "
            _ "FROM SC_Data.PurchaseOrderLine GROUP BY %EXACT(productId)")
        while rs.%Next() {
            set shelf(rs.item, "cost") = $fnumber(rs.cost, "", 2)
        }
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT partId, unitCost, expiredLots, expiredUnits, expiredValue, "
            _ "under21Lots, under21Units, usableUnits, projectedExpiredUnits FROM BasketOdds_Data.ShelfLoss WHERE oddsRun = ?", runId)
        set items = 0, shelfWrong = ""
        while rs.%Next() {
            set items = items + 1, i = rs.partId
            set want = +$get(shelf(i, "expired")) _ "/" _ +$get(shelf(i, "expired", "lots")) _ "/" _ +$get(shelf(i, "under21"))
                _ "/" _ +$get(shelf(i, "under21", "lots")) _ "/" _ +$get(shelf(i, "usable")) _ "/" _ +$get(shelf(i, "cost"))
            set got = rs.expiredUnits _ "/" _ rs.expiredLots _ "/" _ rs.under21Units _ "/" _ rs.under21Lots _ "/" _ rs.usableUnits
                _ "/" _ +rs.unitCost
            set:want'=got shelfWrong = shelfWrong _ $listbuild(i _ " engine " _ got _ " sql " _ want)
            set:rs.projectedExpiredUnits<rs.expiredUnits shelfWrong = shelfWrong _ $listbuild(i _ " projects less loss than what is already expired")
            set:$zabs(rs.expiredValue - (rs.expiredUnits * rs.unitCost))>0.01 shelfWrong = shelfWrong _ $listbuild(i _ " expired value")
        }
        if shelfWrong '= "" {
            set errors = errors _ $listbuild("shelf life (expired units/lots/under-21 units/lots/usable/unit cost): "
                _ $listtostring(shelfWrong, ", "))
        }
        &sql(SELECT COUNT(*) INTO :badCuts FROM BasketOdds_Data.PurchaseCut WHERE oddsRun = :runId
             AND (expiredUnits > units OR expiredUnits * 2 < units))
        if badCuts {
            set errors = errors _ $listbuild(badCuts _ " purchase lines to review with impossible numbers")
        }

        // Buy plan. Units due per part and day, rebuilt here from the recipe:
        // open orders (an order already late is due today), then the plan.
        kill recipe, due
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT productId, itemId, quantity FROM SC_Data.BOM "
            _ "WHERE isAlternate IS NULL OR isAlternate = 0")
        while rs.%Next() {
            set recipe(rs.productId, rs.itemId) = rs.quantity
        }
        kill both
        merge both("orders") = placed, both("plan") = planDay
        set source = ""
        for {
            set source = $order(both(source))
            quit:source=""
            set p = ""
            for {
                set p = $order(both(source, p))
                quit:p=""
                set d = ""
                for {
                    set d = $order(both(source, p, d), 1, units)
                    quit:d=""
                    set day = $select(d < asOf: asOf, 1: d)
                    set part = ""
                    for {
                        set part = $order(recipe(p, part), 1, per)
                        quit:part=""
                        set due(part, day) = $get(due(part, day)) + (units * per)
                    }
                }
            }
        }
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT partId, dueDay, demand, needTypical, needP90 "
            _ "FROM BasketOdds_Data.BuyNeed WHERE oddsRun = ? ORDER BY partId, dueDay", runId)
        set buyWrong = "", needRows = 0, prevPart = "", prev = 0
        kill seenDue, lastNeed
        while rs.%Next() {
            set needRows = needRows + 1, seenDue(rs.partId, rs.dueDay) = 1
            set:rs.partId'=prevPart prev = 0, prevPart = rs.partId
            if $get(due(rs.partId, rs.dueDay)) '= rs.demand {
                set buyWrong = buyWrong _ $listbuild(rs.partId _ " " _ $zdate(rs.dueDay, 3) _ " due engine " _ rs.demand
                    _ " sql " _ $get(due(rs.partId, rs.dueDay)))
            }
            if (rs.needP90 < prev) || (rs.needTypical > rs.needP90) {
                set buyWrong = buyWrong _ $listbuild(rs.partId _ " " _ $zdate(rs.dueDay, 3) _ " need goes down or typical above 90%")
            }
            set prev = rs.needP90, lastNeed(rs.partId) = rs.needP90
        }
        set p = ""
        for {
            set p = $order(due(p))
            quit:p=""
            set d = ""
            for {
                set d = $order(due(p, d))
                quit:d=""
                set:'$data(seenDue(p, d)) buyWrong = buyWrong _ $listbuild(p _ " " _ $zdate(d, 3) _ " due day missing in the engine")
            }
        }
        // Purchases add up to the 90% need, and none lasts longer than the
        // freshest lot of the part allows (shelf life minus 21 days).
        kill fresh, bought
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT %EXACT(productId) AS item, MAX(expirationDate) AS last "
            _ "FROM SC_Data.ProductInventory GROUP BY %EXACT(productId)")
        while rs.%Next() {
            set fresh(rs.item) = ##class(BasketOdds.Cube.Fn).Day(rs.last) - asOf
        }
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT partId, arriveBy, coversTo, units, supplierId, orderBy, leadDaysP90 "
            _ "FROM BasketOdds_Data.BuyLine WHERE oddsRun = ?", runId)
        set buyLines = 0
        while rs.%Next() {
            set buyLines = buyLines + 1, bought(rs.partId) = $get(bought(rs.partId)) + rs.units
            if rs.coversTo - rs.arriveBy > ($get(fresh(rs.partId), 365) - run.mrslDays - 1) {
                set buyWrong = buyWrong _ $listbuild(rs.partId _ " purchase lasts longer than its shelf life")
            }
            if (rs.supplierId '= "") && ((rs.orderBy < asOf) || (rs.orderBy + rs.leadDaysP90 '= rs.arriveBy)) {
                set buyWrong = buyWrong _ $listbuild(rs.partId _ " order day not in time or not arrival minus lead time")
            }
        }
        set p = ""
        for {
            set p = $order(lastNeed(p), 1, n)
            quit:p=""
            set:+$get(bought(p))'=n buyWrong = buyWrong _ $listbuild(p _ " bought " _ +$get(bought(p)) _ " need " _ n)
        }
        // Reductions: an open purchase line, never more than what is left on it.
        kill openLine
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT %EXACT(l.uid) AS uid, l.quantity - ISNULL((SELECT SUM(s.quantityShipped) "
            _ "FROM SC_Data.SupplyShipmentLine s WHERE s.purchaseOrderLineId = l.uid), 0) AS rest "
            _ "FROM SC_Data.PurchaseOrder p JOIN SC_Data.PurchaseOrderLine l ON l.purchaseOrderId = p.uid "
            _ "WHERE p.orderStatus IN ('OPEN', 'PARTIALSHIP')")
        while rs.%Next() {
            set openLine(rs.uid) = rs.rest
        }
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT orderLineRef, units, cutUnits, keepUnits FROM BasketOdds_Data.BuyCut WHERE oddsRun = ?", runId)
        set buyCuts = 0
        while rs.%Next() {
            set buyCuts = buyCuts + 1
            if ($get(openLine(rs.orderLineRef)) '= rs.units) || (rs.cutUnits < 1) || (rs.cutUnits > rs.units) || (rs.keepUnits '= (rs.units - rs.cutUnits)) {
                set buyWrong = buyWrong _ $listbuild(rs.orderLineRef _ " reduction does not match the open line")
            }
        }
        // The promise of the reductions: no basket off the plan.
        set check = ##class(%DynamicObject).%FromJSON(run.buyCheck)
        if check.withCuts.basketsOnTime < (check.now.basketsOnTime - 1) {
            set buyWrong = buyWrong _ $listbuild("reductions take baskets off: " _ check.now.basketsOnTime _ " -> " _ check.withCuts.basketsOnTime)
        }
        if check.withBuys.basketsOnTime < check.now.basketsOnTime {
            set buyWrong = buyWrong _ $listbuild("purchases do not add baskets")
        }
        if buyWrong '= "" {
            set errors = errors _ $listbuild("buy plan: " _ $listtostring(buyWrong, ", "))
        }

        write "Odds check: run ", runId, ", ", orders, " open orders (", late, " already late, ", baskets, " baskets), ",
            weeks, " plan weeks, ", items, " items with shelf-life loss; buy plan: ", needRows, " part-days, ",
            buyLines, " purchases, ", buyCuts, " reductions", !
        if errors '= "" {
            set sc = $$$ERROR($$$GeneralError, "Odds differ: " _ $listtostring(errors, "; "))
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

}
