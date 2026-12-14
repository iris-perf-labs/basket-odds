/// Data health: rules on the SCO tables the engine reads, how many rows break
/// each one, and what the app does with them. Kept per run in
/// BasketOdds.Data.HealthRule; GET /health shows the newest.
Class BasketOdds.Engine.Health
{

/// $listbuild(table, key, rule, total SQL, bad SQL, handling). A "?" in the
/// SQL is the business date.
ClassMethod Rules() As %List
{
    set open = "o.orderStatus IN ('OPEN', 'PARTIALSHIP')"
    set soRest = "l.quantity > ISNULL((SELECT SUM(s.quantityShipped) FROM SC_Data.SalesShipmentLine s WHERE s.salesOrderLineId = l.uid), 0)"
    // Received means arrived by the business date: what is still on a truck is expected.
    set poRest = "l.quantity > ISNULL((SELECT SUM(s.quantityShipped) FROM SC_Data.SupplyShipmentLine s JOIN SC_Data.SupplyShipment t ON t.uid = s.supplyShipmentId WHERE s.purchaseOrderLineId = l.uid AND t.status = 'DELIVERED' AND CAST(t.actualTimeOfArrival AS DATE) <= ?), 0)"
    set r = ""
    set r = r _ $listbuild($listbuild("SC_Data.ProductInventory", "expiredOnHand",
        "Lots past their expiration date still counted as stock.",
        "SELECT COUNT(*) FROM SC_Data.ProductInventory WHERE (storageDate IS NULL OR CAST(storageDate AS DATE) <= ?) AND (quantity > 0)",
        "SELECT COUNT(*) FROM SC_Data.ProductInventory WHERE (storageDate IS NULL OR CAST(storageDate AS DATE) <= ?) AND (quantity > 0 AND CAST(expirationDate AS DATE) < ?)",
        "Never offered for a basket. Today's list has them to pull and write off."))
    set r = r _ $listbuild($listbuild("SC_Data.ProductInventory", "noExpiry",
        "Lots without an expiration date.",
        "SELECT COUNT(*) FROM SC_Data.ProductInventory WHERE (storageDate IS NULL OR CAST(storageDate AS DATE) <= ?)",
        "SELECT COUNT(*) FROM SC_Data.ProductInventory WHERE (storageDate IS NULL OR CAST(storageDate AS DATE) <= ?) AND (expirationDate IS NULL)",
        "Left out: without a date the 21-day store rule cannot be checked."))
    set r = r _ $listbuild($listbuild("SC_Data.ProductInventory", "emptyLot",
        "Lots with zero units.",
        "SELECT COUNT(*) FROM SC_Data.ProductInventory WHERE (storageDate IS NULL OR CAST(storageDate AS DATE) <= ?)",
        "SELECT COUNT(*) FROM SC_Data.ProductInventory WHERE (storageDate IS NULL OR CAST(storageDate AS DATE) <= ?) AND (quantity IS NULL OR quantity <= 0)",
        "Ignored as stock. Their expiration date still tells how long a new delivery lasts."))
    set r = r _ $listbuild($listbuild("SC_Data.SalesOrder", "openNothingLeft",
        "Orders still open although every line has shipped in full.",
        "SELECT COUNT(*) FROM SC_Data.SalesOrder o WHERE " _ open,
        "SELECT COUNT(*) FROM SC_Data.SalesOrder o WHERE " _ open _ " AND NOT EXISTS (SELECT 1 FROM SC_Data.SalesOrderLine l WHERE l.salesOrderId = o.uid AND " _ soRest _ ")",
        "Left out of the odds: nothing left to ship. The status should be closed in SCO."))
    set r = r _ $listbuild($listbuild("SC_Data.SalesOrder", "noCommittedDate",
        "Open orders without a committed ship date.",
        "SELECT COUNT(*) FROM SC_Data.SalesOrder o WHERE " _ open,
        "SELECT COUNT(*) FROM SC_Data.SalesOrder o WHERE " _ open _ " AND committedShipDate IS NULL",
        "No due date, so no on-time chance. Would be listed here to fix."))
    set r = r _ $listbuild($listbuild("SC_Data.SalesOrderLine", "noRecipe",
        "Order lines for a product without a recipe (BOM).",
        "SELECT COUNT(*) FROM SC_Data.SalesOrderLine",
        "SELECT COUNT(*) FROM SC_Data.SalesOrderLine l WHERE NOT EXISTS (SELECT 1 FROM SC_Data.BOM b WHERE b.productId = l.productId)",
        "Its parts are unknown, so the odds could only cover handling. Listed here to fix in SCO."))
    set r = r _ $listbuild($listbuild("SC_Data.SalesOrderLine", "overShipped",
        "Order lines shipped above the quantity ordered.",
        "SELECT COUNT(*) FROM SC_Data.SalesOrderLine",
        "SELECT COUNT(*) FROM SC_Data.SalesOrderLine l WHERE l.quantity < ISNULL((SELECT SUM(s.quantityShipped) FROM SC_Data.SalesShipmentLine s WHERE s.salesOrderLineId = l.uid), 0)",
        "Counted as nothing left to ship, never as a negative quantity."))
    set r = r _ $listbuild($listbuild("SC_Data.DemandPlan", "noRecipe",
        "Demand plan rows for a product without a recipe (BOM).",
        "SELECT COUNT(*) FROM SC_Data.DemandPlan",
        "SELECT COUNT(*) FROM SC_Data.DemandPlan d WHERE NOT EXISTS (SELECT 1 FROM SC_Data.BOM b WHERE b.productId = d.productId)",
        "Left out of the plan coverage and of the buy plan."))
    set r = r _ $listbuild($listbuild("SC_Data.PurchaseOrderLine", "openNothingLeft",
        "Lines of open purchase orders already received in full.",
        "SELECT COUNT(*) FROM SC_Data.PurchaseOrderLine l JOIN SC_Data.PurchaseOrder o ON o.uid = l.purchaseOrderId WHERE " _ open,
        "SELECT COUNT(*) FROM SC_Data.PurchaseOrderLine l JOIN SC_Data.PurchaseOrder o ON o.uid = l.purchaseOrderId WHERE " _ open _ " AND NOT (" _ poRest _ ")",
        "Not expected again: nothing left to arrive. The status should be closed in SCO."))
    set r = r _ $listbuild($listbuild("SC_Data.SupplyShipment", "overdueInTransit",
        "Shipments in transit past their ETA (a data check; late in Suppliers counts from the committed day).",
        "SELECT COUNT(*) FROM SC_Data.SupplyShipment WHERE (status = 'SHIPPED' OR CAST(actualTimeOfArrival AS DATE) > ?)",
        "SELECT COUNT(*) FROM SC_Data.SupplyShipment WHERE (status = 'SHIPPED' OR CAST(actualTimeOfArrival AS DATE) > ?) AND CAST(estimatedTimeOfArrival AS DATE) < ?",
        "Kept, with only the arrivals they can still have: the days the supplier's trips take, counted from shipping, minus the ones already gone by. Out longer than any trip of the supplier: the trip starts over."))
    set r = r _ $listbuild($listbuild("SC_Data.SupplyShipment", "deliveredNoDate",
        "Shipments marked delivered without an arrival date.",
        "SELECT COUNT(*) FROM SC_Data.SupplyShipment WHERE status = 'DELIVERED'",
        "SELECT COUNT(*) FROM SC_Data.SupplyShipment WHERE status = 'DELIVERED' AND actualTimeOfArrival IS NULL",
        "Left out of the supplier history (no delay to measure)."))
    set r = r _ $listbuild($listbuild("SC_Data.SupplyShipmentLine", "noOrderLine",
        "Shipment lines that point to a purchase order line that does not exist.",
        "SELECT COUNT(*) FROM SC_Data.SupplyShipmentLine",
        "SELECT COUNT(*) FROM SC_Data.SupplyShipmentLine s WHERE NOT EXISTS (SELECT 1 FROM SC_Data.PurchaseOrderLine l WHERE l.uid = s.purchaseOrderLineId)",
        "Cannot be matched to a purchase: left out of what was received and of lead times."))
    quit r
}

ClassMethod Run() As %Status
{
    set sc = $$$OK
    try {
        set asOf = ##class(BasketOdds.Config).AsOf()
        set ranAt = $zdatetime($horolog, 3)
        set rules = ..Rules(), ptr = 0, found = 0
        while $listnext(rules, ptr, rule) {
            set row = ##class(BasketOdds.Data.HealthRule).%New()
            set row.ranAt = ranAt, row.asOf = asOf
            set row.tableName = $list(rule, 1), row.ruleKey = $list(rule, 1) _ "." _ $list(rule, 2)
            set row.rule = $list(rule, 3), row.handling = $list(rule, 6)
            set table = $list(rule, 1)
            set:'$data(rows(table)) rows(table) = ..Count("SELECT COUNT(*) FROM " _ table, asOf)
            set row.tableRows = rows(table)
            set row.total = ..Count($list(rule, 4), asOf)
            set row.bad = ..Count($list(rule, 5), asOf)
            $$$ThrowOnError(row.%Save())
            set:row.bad found = found + 1
        }
        write "Data health: ", $listlength(rules), " rules, ", found, " with rows to look at", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

ClassMethod Count(sql As %String, asOf As %Date) As %Integer
{
    set n = $length(sql, "?") - 1
    for i = 1:1:n {
        set args(i) = asOf
    }
    set args = n
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql, args...)
    if rs.%SQLCODE < 0 {
        $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message))
    }
    do rs.%Next()
    quit +rs.%GetData(1)
}

ClassMethod LatestRun() As %TimeStamp
{
    &sql(SELECT MAX(ranAt) INTO :at FROM BasketOdds_Data.HealthRule)
    quit $select(SQLCODE = 0: at, 1: "")
}

}
