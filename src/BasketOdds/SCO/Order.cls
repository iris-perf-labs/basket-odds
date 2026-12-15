/// Places an approved purchase in SCO as a purchase order with one line, through the SCO Data API
/// (SC.Core.API.Data), as the SCO UI and REST clients do. The order has the uid of the decision, so
/// SCO and History name the same thing. Undoing the decision takes the order out of SCO again,
/// unless the supplier shipped it or someone changed it since.
///
/// The numbers of the app stand on the business date (BasketOdds.Config.AsOf): the order is dated on
/// the working day Sam decides on, and until the run of the next morning the approval counts as the
/// delivery on the way, not the order (BasketOdds.Engine.Actions.ReconcileOne). It is never counted twice.
Class BasketOdds.SCO.Order
{

/// What marks an order as placed by this app (SCO's own field for where a record came from).
Parameter SOURCE = "BasketOdds";

/// True when the purchase is due to be ordered on the working day on screen, or before.
ClassMethod Due(a As BasketOdds.Data.Action) As %Boolean
{
    quit (a.kind = "buy") && (a.orderBy <= ##class(BasketOdds.SCO.AnalysisContext).ShipDay(##class(BasketOdds.Config).AsOf()))
}

/// Places the order of an approved purchase and links it to the decision (not saved here). Returns
/// one sentence for the audit trail. Call it inside a transaction.
ClassMethod Place(a As BasketOdds.Data.Action) As %String
{
    set day = ##class(BasketOdds.SCO.AnalysisContext).ShipDay(##class(BasketOdds.Config).AsOf())
    set sup = a.supplierId, po = a.uid, line = po _ "-10", (gap, site) = ""
    // The day it should leave the supplier: the arrival day less the trip this supplier's orders ask for.
    &sql(SELECT AVG(DATEDIFF('dd', requestedShipDate, requestedDeliveryDate)) INTO :gap FROM SC_Data.PurchaseOrder WHERE supplierId = :sup)
    &sql(SELECT TOP 1 shipToLocationId INTO :site FROM SC_Data.PurchaseOrder WHERE supplierId = :sup AND shipToLocationId IS NOT NULL ORDER BY orderPlacedDate DESC)
    set arrive = $select(a.arriveBy = "": day, a.arriveBy < day: day, 1: a.arriveBy), leave = arrive - $fnumber(+gap, "", 0)
    set:leave<day leave = day
    set order = {"uid": (po), "supplierId": (sup), "orderStatus": "Open", "orderPlacedDate": (..At(day)), "requestedShipDate": (..At(leave)),
        "requestedDeliveryDate": (..At(arrive)), "orderValue": (+a.value), "orderCurrency": "USD", "dataSource": (..#SOURCE)}
    set:$get(site)'="" order.shipToLocationId = site
    do ##class(BasketOdds.SCO.Receipt).Api("PurchaseOrderApiImpl", "CreatePurchaseOrder", order)
    do ##class(BasketOdds.SCO.Receipt).Api("PurchaseOrderLineApiImpl", "CreatePurchaseOrderLine", {"uid": (line), "purchaseOrderId": (po), "lineNumber": "10",
        "productId": (a.partId), "quantity": (+a.units), "unitOfMeasure": "Each", "value": (+a.value), "valueCurrency": "USD", "status": "Active"})
    set a.poLineRef = line
    quit "Purchase order " _ po _ " placed in SCO: " _ $fnumber(a.units, ",", 0) _ " units, asked for " _ $zdate(arrive, 3) _ "."
}

/// Takes the order of a decision out of SCO. Call it inside a transaction.
ClassMethod TakeBack(a As BasketOdds.Data.Action)
{
    quit:'..Ours(a)
    set po = a.uid, line = a.poLineRef, (qty, status, lines) = ""
    &sql(SELECT l.quantity, p.orderStatus INTO :qty, :status FROM SC_Data.PurchaseOrderLine l JOIN SC_Data.PurchaseOrder p ON p.uid = l.purchaseOrderId WHERE l.uid = :line)
    // Gone already: someone took it out in SCO.
    quit:SQLCODE=100
    &sql(SELECT COUNT(*) INTO :lines FROM SC_Data.PurchaseOrderLine WHERE purchaseOrderId = :po)
    if (+qty '= +a.units) || (lines '= 1) || ($zconvert(status, "U") '= "OPEN") || ##class(BasketOdds.Engine.Actions).Shipped(line) {
        throw ##class(BasketOdds.API.Error).New(409, a.uid _ " cannot be undone: purchase order " _ po _ " changed in SCO since. Change or cancel it there.")
    }
    do ##class(BasketOdds.SCO.Receipt).Api("PurchaseOrderLineApiImpl", "DeletePurchaseOrderLine", line)
    do ##class(BasketOdds.SCO.Receipt).Api("PurchaseOrderApiImpl", "DeletePurchaseOrder", po)
}

/// True when the order linked to a decision is the one this app placed for it.
ClassMethod Ours(a As BasketOdds.Data.Action) As %Boolean
{
    quit (a.poLineRef '= "") && (a.poLineRef = (a.uid _ "-10"))
}

/// Places the approved purchases whose order day came. For the morning run.
ClassMethod PlaceDue() As %Integer
{
    set n = 0
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid FROM BasketOdds_Data.Action WHERE kind = 'buy' AND status = 'approved' AND poLineRef IS NULL ORDER BY ID")
    while rs.%Next() {
        set a = ##class(BasketOdds.Data.Action).UidIndexOpen(rs.uid)
        continue:'..Due(a)
        tstart
        try {
            set text = ..Place(a)
            $$$ThrowOnError(a.%Save())
            $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Event(a, "", a.status, text, ##class(BasketOdds.Engine.Actions).#SYSTEMUSER))
            tcommit
            set n = n + 1
        } catch ex {
            trollback 1
            do ##class(%SYS.System).WriteToConsoleLog("Basket Odds: order of " _ rs.uid _ " not placed: " _ ex.DisplayString())
        }
    }
    quit n
}

ClassMethod At(day As %Date) As %String [ Private ]
{
    quit $zdate(day, 3) _ "T00:00:00Z"
}

}
