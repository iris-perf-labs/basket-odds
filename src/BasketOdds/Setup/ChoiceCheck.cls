/// Check of the planner's choice on an SCO issue analysis (BasketOdds.SCO.Choice).
///   1. inside a transaction that is rolled back, every option of a late supplier, of a missing part
///      and of a humid zone does what it says: call asks the supplier of the first delivery, the
///      backup buys the missing units from the quickest supplier; hold the date asks the supplier, do nothing rejects the request,
///      buy approves this week's purchases once (a second time finds them approved), protect moves
///      the lots and watch leaves them;
///   2. the whole loop through SCO, with a test issue of our own: the analysis waits, the choice
///      wakes it, SCO gets the result. The humid spell behind it is removed first, so the option
///      must fail, be reported to SCO as failed and be asked again, and no decision is left behind;
///   3. refused: an unknown issue, an option that is not in the list, doing nothing without a reason.
Class BasketOdds.Setup.ChoiceCheck
{

Parameter TEST = "HUM-CORE-CHECK";

ClassMethod Run() As %Status
{
    set sc = $$$OK, errors = "", did = ""
    tstart
    try {
        set errors = ..Options(.did)
    } catch ex {
        set sc = ex.AsStatus()
        set:ex.%IsA("BasketOdds.API.Error") sc = $$$ERROR($$$GeneralError, ex.HttpStatus _ " " _ ex.Name)
    }
    trollback 1
    if $$$ISOK(sc) {
        try {
            set errors = errors _ ..Loop(.loop)
        } catch ex {
            set sc = ex.AsStatus()
            set:ex.%IsA("BasketOdds.API.Error") sc = $$$ERROR($$$GeneralError, ex.HttpStatus _ " " _ ex.Name)
        }
        do ..Cleanup()
    }
    // No analysis left waiting for a choice on a closed issue: SCO ends them, and the morning sweep
    // (Choice.EndOrphans) ends any left over.
    set wf = ##class(SC.Core.Data.Internal.IssueAnalysis).#STATUSWORKFLOW
    &sql(SELECT COUNT(*) INTO :orphans FROM SC_Core_Data_Internal.IssueAnalysis a JOIN SC_Data.Issue i ON i.ID = a.issueId WHERE a.status = :wf AND i.status = 'closed')
    set:orphans errors = errors _ $listbuild(orphans _ " analyses wait for a choice on a closed issue")
    quit:$$$ISERR(sc) sc
    quit:errors'="" $$$ERROR($$$GeneralError, "Choice differs: " _ $listtostring(errors, "; "))
    write "Choice check: ", $listtostring(did, ", "), "; through SCO: ", loop, !
    quit $$$OK
}

/// Every option, carried out and rolled back by the caller.
ClassMethod Options(Output did As %List) As %List
{
    set errors = "", did = "", run = ##class(BasketOdds.Engine.Odds).LatestRun()
    set by = ##class(BasketOdds.SCO.AnalysisContext).ShipDay(##class(BasketOdds.Config).AsOf())
    // Two late deliveries: one to hold, one to leave. And one of a part the plan buys this week.
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT i.uid, i.impactedObjectId AS ref, e.partId, "
        _ "(SELECT COUNT(*) FROM BasketOdds_Data.BuyLine b WHERE b.oddsRun = e.oddsRun AND b.partId = e.partId AND b.orderBy <= ?) AS buys "
        _ "FROM SC_Data.Issue i JOIN BasketOdds_Data.ExpediteOption e ON e.deliveryRef = i.impactedObjectId AND e.oddsRun = ? "
        _ "WHERE i.status <> 'closed' AND i.triggerObjectId = 'BasketOdds.Engine.LateShipments' ORDER BY i.uid", by, run)
    set n = 0, buyUid = ""
    while rs.%Next() {
        set n = n + 1, late(n) = rs.uid, ref(n) = rs.ref
        set:(buyUid="")&&(rs.buys>0) buyUid = rs.uid, buys = rs.buys
    }
    if n < 2 quit $listbuild("fewer than 2 late-supplier issues to check")
    set errors = errors _ ..One(late(1), 1, "Hold the date", "expedite", "approved", ref(1), .did)
    set errors = errors _ ..One(late(2), 0, "Do nothing", "expedite", "rejected", ref(2), .did)
    if buyUid '= "" {
        set text = ##class(BasketOdds.SCO.Choice).Do(buyUid, ..Choice(buyUid, 2, "Buy per the buy plan"))
        &sql(SELECT COUNT(*) INTO :made FROM BasketOdds_Data.Action WHERE choiceIssue = :buyUid AND kind = 'buy' AND status = 'approved')
        set:made'=buys errors = errors _ $listbuild("buy approved " _ made _ " purchases, the plan has " _ buys)
        set again = ##class(BasketOdds.SCO.Choice).Do(buyUid, ..Choice(buyUid, 2, "Buy per the buy plan"))
        set:again'["already approved" errors = errors _ $listbuild("buying twice answered: " _ again)
        set did = did _ $listbuild("buy per the plan approves " _ made _ " purchase(s) once")
    }
    // A part store orders wait for: call, buy a backup, or nothing.
    set (short, call, quick) = ""
    &sql(SELECT TOP 1 uid, callShipment, buySupplier, units INTO :short, :call, :quick, :need FROM BasketOdds_Data.Shortage WHERE oddsRun = :run ORDER BY orders DESC)
    if short '= "" {
        if quick '= "" {
            set errors = errors _ ..One(short, 2, "Buy a backup", "buy", "approved", "", .did)
            &sql(SELECT TOP 1 units, supplierId INTO :units, :from FROM BasketOdds_Data.Action WHERE choiceIssue = :short AND kind = 'buy' ORDER BY ID DESC)
            set po = ""
            &sql(SELECT p.uid INTO :po FROM SC_Data.PurchaseOrder p JOIN BasketOdds_Data.Action a ON a.uid = p.uid WHERE a.choiceIssue = :short AND p.orderStatus = 'OPEN' AND p.supplierId = :quick)
            set:po="" errors = errors _ $listbuild("the backup has no purchase order in SCO")
            set:(units'=need)||(from'=quick) errors = errors _ $listbuild("the backup is " _ units _ " units from " _ from)
        }
        if call '= "" {
            for pick = $listbuild(1, "Call the supplier first", "approved"), $listbuild(0, "Do nothing", "rejected") {
                tstart
                set errors = errors _ ..One(short, $list(pick, 1), $list(pick, 2), "expedite", $list(pick, 3), call, .did)
                trollback 1
            }
        }
    }
    // Humidity: a critical spell with lots to move, watched and then protected.
    set hum = ""
    &sql(SELECT TOP 1 uid, zoneCode INTO :hum, :zone FROM BasketOdds_Data.HumiditySpell
         WHERE riskLevel = 'Critical' AND zoneCode <> 'CORE' AND action %STARTSWITH 'Move ' ORDER BY uid)
    if hum '= "" {
        set before = ..Lots(zone)
        tstart
        do ##class(BasketOdds.SCO.Choice).Do(hum, ..Choice(hum, 2, "Watch the zone"))
        set watched = ..Lots(zone)
        trollback 1
        do ##class(BasketOdds.SCO.Choice).Do(hum, ..Choice(hum, 1, "Protect the lots"))
        set moved = before - ..Lots(zone)
        set:watched'=before errors = errors _ $listbuild("watching moved " _ (before - watched) _ " lots")
        set:moved<1 errors = errors _ $listbuild("protecting moved no lots out of " _ zone)
        set did = did _ $listbuild("protect moves " _ moved _ " lots, watch none")
    }
    quit errors
}

ClassMethod One(uid As %String, number As %Integer, name As %String, kind As %String, status As %String, ref As %String, ByRef did As %List) As %List
{
    do ##class(BasketOdds.SCO.Choice).Do(uid, ..Choice(uid, number, name))
    set (got, who) = ""
    &sql(SELECT TOP 1 status, decidedBy INTO :got, :who FROM BasketOdds_Data.Action WHERE choiceIssue = :uid AND kind = :kind ORDER BY ID DESC)
    if (got '= status) || (who '= "check-planner") quit $listbuild(name _ " left " _ kind _ " " _ got _ " by " _ who)
    set did = did _ $listbuild($zconvert(name, "L") _ " leaves the request " _ status)
    quit ""
}

ClassMethod Choice(uid As %String, number As %Integer, name As %String) As BasketOdds.Data.IssueChoice
{
    set c = ##class(BasketOdds.Data.IssueChoice).%New()
    set c.issueUid = uid, c.optionNumber = number, c.optionName = name, c.chosenBy = "check-planner", c.note = "check", c.status = "requested"
    quit c
}

ClassMethod Lots(zone As %String) As %Integer
{
    &sql(SELECT COUNT(*) INTO :n FROM BasketOdds_Data.LotSlot WHERE zoneCode = :zone)
    quit +$get(n)
}

/// The whole loop in SCO with a test issue.
ClassMethod Loop(Output text As %String) As %List
{
    set errors = "", uid = ..#TEST, text = ""
    do ..Cleanup()
    set asOf = ##class(BasketOdds.Config).AsOf(), day = $zdate(asOf + 1, 3)
    set s = ##class(BasketOdds.Data.HumiditySpell).%New()
    set s.uid = uid, s.zoneCode = "CORE", s.startHour = day _ " 00:00:00", s.endHour = day _ " 01:00:00", s.hours = 1
    set s.peakHumidity = 60, s.peakHour = day _ " 00:00:00", s.riskLevel = "Watch", s.limitCategory = "Cookies", s.warnAbove = 55, s.criticalAbove = 65
    set s.action = "Check the lots.", s.assessedAsOf = asOf
    $$$ThrowOnError(s.%Save())
    set issue = {"uid": (uid), "description": "Basket Odds check: a humid spell of the build", "triggerType": "externalEvent",
        "triggerObjectId": "BasketOdds.Humidity.Assess", "impactedObjectType": "Location", "impactedObjectId": "LOC-WARE-001", "status": "open", "severity": 3, "urgency": 3,
        "processName": (##class(BasketOdds.SCO.AnalysisContext).#ITEM)}
    $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Upsert(issue))
    $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Analyse(uid, ##class(BasketOdds.SCO.AnalysisContext).#ITEM, 1))
    if '..Wait(uid, "", .first) quit $listbuild("the analysis of the test issue does not wait for a choice")
    set refused = 0
    for case = $lb("BO-NONE", 1, "", 404), $lb(uid, 9, "", 400), $lb(uid, 0, "", 400) {
        try {
            do ##class(BasketOdds.SCO.Choice).Choose($list(case, 1), $list(case, 2), $list(case, 3))
            set errors = errors _ $listbuild("a wrong choice was accepted: " _ $listtostring(case))
        } catch e {
            if e.%IsA("BasketOdds.API.Error") && (e.HttpStatus = $list(case, 4)) { set refused = refused + 1 }
            else { set errors = errors _ $listbuild("wrong choice " _ $listtostring(case) _ " answered " _ e.DisplayString()) }
        }
    }
    // Answered without saying who: refused, and SCO gets a new analysis.
    new %response
    set %response = ##class(%CSP.Response).%New()
    do ##class(SC.Core.API.KPI.IssueApiImpl).CompleteWorkflow(uid, {"selectedOption": "2", "comment": "check"}, .code)
    if '..Wait(uid, first, .second) quit $listbuild("after an unsigned answer the options did not come back")
    &sql(SELECT TOP 1 status, result INTO :status, :result FROM BasketOdds_Data.IssueChoice WHERE issueUid = :uid ORDER BY ID DESC)
    set:($get(status)'="failed")||($get(result)'["who answered") errors = errors _ $listbuild("an unsigned answer ended " _ $get(status) _ ": " _ $get(result))
    $$$ThrowOnError(##class(BasketOdds.Data.HumiditySpell).UidIndexDelete(uid))
    set c = ##class(BasketOdds.SCO.Choice).Choose(uid, 2, "check")
    set:(c.status'="failed")||(c.result'["No humidity suggestion") errors = errors _ $listbuild("the test choice ended " _ c.status _ ": " _ c.result)
    set text = "a choice reached the waiting analysis, its failure was recorded and left no decision; an answer that does not say who gave it is refused; " _ refused _ " of 3 wrong choices refused"
    quit errors
}

/// Waits until SCO waits for a choice on an issue, in an analysis other than the one given.
ClassMethod Wait(uid As %String, other As %String, Output analysisId As %String) As %Boolean
{
    for i = 1:1:180 {
        set o = ##class(BasketOdds.SCO.Choice).Offer(uid), analysisId = o.analysisId
        if o.waiting && (analysisId '= other) return 1
        hang 1
    }
    quit 0
}

/// Removes the test issue, its analyses and its choices (test rows only).
ClassMethod Cleanup()
{
    set uid = ..#TEST, id = ""
    &sql(SELECT ID INTO :id FROM SC_Data.Issue WHERE uid = :uid)
    if id '= "" {
        // Let an analysis still queued reach its end, then close: SCO cancels its task.
        do ..Settle(id)
        do ##class(BasketOdds.SCO.Issues).Close(uid, "Build check", $username, "noLongerValid")
        do ##class(BasketOdds.SCO.Choice).Sweep()
        hang 1
        &sql(DELETE FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = :id)
        &sql(DELETE FROM SC_Data.Issue WHERE ID = :id)
    }
    &sql(DELETE FROM BasketOdds_Data.IssueChoice WHERE issueUid = :uid)
    &sql(DELETE FROM BasketOdds_Data.HumiditySpell WHERE uid = :uid)
}

ClassMethod Settle(issueId As %Integer)
{
    for i = 1:1:60 {
        &sql(SELECT COUNT(*) INTO :busy FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = :issueId AND status IN ('created', 'in progress', 'running custom bp'))
        quit:'busy
        hang 1
    }
}

}
