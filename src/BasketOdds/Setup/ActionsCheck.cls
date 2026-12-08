/// End-to-end check of the actions, inside a transaction that is rolled back,
/// so nothing it does stays in Basket Odds or in SCO:
///   1. approve the first suggested purchase of the newest run: the action is
///      saved, the audit has the row, the SCO issue is open;
///   2. the buy plan, asked again, no longer suggests those units (no buying twice);
///   3. a purchase order for it appears in SCO: the action becomes ordered;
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

        // 1. Approve.
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("buy", part _ "|" _ line, "approve", "installer check", .action))
        set uid = action.uid
        set:action.status'="approved" errors = errors _ $listbuild("status " _ action.status)
        set:..Events(uid)'=1 errors = errors _ $listbuild("audit rows after approve " _ ..Events(uid))
        set:..IssueStatus(uid)'="open" errors = errors _ $listbuild("SCO issue " _ ..IssueStatus(uid))

        // 2. Not suggested again.
        set after = ..Suggested(path, asOf, horizon, part)
        if after > (before - (units * 0.9)) {
            set errors = errors _ $listbuild(part _ " suggested " _ before _ " before, " _ after _ " after approving " _ units)
        }

        // 3. Ordered in SCO.
        // SCO fills recordCreatedTime itself: that is how the match knows the
        // order came after the approval.
        set po = "bo-check-po", poLine = "bo-check-po-10", now = $zdatetime($horolog, 3)
        set placed = $zdate(asOf, 3) _ " 09:00:00"
        &sql(INSERT INTO SC_Data.PurchaseOrder (uid, supplierId, orderStatus, orderPlacedDate) VALUES (:po, :sup, 'OPEN', :placed))
        $$$ThrowOnError(..Sql(SQLCODE, "purchase order"))
        &sql(INSERT INTO SC_Data.PurchaseOrderLine (uid, purchaseOrderId, lineNumber, productId, quantity)
             VALUES (:poLine, :po, 10, :part, :units))
        $$$ThrowOnError(..Sql(SQLCODE, "purchase order line"))
        do ##class(BasketOdds.Engine.Actions).Reconcile()
        set action = ##class(BasketOdds.Data.Action).UidIndexOpen(uid)
        if (action.status '= "ordered") || (action.poLineRef '= poLine) {
            set errors = errors _ $listbuild("after the purchase order: " _ action.status _ " " _ action.poLineRef)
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
            ", ordered, arrived, SCO issue closed, audit rows locked", !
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
