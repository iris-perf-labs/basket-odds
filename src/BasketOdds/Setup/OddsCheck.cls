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
        kill want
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

        write "Odds check: run ", runId, ", ", orders, " open orders (", late, " already late, ", baskets, " baskets), ",
            weeks, " plan weeks, ", items, " items with shelf-life loss", !
        if errors '= "" {
            set sc = $$$ERROR($$$GeneralError, "Odds differ: " _ $listtostring(errors, "; "))
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

}
