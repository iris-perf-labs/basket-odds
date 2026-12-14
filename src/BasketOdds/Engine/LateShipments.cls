/// Late supplier problem as SCO issues: one issue per supplier delivery (a
/// shipment in transit, or a purchase order line not shipped yet) that baskets
/// wait for, late, in the odds run. The issue names the
/// Basket Odds analysis process, so SCO analyses it by itself (its
/// AnalyzeAllNewIssues task starts every open issue that has a processName and
/// no analysis yet) and the recommendation shows up in SCO's own issue screens.
Class BasketOdds.Engine.LateShipments
{

/// Prefix of the issue uid; the rest is the shipment or purchase order line uid.
Parameter PREFIX = "BO-LATE-";

/// A shipment costs baskets when the run expects at least this many late.
Parameter MINBASKETS = 1;

/// Opens or refreshes the issues of the given odds run, and closes the ones
/// whose delivery no longer costs baskets (arrived, or no longer measured).
ClassMethod Raise(runId As %Integer) As %Status
{
    set sc = $$$OK
    try {
        set asOf = ##class(BasketOdds.Config).AsOf()
        set rs = ##class(%SQL.Statement).%ExecDirect(,
            "SELECT deliveryKind, deliveryRef, supplierId, partId, units, plannedDay, lateBasketsCaused, gainBaskets "
            _ "FROM BasketOdds_Data.ExpediteOption WHERE oddsRun = ? AND lateBasketsCaused >= ? "
            // A purchase approved here and not placed in SCO yet is no SCO object: an issue cannot point at it.
            _ "AND NOT (deliveryRef %STARTSWITH 'BO-') ORDER BY rank",
            runId, ..#MINBASKETS)
        if rs.%SQLCODE < 0 { throw ##class(%Exception.SQL).CreateFromSQLCODE(rs.%SQLCODE, rs.%Message) }
        kill kept
        set n = 0
        while rs.%Next() {
            // Received at the dock since the business date: this run still counts it as coming, its issue is settled.
            set ref = rs.deliveryRef, arrived = ""
            &sql(SELECT actualTimeOfArrival INTO :arrived FROM SC_Data.SupplyShipment WHERE uid = :ref)
            continue:(SQLCODE=0)&&(arrived'="")
            set uid = ..#PREFIX _ rs.deliveryRef, kept(uid) = ""
            set late = $fnumber(rs.lateBasketsCaused, ",", 0)
            set transit = (rs.deliveryKind = "transit")
            set what = $select(transit: "shipment", 1: "PO line")
            set data = {"delivery": (rs.deliveryRef), "kind": (rs.deliveryKind), "supplier": (rs.supplierId), "part": (rs.partId), "units": (rs.units),
                "planned": ($zdate(rs.plannedDay, 3)), "lateBaskets": (+rs.lateBasketsCaused),
                "gainOnTime": (+rs.gainBaskets), "oddsRun": (runId), "record": "BasketOdds_Data.ExpediteOption"}.%ToJSON()
            set issue = {
                "uid": (uid),
                "description": ($extract("Late supplier: " _ ##class(BasketOdds.SCO.AnalysisContext).Name("Supplier", rs.supplierId) _ " " _ what _ " of " _ $fnumber(rs.units, ",", 0) _ " " _ ##class(BasketOdds.SCO.AnalysisContext).Name("Product", rs.partId)
                    _ " (" _ $select(transit: "ETA ", 1: "due ") _ ##class(BasketOdds.SCO.AnalysisContext).Day($zdate(rs.plannedDay, 3)) _ ") holds up " _ late _ " baskets", 1, 128)),
                "triggerType": "API",
                "triggerObjectId": "BasketOdds.Engine.LateShipments",
                "impactedObjectType": ($select(transit: "SupplyShipment", 1: "PurchaseOrderLine")),
                "impactedObjectId": (rs.deliveryRef),
                "status": "open",
                "severity": ($select(rs.lateBasketsCaused >= 100: 2, 1: 3)),
                "urgency": ($select(rs.plannedDay - asOf <= 1: 1, rs.plannedDay - asOf <= 7: 2, 1: 3)),
                "processName": (##class(BasketOdds.SCO.AnalysisContext).#ITEM),
                "issueData": ($extract(data, 1, 512))
            }
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Upsert(issue))
            set n = n + 1
        }
        // Issues of earlier runs whose shipment no longer costs baskets.
        set closed = 0
        set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid FROM SC_Data.Issue WHERE uid %STARTSWITH ? AND status <> 'closed'", ..#PREFIX)
        while rs.%Next() {
            continue:$data(kept(rs.uid))
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Close(rs.uid, "The newest odds run no longer has baskets late waiting for this delivery", $username, "noLongerValid"))
            set closed = closed + 1
        }
        do ##class(BasketOdds.SCO.Choice).Sweep()
        write "Late suppliers: ", n, " supplier deliveries have late baskets waiting for them (SCO issues), ", closed, " closed", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

}
