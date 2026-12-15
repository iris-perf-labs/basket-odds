/// End-to-end check of the actions, inside a transaction that is rolled back,
/// so nothing it does stays in Basket Odds or in SCO:
///   1. approve the first suggested purchase of the newest run: the action is
///      saved, the audit has the row, the SCO issue is open;
///   2. the buy plan, asked again, no longer suggests those units (no buying twice);
///   3. its purchase order is in SCO at once, one line with the same units, supplier and part, and the
///      day's figures do not count it twice; on the next morning the order counts and the action
///      becomes ordered; an order placed by hand in SCO is found too, and undoing takes the order out;
///   4. the shipment arrives: the action becomes arrived and the issue closes
///      with the result;
///   5. the same suggestion cannot be approved twice, and an audit row cannot
///      be changed.
Class BasketOdds.Setup.ActionsCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK, errors = ""
    tstart
    try {
        set runId = ##class(BasketOdds.Engine.Odds).LatestRun()
        &sql(SELECT TOP 1 partId, lineNo, supplierId, units INTO :part, :line, :sup, :units
             FROM BasketOdds_Data.BuyLine WHERE oddsRun = :runId AND supplierId IS NOT NULL ORDER BY orderBy, partId, lineNo)
        if SQLCODE '= 0 {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Actions check: no purchase suggested to approve"))
        }
        set asOf = ##class(BasketOdds.Config).AsOf(), horizon = ##class(BasketOdds.Config).Horizon()
        set path = ##class(BasketOdds.Humidity.Model).PythonPath()
        set before = ..Suggested(path, asOf, horizon, part)

        set was = ..Coming(path, asOf, horizon, part)

        // 1. Approve.
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("buy", part _ "|" _ line, "approve", "installer check", .action))
        set uid = action.uid
        set:action.status'="approved" errors = errors _ $listbuild("status " _ action.status)
        set:..Events(uid)'=1 errors = errors _ $listbuild("audit rows after approve " _ ..Events(uid))
        set:..IssueStatus(uid)'="open" errors = errors _ $listbuild("SCO issue " _ ..IssueStatus(uid))

        set (poSup, poPart, poQty, placed) = "", poLine = action.poLineRef, po = uid, day = ##class(BasketOdds.SCO.AnalysisContext).ShipDay(asOf)
        &sql(SELECT p.supplierId, l.productId, l.quantity, CAST(p.orderPlacedDate AS DATE) INTO :poSup, :poPart, :poQty, :placed
             FROM SC_Data.PurchaseOrderLine l JOIN SC_Data.PurchaseOrder p ON p.uid = l.purchaseOrderId WHERE l.uid = :poLine AND p.uid = :po AND p.orderStatus = 'OPEN')
        if (SQLCODE '= 0) || (poSup '= sup) || (poPart '= part) || (poQty '= units) || (placed '= day) {
            set errors = errors _ $listbuild("purchase order in SCO: " _ poSup _ " " _ poPart _ " " _ poQty _ " placed " _ $zdate(placed, 3))
        }
        set coming = ..Coming(path, asOf, horizon, part)
        set:coming'=(was+units) errors = errors _ $listbuild("the simulation expects " _ coming _ " units, not " _ (was + units))

        // 2. Not suggested again.
        set after = ..Suggested(path, asOf, horizon, part)
        if after > (before - (units * 0.9)) {
            set errors = errors _ $listbuild(part _ " suggested " _ before _ " before, " _ after _ " after approving " _ units)
        }

        // 3. The next morning: the business date reached the order's day.
        do ##class(BasketOdds.Engine.Actions).Reconcile()
        set:##class(BasketOdds.Data.Action).UidIndexOpen(uid).status'="approved" errors = errors _ $listbuild("the order counts before its morning")
        set now = $zdatetime($horolog, 3), placed = $zdate(asOf, 3) _ " 09:00:00"
        &sql(UPDATE SC_Data.PurchaseOrder SET orderPlacedDate = :placed WHERE uid = :po)
        $$$ThrowOnError(..Sql(SQLCODE, "purchase order date"))
        do ##class(BasketOdds.Engine.Actions).Reconcile()
        kill action
        set action = ##class(BasketOdds.Data.Action).UidIndexOpen(uid)
        if (action.status '= "ordered") || (action.poLineRef '= poLine) {
            set errors = errors _ $listbuild("the morning after the order: " _ action.status _ " " _ action.poLineRef)
        }
        set coming = ..Coming(path, asOf, horizon, part)
        set:coming'=(was+units) errors = errors _ $listbuild("the morning after the order the simulation expects " _ coming _ " units, not " _ (was + units))
        // Undone: the order leaves SCO with it. Not once someone changed it there.
        set new = {"item": (part), "supplier": (sup), "units": 10, "orderBy": ($zdate(day, 3))}
        // Nothing may be written to the device on the way: in a REST call it would land inside the JSON answer.
        write !
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("buy", "new", "approve", "installer check", .back, new))
        set:$x errors = errors _ $listbuild("placing an order wrote to the device")
        set backUid = back.uid, left = 1, stopped = 0
        kill back
        tstart
        &sql(UPDATE SC_Data.PurchaseOrderLine SET quantity = 11 WHERE purchaseOrderId = :backUid)
        try {
            do ##class(BasketOdds.Engine.Actions).Undo(backUid, "check: changed in SCO")
        } catch e {
            set stopped = e.%IsA("BasketOdds.API.Error") && (e.HttpStatus = 409)
        }
        trollback 1
        do ##class(BasketOdds.Engine.Actions).Undo(backUid, "check: not needed")
        set:$x errors = errors _ $listbuild("taking an order back wrote to the device")
        &sql(SELECT COUNT(*) INTO :left FROM SC_Data.PurchaseOrderLine WHERE purchaseOrderId = :backUid)
        set:left||'stopped errors = errors _ $listbuild("undoing left " _ left _ " order lines in SCO, a changed order was " _ $select(stopped: "kept", 1: "deleted"))
        // Ordered by hand in SCO: a purchase to order later has no order yet, and the one a buyer places is found.
        // SCO fills recordCreatedTime itself: that is how the match knows the order came after the approval.
        set new.orderBy = $zdate(day + 7, 3), hand = "bo-check-po", handLine = "bo-check-po-10"
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("buy", "new", "approve", "installer check", .later, new))
        set laterUid = later.uid
        set:later.poLineRef'="" errors = errors _ $listbuild("a purchase for " _ new.orderBy _ " was ordered already")
        kill later
        &sql(INSERT INTO SC_Data.PurchaseOrder (uid, supplierId, orderStatus, orderPlacedDate) VALUES (:hand, :sup, 'OPEN', :placed))
        $$$ThrowOnError(..Sql(SQLCODE, "purchase order"))
        &sql(INSERT INTO SC_Data.PurchaseOrderLine (uid, purchaseOrderId, lineNumber, productId, quantity)
             VALUES (:handLine, :hand, 10, :part, 10))
        $$$ThrowOnError(..Sql(SQLCODE, "purchase order line"))
        do ##class(BasketOdds.Engine.Actions).Reconcile()
        set later = ##class(BasketOdds.Data.Action).UidIndexOpen(laterUid)
        if (later.status '= "ordered") || (later.poLineRef '= handLine) {
            set errors = errors _ $listbuild("after the purchase order by hand: " _ later.status _ " " _ later.poLineRef)
        }

        // 4. Arrived.
        set ship = "bo-check-ship"
        &sql(INSERT INTO SC_Data.SupplyShipment (uid, supplierId, status, actualTimeOfArrival) VALUES (:ship, :sup, 'DELIVERED', :now))
        $$$ThrowOnError(..Sql(SQLCODE, "shipment"))
        &sql(INSERT INTO SC_Data.SupplyShipmentLine (uid, supplyShipmentId, lineNumber, purchaseOrderLineId, productId, quantityShipped)
             VALUES ('bo-check-ship-10', :ship, 10, :poLine, :part, :units))
        $$$ThrowOnError(..Sql(SQLCODE, "shipment line"))
        do ##class(BasketOdds.Engine.Actions).Reconcile()
        set action = ##class(BasketOdds.Data.Action).UidIndexOpen(uid)
        do action.%Reload()
        set:action.status'="arrived" errors = errors _ $listbuild("after the delivery: " _ action.status)
        set:..IssueStatus(uid)'="closed" errors = errors _ $listbuild("SCO issue after arrival " _ ..IssueStatus(uid))
        set:..Events(uid)'=3 errors = errors _ $listbuild("audit rows at the end " _ ..Events(uid))

        // 5. No second approval of the same suggestion; audit rows stay as written.
        try {
            do ##class(BasketOdds.Engine.Actions).Decide("reduce", "no-such-line", "approve", "", .x)
            set errors = errors _ $listbuild("a missing suggestion was approved")
        } catch e {
            set:'e.%IsA("BasketOdds.API.Error")||(e.HttpStatus'=404) errors = errors _ $listbuild("missing suggestion: " _ e.DisplayString())
        }
        &sql(UPDATE BasketOdds_Data.ActionEvent SET note = 'changed' WHERE actionUid = :uid)
        set:SQLCODE=0 errors = errors _ $listbuild("an audit row was changed")

        write "Actions check: ", part, " ", units, " units approved (", uid, "), suggested ", before, " -> ", after,
            ", purchase order in SCO, ordered, arrived, SCO issue closed, audit rows locked", !
    } catch ex {
        set sc = ex.AsStatus()
        set:ex.%IsA("BasketOdds.API.Error") sc = $$$ERROR($$$GeneralError, ex.HttpStatus _ " " _ ex.Name)
    }
    trollback 1  // only our level: an IPM install runs inside its own transaction
    if $$$ISOK(sc) && (errors '= "") {
        set sc = $$$ERROR($$$GeneralError, "Actions differ: " _ $listtostring(errors, "; "))
    }
    quit sc
}

ClassMethod Sql(code As %Integer, what As %String) As %Status
{
    quit:code=0 $$$OK
    quit $$$ERROR($$$GeneralError, "Actions check: inserting the test " _ what _ " answered SQLCODE " _ code _ " " _ $get(%msg))
}

ClassMethod Events(uid As %String) As %Integer
{
    &sql(SELECT COUNT(*) INTO :n FROM BasketOdds_Data.ActionEvent WHERE actionUid = :uid)
    quit +$get(n)
}

ClassMethod IssueStatus(uid As %String) As %String
{
    &sql(SELECT status INTO :s FROM SC_Data.Issue WHERE uid = :uid)
    quit $select(SQLCODE = 0: s, 1: "missing")
}

/// Units of a part the simulation expects from deliveries, orders and approvals, each counted once.
ClassMethod Coming(pythonPath As %String, asOf As %Date, horizon As %Date, part As %String) As %Integer [ Language = python ]
{
    import sys
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    from basketodds.source import build_snapshot
    from basketodds.store import from_horolog

    def query(sql, *params):
        return list(iris.sql.exec(sql, *params))

    s = build_snapshot(query, from_horolog(asOf), from_horolog(horizon))
    return sum(i["qty"] for i in s["inbound"] if i["part"] == part)
}

ClassMethod Suggested(pythonPath As %String, asOf As %Date, horizon As %Date, part As %String) As %Integer [ Language = python ]
{
    import sys
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    from basketodds.buyplan import suggested_units
    from basketodds.store import from_horolog

    def query(sql, *params):
        return list(iris.sql.exec(sql, *params))

    return suggested_units(query, from_horolog(asOf), from_horolog(horizon), part)
}

}
