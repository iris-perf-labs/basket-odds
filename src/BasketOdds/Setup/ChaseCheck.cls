/// Check of the call log to a supplier (action kind chase), inside a
/// transaction that is rolled back:
///   1. a call with a new day writes the ETA to the SCO delivery, keeps the
///      committed day (the on-time KPI does not move) and records the old ETA;
///   2. the call shows in GET /board on that delivery;
///   3. undo puts the old ETA back and leaves two audit rows;
///   4. a call without a new day changes nothing in SCO, and on a delivery
///      without an ETA the undo clears the one the call set;
///   5. negative tests: no note, a day in the past, a bad day, reject, a
///      delivered shipment and eta on another kind are refused.
Class BasketOdds.Setup.ChaseCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK, errors = ""
    tstart
    try {
        set asOf = ##class(BasketOdds.Config).AsOf(), as = $zdate(asOf, 3)
        &sql(SELECT TOP 1 uid, estimatedTimeOfArrival, committedTimeOfArrival INTO :ship, :eta0, :com0
             FROM SC_Data.SupplyShipment
             WHERE actualTimeOfArrival IS NULL AND CAST(committedTimeOfArrival AS DATE) < :as AND estimatedTimeOfArrival IS NOT NULL
             ORDER BY committedTimeOfArrival, uid)
        if SQLCODE '= 0 $$$ThrowStatus($$$ERROR($$$GeneralError, "Chase check: no late delivery to call about"))
        set newDay = $zdate(asOf + 3, 3)

        // 1. Call with a new day.
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("chase", ship, "approve", "check: truck left today", .call, {"eta": (newDay)}))
        &sql(SELECT CAST(estimatedTimeOfArrival AS DATE), committedTimeOfArrival INTO :eta1, :com1 FROM SC_Data.SupplyShipment WHERE uid = :ship)
        set:$zdate(eta1, 3)'=newDay errors = errors _ $listbuild("ETA in SCO " _ $zdate(eta1, 3) _ ", expected " _ newDay)
        set:com1'=com0 errors = errors _ $listbuild("committed day changed: " _ com0 _ " -> " _ com1)
        set:call.status'="done" errors = errors _ $listbuild("call saved as " _ call.status)
        set:call.previousDate'=##class(BasketOdds.Cube.Fn).Day(eta0) errors = errors _ $listbuild("old ETA not kept")
        set:call.issueUid'="" errors = errors _ $listbuild("a call opened an SCO issue")
        // 1b. The issue SCO's KPI opened for this late delivery is closed, with the call.
        set kpi = ##class(BasketOdds.Setup.KPIs).#LATEKPI, cuid0 = call.uid _ ":%"
        &sql(SELECT COUNT(*) INTO :kpiIssues FROM SC_Data.Issue WHERE triggerObjectId = :kpi AND impactedObjectId = :ship)
        &sql(SELECT COUNT(*) INTO :kpiClosed FROM SC_Data.Issue WHERE triggerObjectId = :kpi AND impactedObjectId = :ship AND status = 'closed' AND resolutionNote LIKE :cuid0)
        set:(kpiIssues'=1)||(kpiClosed'=1) errors = errors _ $listbuild("SCO KPI issue of the delivery: " _ kpiIssues _ " found, " _ kpiClosed _ " closed by the call")

        // 2. The board shows it on the delivery.
        set board = {}.%FromJSON(##class(BasketOdds.API.Board).Report())
        set seen = ""
        set it = board.inbound.%GetIterator()
        while it.%GetNext(, .x) {
            set:(x.shipment=ship)&&$isobject(x.lastCall) seen = x.lastCall.uid
        }
        set:seen'=call.uid errors = errors _ $listbuild("board shows call " _ seen _ ", expected " _ call.uid)

        // 3. Undo puts the old ETA back.
        do ##class(BasketOdds.Engine.Actions).Undo(call.uid, "check: wrong delivery")
        &sql(SELECT estimatedTimeOfArrival INTO :eta2 FROM SC_Data.SupplyShipment WHERE uid = :ship)
        set:eta2'=eta0 errors = errors _ $listbuild("undo left ETA " _ eta2 _ ", was " _ eta0)
        set cuid = call.uid
        &sql(SELECT COUNT(*) INTO :n FROM BasketOdds_Data.ActionEvent WHERE actionUid = :cuid)
        &sql(SELECT status INTO :st FROM BasketOdds_Data.Action WHERE uid = :cuid)
        set:(n'=2)||(st'="cancelled") errors = errors _ $listbuild("after undo: " _ st _ ", " _ n _ " audit rows")
        &sql(SELECT COUNT(*) INTO :kpiOpen FROM SC_Data.Issue WHERE triggerObjectId = :kpi AND impactedObjectId = :ship AND status = 'open')
        set:kpiOpen'=1 errors = errors _ $listbuild("undo did not open the SCO KPI issue of the delivery again")

        // 4. A call without a day changes nothing in SCO.
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("chase", ship, "approve", "check: no answer", .call2))
        &sql(SELECT estimatedTimeOfArrival INTO :eta3 FROM SC_Data.SupplyShipment WHERE uid = :ship)
        set:eta3'=eta0 errors = errors _ $listbuild("a call without a day changed the ETA")

        // 4b. A delivery without an ETA: the call sets one, the undo clears it again.
        &sql(SELECT TOP 1 uid INTO :bare FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival IS NULL AND estimatedTimeOfArrival IS NULL)
        if SQLCODE = 0 {
            $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("chase", bare, "approve", "check: first date", .call3, {"eta": (newDay)}))
            do ##class(BasketOdds.Engine.Actions).Undo(call3.uid, "check: undo")
            &sql(SELECT estimatedTimeOfArrival INTO :eta4 FROM SC_Data.SupplyShipment WHERE uid = :bare)
            set:eta4'="" errors = errors _ $listbuild("undo left ETA " _ eta4 _ " on a delivery that had none")
        }

        // 5. Refused.
        &sql(SELECT TOP 1 uid INTO :delivered FROM SC_Data.SupplyShipment WHERE CAST(actualTimeOfArrival AS DATE) <= :as)
        set refused = 0
        set cases = [["chase", (ship), "approve", "", "", 400], ["chase", (ship), "approve", "x", (as), 400],
                     ["chase", (ship), "approve", "x", "next week", 400], ["chase", (ship), "reject", "x", "", 400],
                     ["chase", (delivered), "approve", "x", "", 404], ["humidity", "x", "approve", "x", (newDay), 400]]
        for i = 0:1:cases.%Size() - 1 {
            set c = cases.%Get(i)
            try {
                $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide(c.%Get(0), c.%Get(1), c.%Get(2), c.%Get(3), .x, {"eta": (c.%Get(4))}))
                set errors = errors _ $listbuild("accepted: " _ c.%ToJSON())
            } catch ex {
                if ex.%IsA("BasketOdds.API.Error") && (ex.HttpStatus = c.%Get(5)) {
                    set refused = refused + 1
                } else {
                    set errors = errors _ $listbuild("case " _ c.%ToJSON() _ ": " _ ex.DisplayString())
                }
            }
        }

        if errors '= "" {
            set sc = $$$ERROR($$$GeneralError, "Chase check: " _ $listtostring(errors, "; "))
        } else {
            write "Chase check: call on " _ ship _ " moved the SCO ETA " _ $zdate(##class(BasketOdds.Cube.Fn).Day(eta0), 3) _ " -> " _ newDay
                _ " with the committed day kept, shown on the board, undone back; " _ refused _ " of " _ cases.%Size() _ " bad calls refused", !
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    trollback 1
    quit sc
}

}
