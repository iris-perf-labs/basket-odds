/// Stock coverage per part: what is on hand (and how much of it can still ship
/// to a store), what is on the way, what is due, and until which day it lasts.
/// On hand and on the way come from SCO (plus purchases approved here, which
/// count as on the way); due and coverage come from the newest odds run
/// (BasketOdds.Data.BuyNeed), the same numbers the buy plan uses.
Class BasketOdds.API.Stock
{

/// item: optional part, to return only that part.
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
    set asOf = ##class(BasketOdds.Config).AsOf(), horizon = ##class(BasketOdds.Config).Horizon()
    do ..Parts(runId, asOf, .parts)
    if (item '= "") && '$data(parts(item)) {
        throw ##class(BasketOdds.API.Error).New(404, "No recipe (BOM) uses " _ item)
    }

    set list = [], counts("short") = 0, counts("watch") = 0, counts("covered") = 0
    set part = ""
    for {
        set part = $order(parts(part))
        quit:part=""
        continue:(item'="")&&(part'=item)
        kill p
        merge p = parts(part)
        set short90 = $get(p("short90")), shortTypical = $get(p("shortTypical"))
        // short: runs out within 7 days in 1 future out of 10; watch: before the horizon.
        set status = $select(short90 = "": "covered", short90 <= (asOf + 7): "short", 1: "watch")
        set counts(status) = counts(status) + 1
        // Short from the business date itself: nothing is covered.
        set lastsTo = $select(short90 = "": horizon, short90 <= asOf: "", 1: short90 - 1)
        do list.%Push({
            "item": (part), "itemName": ($get(p("name"))), "status": (status),
            "onHand": (+$get(p("onHand"))), "storeReady": (+$get(p("storeReady"))),
            "under21Days": (+$get(p("under21"))), "expired": (+$get(p("expired"))),
            "nextExpiry": ($select($get(p("nextExpiry")) = "": "", 1: $zdate(p("nextExpiry"), 3))),
            "inTransit": (+$get(p("transit"))), "onOrder": (+$get(p("onOrder"))), "approvedHere": (+$get(p("approved"))),
            "dueToHorizon": (+$get(p("due"))),
            "lastsTo90": ($select(lastsTo = "": "", 1: $zdate(lastsTo, 3))), "daysCovered90": ($select(lastsTo = "": 0, 1: lastsTo - asOf + 1)),
            "shortFrom90": ($select(short90 = "": "", 1: $zdate(short90, 3))),
            "shortFromTypical": ($select(shortTypical = "": "", 1: $zdate(shortTypical, 3))),
            "missingByHorizon90": (+$get(p("need90"))),
            "sortKey": ($select(short90 = "": horizon + 1, 1: short90))
        })
    }
    // Soonest to run out first.
    set sorted = [], key = ""
    for i = 0:1:list.%Size() - 1 {
        set row = list.%Get(i)
        set order(row.sortKey, row.item) = row
    }
    set k = ""
    for {
        set k = $order(order(k))
        quit:k=""
        set name = ""
        for {
            set name = $order(order(k, name), 1, row)
            quit:name=""
            do row.%Remove("sortKey")
            do sorted.%Push(row)
        }
    }
    quit {
        "asOf": ($zdate(asOf, 3)), "horizon": ($zdate(horizon, 3)), "oddsRun": (runId),
        "summary": {"short": (counts("short")), "watch": (counts("watch")), "covered": (counts("covered"))},
        "rules": [
            "onHand: units in SCO stock with an expiration date. storeReady: more than 21 days of shelf life left on the business date, so they can still go to a store.",
            "On the way: shipments in transit, open purchase order lines net of what was shipped, and purchases approved here since the data's day (ordered in SCO, counted there from the next morning).",
            "dueToHorizon: units of the part in the accepted store orders and the demand plan, through the recipes (BOM).",
            "lastsTo90: last day (counting the business date as day 1 of daysCovered90) that ships on time in 9 simulated futures out of 10 with what is on hand and on the way. shortFromTypical: first short day in the typical future.",
            "status: short if it runs out within 7 days (in 1 future out of 10), watch if before the horizon, covered otherwise.",
            "Coverage comes from the newest odds run: a purchase approved after it already shows in approvedHere and counts in the coverage from the next run."
        ],
        "parts": (sorted)
    }
}

/// Fills parts(item, field) for every part used in a recipe.
ClassMethod Parts(runId As %Integer, asOf As %Date, Output parts)
{
    kill parts
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT DISTINCT %EXACT(b.itemId) AS part, p.name FROM SC_Data.BOM b "
        _ "LEFT JOIN SC_Data.Product p ON p.uid = b.itemId")
    while rs.%Next() {
        set parts(rs.part) = "", parts(rs.part, "name") = rs.name
    }
    // On hand, by shelf life on the business date (same rule as the shelf-life KPI). What the dock
    // received after that date is on the way here until the next morning's run, as in the simulation.
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT %EXACT(productId) AS part, expirationDate, quantity FROM SC_Data.ProductInventory "
        _ "WHERE quantity > 0 AND expirationDate IS NOT NULL AND (storageDate IS NULL OR CAST(storageDate AS DATE) <= ?)", asOf)
    while rs.%Next() {
        continue:'$data(parts(rs.part))
        set shelf = ##class(BasketOdds.Cube.Fn).Shelf(rs.expirationDate), day = ##class(BasketOdds.Cube.Fn).Day(rs.expirationDate)
        set parts(rs.part, "onHand") = $get(parts(rs.part, "onHand")) + rs.quantity
        set field = $case(shelf, "StoreReady": "storeReady", "Under21Days": "under21", : "expired")
        set parts(rs.part, field) = $get(parts(rs.part, field)) + rs.quantity
        if (day >= asOf) && (($get(parts(rs.part, "nextExpiry")) = "") || (day < parts(rs.part, "nextExpiry"))) {
            set parts(rs.part, "nextExpiry") = day
        }
    }
    // On the way, same rules as the simulation (src/python/basketodds/source.py).
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT %EXACT(l.productId) AS part, SUM(l.quantityShipped) AS units FROM SC_Data.SupplyShipment s "
        _ "JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId = s.uid WHERE s.status = 'SHIPPED' OR CAST(s.actualTimeOfArrival AS DATE) > ? GROUP BY %EXACT(l.productId)", asOf)
    while rs.%Next() {
        set:$data(parts(rs.part)) parts(rs.part, "transit") = +rs.units
    }
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT %EXACT(l.productId) AS part, l.quantity - ISNULL((SELECT SUM(s.quantityShipped) "
        _ "FROM SC_Data.SupplyShipmentLine s WHERE s.purchaseOrderLineId = l.uid), 0) AS rest FROM SC_Data.PurchaseOrder p "
        _ "JOIN SC_Data.PurchaseOrderLine l ON l.purchaseOrderId = p.uid WHERE p.orderStatus IN ('OPEN', 'PARTIALSHIP') "
        _ "AND (p.orderPlacedDate IS NULL OR CAST(p.orderPlacedDate AS DATE) <= ?)", asOf)
    while rs.%Next() {
        continue:(rs.rest<=0)||'$data(parts(rs.part))
        set parts(rs.part, "onOrder") = $get(parts(rs.part, "onOrder")) + rs.rest
    }
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT %EXACT(partId) AS part, SUM(units) AS units FROM BasketOdds_Data.Action "
        _ "WHERE kind = 'buy' AND status = 'approved' GROUP BY %EXACT(partId)")
    while rs.%Next() {
        set:$data(parts(rs.part)) parts(rs.part, "approved") = +rs.units
    }
    // Due and coverage from the run.
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT %EXACT(partId) AS part, dueDay, demand, needTypical, needP90 FROM BasketOdds_Data.BuyNeed "
        _ "WHERE oddsRun = ? ORDER BY partId, dueDay", runId)
    while rs.%Next() {
        continue:'$data(parts(rs.part))
        set parts(rs.part, "due") = $get(parts(rs.part, "due")) + rs.demand
        set:(rs.needP90>0)&&($get(parts(rs.part, "short90"))="") parts(rs.part, "short90") = rs.dueDay
        set:(rs.needTypical>0)&&($get(parts(rs.part, "shortTypical"))="") parts(rs.part, "shortTypical") = rs.dueDay
        set parts(rs.part, "need90") = rs.needP90
    }
}

}
