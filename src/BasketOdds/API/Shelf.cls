/// Loss to shelf life: what to discard now, what cannot go to a store any more
/// and needs another use, what the simulation says will expire unused by the
/// horizon, and which purchases not shipped yet feed that loss. Lots come straight from the SCO inventory; the projection
/// comes from the newest odds run (BasketOdds.Data.ShelfLoss).
Class BasketOdds.API.Shelf
{

Parameter MRSLDAYS = 21;

ClassMethod Report() As %DynamicObject
{
    set asOf = ##class(BasketOdds.Config).AsOf()
    set cutoff = asOf + ..#MRSLDAYS
    set runId = ##class(BasketOdds.Engine.Odds).LatestRun()
    if runId = "" {
        throw ##class(BasketOdds.API.Error).New(404, "No odds run yet: run BasketOdds.Engine.Odds")
    }
    set run = ##class(BasketOdds.Data.OddsRun).%OpenId(runId)
    set cost = {}
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT partId, unitCost FROM BasketOdds_Data.ShelfLoss WHERE oddsRun = ?", runId)
    while rs.%Next() {
        do cost.%Set(rs.partId, +rs.unitCost)
    }

    set discard = [], under21 = []
    set sql = "SELECT i.uid, i.productId, p.name, i.quantity, i.expirationDate FROM SC_Data.ProductInventory i "
        _ "LEFT JOIN SC_Data.Product p ON p.uid = i.productId WHERE i.quantity > 0 AND (i.storageDate IS NULL OR CAST(i.storageDate AS DATE) <= ?) ORDER BY i.expirationDate, i.uid"
    set rs = ##class(BasketOdds.API.SQL).Run(sql, asOf)
    while rs.%Next() {
        set day = ##class(BasketOdds.Cube.Fn).Day(rs.expirationDate)
        continue:day>cutoff
        set lot = {
            "lot": (rs.uid), "item": (rs.productId), "itemName": (rs.name), "units": (+rs.quantity),
            "expires": ($zdate(day, 3)), "daysLeft": (day - asOf),
            "value": ($fnumber(rs.quantity * cost.%Get(rs.productId), "", 2) + 0)
        }
        if day < asOf {
            set lot.action = "Discard and write off. Take it out of the available stock so plans stop counting it."
            do discard.%Push(lot)
        } else {
            set lot.action = "Cannot ship to a store (stores need " _ ..#MRSLDAYS _ " days). Use it before "
                _ $zdate(day, 3) _ ": internal use, direct sale or donation."
            do under21.%Push(lot)
        }
    }

    set parts = []
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT s.partId, p.name, s.unitCost, s.expiredUnits, s.expiredValue, "
        _ "s.under21Units, s.under21Value, s.usableUnits, s.projectedExpiredUnits, s.projectedExpiredValue, s.strandedUnits "
        _ "FROM BasketOdds_Data.ShelfLoss s LEFT JOIN SC_Data.Product p ON p.uid = s.partId "
        _ "WHERE s.oddsRun = ? ORDER BY s.projectedExpiredValue DESC", runId)
    while rs.%Next() {
        do parts.%Push({
            "item": (rs.partId), "itemName": (rs.name), "unitCost": (+rs.unitCost),
            "expiredUnits": (+rs.expiredUnits), "expiredValue": (+rs.expiredValue),
            "under21Units": (+rs.under21Units), "under21Value": (+rs.under21Value),
            "usableUnits": (+rs.usableUnits),
            "projectedExpiredUnits": (+rs.projectedExpiredUnits), "projectedExpiredValue": (+rs.projectedExpiredValue),
            "strandedUnits": (+rs.strandedUnits)
        })
    }
    set cuts = []
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT c.orderLineRef, c.supplierId, c.partId, p.name, c.units, "
        _ "c.plannedDay, c.expiredUnits, c.expiredValue FROM BasketOdds_Data.PurchaseCut c "
        _ "LEFT JOIN SC_Data.Product p ON p.uid = c.partId WHERE c.oddsRun = ? ORDER BY c.expiredValue DESC", runId)
    while rs.%Next() {
        do cuts.%Push({
            "purchaseOrderLine": (rs.orderLineRef), "supplier": (rs.supplierId), "item": (rs.partId),
            "itemName": (rs.name), "units": (+rs.units), "requestedShip": ($zdate(rs.plannedDay, 3)),
            "expiredUnits": (+rs.expiredUnits), "expiredValue": (+rs.expiredValue),
            "action": ("Not shipped yet. About " _ $fnumber(rs.expiredUnits, ",", 0) _ " of " _ $fnumber(rs.units, ",", 0)
                _ " units would expire unused by " _ $zdate(run.horizon, 3) _ ". Ask " _ rs.supplierId _ " to reduce or cancel this line.")
        })
    }
    quit {
        "asOf": ($zdate(asOf, 3)),
        "storeRule": ("A lot ships to a store only if it expires after " _ $zdate(cutoff, 3) _ " (" _ ..#MRSLDAYS _ " days)."),
        "valueBasis": "US dollars at the average unit cost paid on purchase orders for each item (the data has no cost per lot).",
        "totals": {
            "expiredValue": (+run.shelfExpiredValue),
            "under21Value": (+run.shelfUnder21Value),
            "projectedExpiredValue": (+run.shelfProjectedValue),
            "projectedMeaning": ("Average over the simulated futures: stock that expires unused by "
                _ $zdate(run.horizon, 3) _ ", after accepted orders and the demand plan took what they could. Includes the stock already expired.")
        },
        "oddsRun": (runId),
        "discardNow": (discard),
        "useBeforeExpiry": (under21),
        "reviewPurchases": (cuts),
        "byItem": (parts)
    }
}

}
