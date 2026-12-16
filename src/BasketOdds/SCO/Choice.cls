Include Ensemble

/// The planner's choice on an SCO issue analysis. The analysis (BasketOdds.SCO.AnalysisProcess)
/// saves its options and waits; the choice goes through SCO's own call (the one behind
/// POST /api/SC/scbi/v1/completeissueworkflow/{uid}), so it works from the app, from SCO's API or
/// from the Management Portal's workflow inbox. The analysis then wakes up, does what the option says with the
/// same rules, records and undo as any other decision (BasketOdds.Engine.Actions), and tells SCO the result;
/// SCO closes the issue.
///
///   late supplier  Do nothing            the request to hold the date is rejected, with the reason
///                  Hold the date         the supplier is asked to deliver by the planned day
///                  Buy per the buy plan  this week's purchases of the part are approved
///   missing part   Do nothing            the request to the supplier is rejected, with the reason
///                  Call the supplier first  it is asked to deliver by the shipping day
///                  Buy a backup          the missing units are bought from the quickest supplier
///   humidity       Protect the lots      the lots are marked moved and the check is recorded
///                  Watch / Do nothing    the check is recorded, the lots stay where they are
Class BasketOdds.SCO.Choice
{

/// Production item that holds the waiting tasks (an IRIS workflow operation).
Parameter ITEM = "Basket Odds Planner Choice";

Parameter WAITING = "workflow";

/// Chooses an option of the newest analysis of an issue and waits for the result.
ClassMethod Choose(uid As %String, option As %String, note As %String) As BasketOdds.Data.IssueChoice
{
    if '$SYSTEM.Security.Check(##class(BasketOdds.Engine.Actions).#RESOURCE, "USE") {
        throw ##class(BasketOdds.API.Error).New(403, "Choosing needs the " _ ##class(BasketOdds.Engine.Actions).#RESOURCE _ " resource")
    }
    set note = $zstrip(note, "<>W")
    if $length(note) > 400 { throw ##class(BasketOdds.API.Error).New(400, "note is limited to 400 characters") }
    set issue = ..Issue(uid)
    if '$isobject(issue) { throw ##class(BasketOdds.API.Error).New(404, "No Basket Odds issue " _ uid) }
    if issue.status = "closed" { throw ##class(BasketOdds.API.Error).New(409, "Issue " _ uid _ " is already closed") }
    set offer = ..Offer(uid)
    if 'offer.waiting { throw ##class(BasketOdds.API.Error).New(409, "SCO is still analysing this issue: try again in a minute") }
    set name = ..OptionName(offer.options, option)
    if name = "" { throw ##class(BasketOdds.API.Error).New(400, "option must be the number of one of the options of the analysis") }
    if (name = "Do nothing") && (note = "") { throw ##class(BasketOdds.API.Error).New(400, "note must say why nothing is done") }

    set c = ##class(BasketOdds.Data.IssueChoice).%New()
    set c.issueUid = uid, c.analysisId = offer.analysisId, c.optionNumber = option, c.optionName = name
    set c.note = note, c.chosenBy = $username, c.chosenAt = $zdatetime($horolog, 3), c.status = "requested"
    $$$ThrowOnError(c.%Save())

    new %response
    set %response = ##class(%CSP.Response).%New()
    set body = {"selectedOption": (option), "comment": ($extract(name _ ", chosen by " _ $username _ $select(note = "": "", 1: ": " _ note), 1, 500))}
    set reply = ##class(SC.Core.API.KPI.IssueApiImpl).CompleteWorkflow(uid, body, .code)
    if (+$get(code) < 200) || (+$get(code) >= 300) {
        do ##class(%SYS.System).WriteToConsoleLog("Basket Odds: SCO refused a choice on " _ uid _ ": " _ $get(code) _ " " _ $extract($select($isobject($get(reply)): reply.%ToJSON(), 1: $get(reply)), 1, 400))
        do ##class(BasketOdds.Data.IssueChoice).%DeleteId(c.%Id())
        throw ##class(BasketOdds.API.Error).New(409, "SCO did not take the choice: try again in a minute")
    }
    // The analysis carries it out in the production; normally well under a second.
    for i = 1:1:100 {
        do c.%Reload()
        quit:c.status'="requested"
        hang 0.2
    }
    quit c
}

/// Runs in the analysis process once the task is answered.
ClassMethod CarryOut(uid As %String, analysisId As %Integer, option As %String, taskUser As %String)
{
    // "Cancelled": SCO ended this analysis (a newer one started, or the issue was closed). Nothing to do.
    quit:option'?1.2N
    set id = ""
    &sql(SELECT TOP 1 ID INTO :id FROM BasketOdds_Data.IssueChoice
         WHERE issueUid = :uid AND analysisId = :analysisId AND status = 'requested' ORDER BY ID DESC)
    if id '= "" {
        set c = ##class(BasketOdds.Data.IssueChoice).%OpenId(id)
    } else {
        // Answered outside the app: the workflow inbox, or SCO's API (which does not say by whom).
        set c = ##class(BasketOdds.Data.IssueChoice).%New()
        set c.issueUid = uid, c.analysisId = analysisId, c.optionNumber = +option, c.status = "requested"
        set c.chosenBy = $select(taskUser = "": "SCO", 1: taskUser), c.chosenAt = $zdatetime($horolog, 3)
    }
    set sc = $$$OK
    try {
        set c.optionName = ..OptionName(..Offer(uid).options, option)
        if c.optionName = "" { $$$ThrowStatus($$$ERROR($$$GeneralError, "The analysis of " _ uid _ " has no option " _ option)) }
        // Choose() checked the person who clicked. Answered elsewhere, this process runs as the production:
        // the right to approve is the one of whoever answered, not its own.
        if (id = "") && '..MayChoose(taskUser) {
            throw ##class(BasketOdds.API.Error).New(403, $select(taskUser = "": "SCO does not say who answered: choose in the app", 1: taskUser _ " may not approve: choosing needs the " _ ##class(BasketOdds.Engine.Actions).#RESOURCE _ " resource"))
        }
        set c.result = $extract(..Do(uid, c), 1, 500)
        // A missing part: SCO's scenario analysis of the same options keeps the snapshot of the one done.
        do ##class(BasketOdds.SCO.WhatIf).Chosen(uid, c.optionName)
    } catch ex {
        set sc = ex.AsStatus()
        set c.result = $extract($select(ex.%IsA("BasketOdds.API.Error"): ex.Name, 1: $SYSTEM.Status.GetOneErrorText(sc)), 1, 500)
        set:ex.%IsA("BasketOdds.API.Error") sc = $$$ERROR($$$GeneralError, ex.Name)
    }
    // SCO marks the issue "workflow action triggered" just after it wakes this process: report only then.
    for i = 1:1:100 {
        set issue = ..Issue(uid)
        quit:'$isobject(issue)||(issue.status'=..#WAITING)
        hang 0.1
    }
    set told = ##class(SC.Core.Util.IssueUtil).WorkflowActionStatus(uid, sc)
    if $$$ISERR(told) { $$$LOGERROR("SCO was not told the result of " _ uid _ ": " _ $SYSTEM.Status.GetErrorText(told)) }
    set failed = $$$ISERR(sc)
    set c.status = $select(failed: "failed", 1: "done")
    // ThrowOnError sets sc, so the outcome is kept apart.
    $$$ThrowOnError(c.%Save())
    if failed {
        $$$LOGERROR("Option " _ c.optionName _ " of " _ uid _ " failed: " _ c.result)
        // The options were out of date: ask for new ones. From another job, because SCO starts no
        // analysis of an issue while this one has not ended.
        job ##class(BasketOdds.SCO.Choice).AskWhenFree(uid)
    }
}

/// Ends, the way SCO does, the analyses still waiting for Sam on an issue that is closed: SCO's own
/// terminateWorkflow cancels the workflow task, and CarryOut takes "Cancelled" as nothing to do. SCO
/// normally does this itself when an issue closes; this sweep, run every morning, makes sure no
/// analysis stays parked if an issue was closed some other way (SQL, a restart in between).
ClassMethod EndOrphans() As %Integer
{
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT a.ID AS aid, i.ID AS id, i.uid AS uid FROM SC_Core_Data_Internal.IssueAnalysis a JOIN SC_Data.Issue i ON i.ID = a.issueId WHERE a.status = ? AND i.status = 'closed'", ..#WAITING)
    set n = 0
    while rs.%Next() {
        set issue = ##class(SC.Data.Issue).%OpenId(rs.id)
        continue:'$isobject(issue)
        try {
            // SCO cancels the task; the analysis is marked terminated, as SCO marks one a newer run replaces.
            do ##class(SC.Core.API.KPI.IssueApiImpl).terminateWorkflow(issue)
            set a = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(rs.aid)
            if $isobject(a) {
                set a.status = a.#STATUSTERMINATED, a.statusMessage = "Ended: the issue was closed while it waited for a choice"
                $$$ThrowOnError(a.%Save())
            }
            set n = n + 1
        } catch ex {
            do ##class(%SYS.System).WriteToConsoleLog("Basket Odds: analysis of closed issue " _ rs.uid _ " not ended: " _ ex.DisplayString())
        }
    }
    quit n
}

/// Asks SCO for a new analysis as soon as the one that just failed is over.
ClassMethod AskWhenFree(uid As %String)
{
    for i = 1:1:60 {
        hang 1
        set sc = ##class(BasketOdds.SCO.Issues).Reopen(uid, "the option chosen could not be carried out")
        set:$$$ISOK(sc) sc = ##class(BasketOdds.SCO.Issues).Analyse(uid, ##class(BasketOdds.SCO.AnalysisContext).#ITEM)
        quit:$$$ISOK(sc)
    }
    if $$$ISERR(sc) { do ##class(%SYS.System).WriteToConsoleLog("Basket Odds: options of " _ uid _ " not asked again: " _ $SYSTEM.Status.GetOneErrorText(sc)) }
}

/// Whether a user, not the current job, holds the right to approve.
ClassMethod MayChoose(user As %String) As %Boolean
{
    quit:user="" 0
    quit +$SYSTEM.Security.CheckUserPermission(user, ##class(BasketOdds.Engine.Actions).#RESOURCE, "USE")
}

/// Does what an option says, with the decisions the app already has. Returns the result in one line.
ClassMethod Do(uid As %String, c As BasketOdds.Data.IssueChoice) As %String
{
    set issue = ..Issue(uid), name = c.optionName
    set note = name _ " (SCO option " _ c.optionNumber _ ")" _ $select(c.note = "": "", 1: ": " _ c.note)
    set by = {"choice": {"issue": (uid), "by": (c.chosenBy), "move": 0}}
    if issue.trigger = "BasketOdds.Humidity.Assess" {
        set by.choice.move = (name = "Protect the lots")
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("humidity", uid, "approve", note, .a, by))
        &sql(SELECT action INTO :advice FROM BasketOdds_Data.HumiditySpell WHERE uid = :uid)
        quit $select(name '= "Protect the lots": "Lots stay where they are.", $extract($get(advice), 1, 5) = "Move ": "Lots marked moved to the core racks.", 1: "Protection recorded; the lots stay, moving them would not help.") _ " Recorded as " _ a.uid _ "."
    }
    if issue.trigger = "BasketOdds.Engine.Shortage" {
        set s = ##class(BasketOdds.Engine.Shortage).Open(uid)
        if '$isobject(s) { throw ##class(BasketOdds.API.Error).New(404, "No shortage " _ uid _ " in the newest run") }
        if name = "Buy a backup" {
            set by.item = s.partId, by.supplier = s.buySupplier, by.units = s.units, by.orderBy = $zdate(s.shipDay, 3)
            $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("buy", "new", "approve", note, .a, by))
            quit $fnumber(a.units, ",", 0) _ " units bought for US$ " _ $fnumber(a.value, ",", 2) _ ": purchase order " _ a.uid _ " is in SCO, asked for " _ $zdate(a.arriveBy, 3) _ "."
        }
        // With no delivery on the road there is no request to reject: the choice itself is the record.
        quit:s.callShipment="" "Nothing is done; the orders wait."
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("expedite", s.callShipment, $select(name = "Do nothing": "reject", 1: "approve"), note, .a, by))
        quit $select(name = "Do nothing": "No supplier is asked; the orders wait for the deliveries on the road. Recorded as ", 1: "Asked to deliver by " _ $zdate(a.arriveBy, 3) _ ". Followed until SCO shows the delivery, as ") _ a.uid _ "."
    }
    set ref = issue.impacted
    if name '= "Buy per the buy plan" {
        set kind = $select(issue.type = "SupplyShipment": "transit", 1: "line") _ "|" _ ref, was = ""
        &sql(SELECT TOP 1 uid INTO :was FROM BasketOdds_Data.Action WHERE kind = 'expedite' AND ref LIKE '%|' || :ref AND status = 'approved' ORDER BY ID DESC)
        if name = "Hold the date" {
            quit:was'="" "The supplier was already asked to hold the date: " _ was _ "."
            $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("expedite", ref, "approve", note, .a, by))
            quit "Asked to deliver by " _ $zdate(a.arriveBy, 3) _ ". Followed as " _ a.uid _ " until SCO shows the delivery."
        }
        quit:was'="" "Nothing else is done; the request to hold the date stands: " _ was _ "."
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("expedite", ref, "reject", note, .a, by))
        quit "The request to hold the date is rejected, as " _ a.uid _ "."
    }
    // Buy: this week's lines of the part, the same the option counts (AnalysisContext.BuyNow). All or none.
    set run = ##class(BasketOdds.Engine.Odds).LatestRun(), by2 = ##class(BasketOdds.SCO.AnalysisContext).ShipDay(##class(BasketOdds.Config).AsOf())
    set part = ""
    &sql(SELECT partId INTO :part FROM BasketOdds_Data.ExpediteOption WHERE oddsRun = :run AND deliveryRef = :ref)
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT partId, lineNo FROM BasketOdds_Data.BuyLine WHERE oddsRun = ? AND partId = ? AND orderBy <= ? ORDER BY lineNo", run, part, by2)
    set uids = "", units = 0, value = 0, already = 0, started = 0, placed = 0
    try {
        tstart
        set started = 1
        while rs.%Next() {
            set line = rs.partId _ "|" _ rs.lineNo
            if ##class(BasketOdds.Engine.Actions).OpenFor("buy", line, run) '= "" { set already = already + 1  continue }
            $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("buy", line, "approve", note, .a, by))
            set uids = uids _ $listbuild(a.uid), units = units + a.units, value = value + a.value, placed = placed + (a.poLineRef '= "")
        }
        tcommit
        set started = 0
    } catch ex {
        trollback:started 1
        throw ex
    }
    set partName = ##class(BasketOdds.SCO.AnalysisContext).Name("Product", part)
    if uids = "" {
        if 'already { throw ##class(BasketOdds.API.Error).New(409, "The buy plan has no purchase of " _ partName _ " to place this week") }
        quit "This week's purchases of " _ partName _ " were already approved."
    }
    quit $listlength(uids) _ " purchase" _ $select($listlength(uids) = 1: "", 1: "s") _ " of " _ partName _ " approved: " _ $fnumber(units, ",", 0) _ " units, US$ " _ $fnumber(value, ",", 0) _ " (" _ $listtostring(uids, ", ") _ "). " _ $select(placed = $listlength(uids): "In SCO now as purchase orders.", 1: placed _ " in SCO now as purchase orders, the others on their order day.")
}

/// After an undo: opens the issue again and asks SCO for a new analysis, so the options come back.
/// Inside a caller's transaction (the build checks) it leaves both alone.
ClassMethod AskAgain(uid As %String, note As %String)
{
    quit:(uid = "")||$tlevel
    set sc = ##class(BasketOdds.SCO.Issues).Reopen(uid, note)
    set:$$$ISOK(sc) sc = ##class(BasketOdds.SCO.Issues).Analyse(uid, ##class(BasketOdds.SCO.AnalysisContext).#ITEM, 1)
    // A missing part: the earlier scenario analysis was resolved with the undone choice; SCO runs it again.
    if $$$ISOK(sc) {
        set s = ##class(BasketOdds.Engine.Shortage).Open(uid)
        do:$isobject(s) ##class(BasketOdds.SCO.WhatIf).Start(s)
    }
    if $$$ISERR(sc) { do ##class(%SYS.System).WriteToConsoleLog("Basket Odds: options of " _ uid _ " not asked again: " _ $SYSTEM.Status.GetOneErrorText(sc)) }
}

/// Ends the analyses that still wait for a choice on an issue closed some other way. SCO cancels the
/// task and the process wakes up and ends. Not inside a caller's transaction: the process is another job.
ClassMethod Sweep() As %Integer
{
    quit:$tlevel 0
    set n = 0
    new %response
    set %response = ##class(%CSP.Response).%New()
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT a.ID AS aid, i.uid AS uid FROM SC_Core_Data_Internal.IssueAnalysis a JOIN SC_Data.Issue i ON i.ID = a.issueId "
        _ "WHERE a.status = 'workflow' AND i.status = 'closed' AND i.triggerObjectId %STARTSWITH 'BasketOdds.'")
    while rs.%Next() {
        try {
            $$$ThrowOnError(##class(SC.Core.API.KPI.IssueApiImpl).terminateWorkflow(##class(SC.Core.Util.ScObjectUtil).getObjectByUid("Issue", rs.uid)))
        } catch ex {
            // No task behind it: only the status is left to correct.
        }
        set a = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(rs.aid)
        set a.status = a.#STATUSTERMINATED, a.statusMessage = "The issue was closed before an option was chosen"
        $$$ThrowOnError(a.%Save())
        set n = n + 1
    }
    quit n
}

/// Every open late-supplier, missing-part and humidity issue with its options, as JSON by issue, for GET /board, and
/// the supplier and missing-part issues closed by a choice, with what was chosen.
ClassMethod Offers() As %String
{
    set out = {}
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid FROM SC_Data.Issue WHERE status <> 'closed' AND triggerObjectId IN ('BasketOdds.Engine.LateShipments', 'BasketOdds.Engine.Shortage', 'BasketOdds.Humidity.Assess')")
    while rs.%Next() { do out.%Set(rs.uid, ..Offer(rs.uid)) }
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT c.issueUid AS uid, c.optionName AS name, c.chosenBy AS who, c.chosenAt, c.result AS result FROM BasketOdds_Data.IssueChoice c "
        _ "JOIN SC_Data.Issue i ON i.uid = c.issueUid WHERE c.status = 'done' AND i.status = 'closed' AND i.resolutionType = 'bpl' AND i.triggerObjectId IN ('BasketOdds.Engine.LateShipments', 'BasketOdds.Engine.Shortage') ORDER BY c.ID")
    while rs.%Next() {
        do out.%Set(rs.uid, {"issue": (rs.uid), "status": "closed", "waiting": false, "options": [], "chosen": {"name": (rs.name), "by": (rs.who), "at": (rs.chosenAt), "result": (rs.result)}})
    }
    quit out.%ToJSON()
}

/// The newest analysis of an issue as the app shows it: its options and whether SCO waits for a choice.
ClassMethod Offer(uid As %String) As %DynamicObject
{
    set out = {"issue": (uid), "status": "", "waiting": false, "analysisId": "", "recommendation": "", "path": "", "options": []}
    set (id, aid, status) = ""
    &sql(SELECT ID, %EXACT(status) INTO :id, :status FROM SC_Data.Issue WHERE uid = :uid)
    quit:id="" out
    set out.status = status
    &sql(SELECT TOP 1 ID INTO :aid FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = :id ORDER BY ID DESC)
    set a = $select(aid = "": "", 1: ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(aid))
    quit:'$isobject(a) out
    do out.%Set("waiting", (status = ..#WAITING) && (a.status = a.#STATUSWORKFLOW), "boolean")
    set out.analysisId = aid, out.recommendation = a.recommendation, out.path = a.supportingData
    for i = 1:1:a.scenarios.Count() {
        set s = a.scenarios.GetAt(i)
        set o = {"number": (+s.optionNumber), "name": (s.optionName), "description": (s.description)}
        do o.%Set("recommended", +s.recommended, "boolean")
        do o.%Set("cost", s.costImpact, $select(s.costImpact = "": "null", 1: "number"))
        do o.%Set("basketsLate", s.timeImpact, $select(s.timeImpact = "": "null", 1: "number"))
        // A missing part: how many baskets wait for it, to read the average against.
        set data = $select($extract(s.supportingData) = "{": {}.%FromJSON(s.supportingData), 1: {})
        do o.%Set("basketsWaiting", data.waiting, $select(data.waiting = "": "null", 1: "number"))
        do out.options.%Push(o)
    }
    // A missing part: SCO's own scenario analysis of the same options, if every date in SCO holds.
    set w = ##class(BasketOdds.SCO.WhatIf).Result(uid)
    set:$isobject(w) out.whatIf = w
    quit out
}

ClassMethod OptionName(options As %DynamicArray, number As %String) As %String
{
    set name = "", it = options.%GetIterator()
    while it.%GetNext(.i, .o) { set:(number'="")&&(o.number=number) name = o.name }
    quit name
}

/// Status, trigger and impacted object of a Basket Odds issue, or "".
ClassMethod Issue(uid As %String) As %DynamicObject
{
    set (status, trigger, type, impacted) = ""
    &sql(SELECT %EXACT(status), triggerObjectId, impactedObjectType, impactedObjectId INTO :status, :trigger, :type, :impacted
         FROM SC_Data.Issue WHERE uid = :uid AND triggerObjectId %STARTSWITH 'BasketOdds.')
    quit:SQLCODE'=0 ""
    quit {"status": (status), "trigger": (trigger), "type": (type), "impacted": (impacted)}
}

}
