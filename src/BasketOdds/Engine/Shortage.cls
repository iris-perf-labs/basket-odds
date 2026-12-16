/// Store orders that cannot ship on the next shipping day for lack of a part, as SCO issues: one per
/// part. The numbers are the pick list's own (src/python/basketodds/wave.py), so the issue says what
/// the app's first sentence says. The issue names the Basket Odds analysis process, whose options
/// the planner chooses from; it closes by itself when the dock receives enough of the part.
Class BasketOdds.Engine.Shortage
{

Parameter PREFIX = "BO-WAIT-";

/// Keeps the shortages of a run and opens, refreshes or closes their issues.
ClassMethod Raise(runId As %Integer) As %Status
{
    set sc = $$$OK
    try {
        set rows = ##class(%DynamicArray).%FromJSON(..Compute(##class(BasketOdds.Humidity.Model).PythonPath(), ##class(BasketOdds.Config).AsOf()))
        kill kept
        set it = rows.%GetIterator(), n = 0
        while it.%GetNext(, .r) {
            set s = ##class(BasketOdds.Data.Shortage).%New()
            set s.oddsRun = runId, s.partId = r.item, s.shipDay = $zdateh(r.shipDay, 3), s.uid = ..#PREFIX _ r.item _ "-" _ $translate(r.shipDay, "-")
            set s.units = r.units, s.orders = r.orders, s.baskets = r.baskets, s.deliveries = r.deliveries, s.chance = r.chance
            if $isobject(r.call) {
                set s.callShipment = r.call.shipment, s.callSupplier = r.call.supplier, s.callUnits = r.call.units
                set s.callDaysLate = r.call.daysLate, s.callChance = r.call.chance
            }
            if $isobject(r.buy) {
                set s.buySupplier = r.buy.supplier, s.buyArrives = $zdateh(r.buy.arrives, 3), s.buyCost = r.buy.cost
            }
            $$$ThrowOnError(s.%Save())
            // Enough of it is at the dock already: the run counts it from tomorrow, its issue is settled.
            continue:(..Received(s)>=s.units)
            set kept(s.uid) = "", n = n + 1
            set ctx = "BasketOdds.SCO.AnalysisContext"
            set issue = {
                "uid": (s.uid),
                "description": ($extract(s.orders _ " store order" _ $select(s.orders = 1: "", 1: "s") _ " due " _ $classmethod(ctx, "Day", r.shipDay) _ " wait for "
                    _ $fnumber(s.units, ",", 0) _ " " _ $classmethod(ctx, "Name", "Product", s.partId), 1, 128)),
                "triggerType": "API",
                "triggerObjectId": "BasketOdds.Engine.Shortage",
                "impactedObjectType": "Product",
                "impactedObjectId": (s.partId),
                "status": "open",
                "severity": ($select(s.orders >= 10: 2, 1: 3)),
                "urgency": 1,
                "processName": (##class(BasketOdds.SCO.AnalysisContext).#ITEM),
                "issueData": ($extract({"part": (s.partId), "units": (s.units), "orders": (s.orders), "baskets": (s.baskets), "shipDay": (r.shipDay),
                    "deliveries": (s.deliveries), "chance": (s.chance), "call": (s.callShipment), "oddsRun": (runId), "record": "BasketOdds_Data.Shortage"}.%ToJSON(), 1, 512))
            }
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Upsert(issue))
            // SCO's own what-if of the three options, run on snapshots of its data (SCO.WhatIf).
            do ##class(BasketOdds.SCO.WhatIf).Start(s)
        }
        set closed = 0
        set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid FROM SC_Data.Issue WHERE triggerObjectId = 'BasketOdds.Engine.Shortage' AND status <> 'closed'")
        while rs.%Next() {
            continue:$data(kept(rs.uid))
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Close(rs.uid, "No store order due waits for this part any more", $username, "noLongerValid"))
            set closed = closed + 1
        }
        do ##class(BasketOdds.SCO.Choice).Sweep()
        write "Shortages: ", n, " part(s) hold store orders due on the next shipping day (SCO issues), ", closed, " closed", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// The shortage of an issue in the newest run, or "".
ClassMethod Open(uid As %String) As BasketOdds.Data.Shortage
{
    set id = ""
    &sql(SELECT TOP 1 ID INTO :id FROM BasketOdds_Data.Shortage WHERE uid = :uid ORDER BY oddsRun DESC)
    quit $select(id = "": "", 1: ##class(BasketOdds.Data.Shortage).%OpenId(id))
}

/// Units of the part received since the business date that a store can still take on the shipping day.
ClassMethod Received(s As BasketOdds.Data.Shortage) As %Integer
{
    set part = s.partId, asOf = ##class(BasketOdds.Config).AsOf(), cutoff = s.shipDay + 21, n = 0
    &sql(SELECT SUM(quantity) INTO :n FROM SC_Data.ProductInventory WHERE productId = :part
         AND CAST(storageDate AS DATE) > :asOf AND CAST(expirationDate AS DATE) > :cutoff)
    quit +n
}

/// After a receipt, or its undo: closes the issues whose part, or whose late delivery, is now here,
/// and opens again the ones this closed that are not. byUid is the decision that received or took back the delivery.
/// Returns the uids opened again: after the commit the caller asks SCO for their options.
ClassMethod Settle(byUid As %String) As %List
{
    set again = "", run = ##class(BasketOdds.Engine.Odds).LatestRun()
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT s.uid, i.status, i.resolutionNote AS note FROM BasketOdds_Data.Shortage s JOIN SC_Data.Issue i ON i.uid = s.uid WHERE s.oddsRun = ?", run)
    while rs.%Next() {
        set s = ..Open(rs.uid), got = ..Received(s), closed = ($zconvert(rs.status, "L") = "closed")
        if 'closed && (got >= s.units) {
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Close(rs.uid, $fnumber(got, ",", 0) _ " units received at the dock (" _ byUid _ "): enough for the " _ s.orders _ " orders that waited", $username))
        } elseif closed && (got < s.units) && (rs.note [ "received at the dock (BO-TASK-") {
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Reopen(rs.uid, "the receipt was undone"))
            set again = again _ $listbuild(rs.uid)
        }
    }
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT i.uid, i.status, i.resolutionNote AS note, s.actualTimeOfArrival AS here FROM SC_Data.Issue i JOIN SC_Data.SupplyShipment s ON s.uid = i.impactedObjectId WHERE i.triggerObjectId = 'BasketOdds.Engine.LateShipments'")
    while rs.%Next() {
        set closed = ($zconvert(rs.status, "L") = "closed")
        if 'closed && (rs.here '= "") {
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Close(rs.uid, "The delivery was received at the dock (" _ byUid _ ")", $username))
        } elseif closed && (rs.here = "") && (rs.note [ "received at the dock (BO-TASK-") {
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Reopen(rs.uid, "the receipt was undone"))
            set again = again _ $listbuild(rs.uid)
        }
    }
    quit again
}

ClassMethod Compute(pythonPath As %String, asOf As %Date) As %String [ Language = python ]
{
    import sys
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    from basketodds.board import shortages_json

    def query(sql, *params):
        return list(iris.sql.exec(sql, *params))

    return shortages_json(query, asOf)
}

}
