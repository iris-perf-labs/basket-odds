/// Checks the SCO issue analysis of the issues Basket Odds raises: the process
/// is in the production next to SCO's analysis queue and router, every open
/// Basket Odds issue gets an analysis (a late supplier or a humid zone then waits for the
/// planner's choice), and each recommendation is the
/// one the rules below expect from the same numbers. The rules here are written
/// apart from the process tree on purpose, so a wrong branch shows up.
/// Negative test: an order issue whose promised order does not exist (SCO itself refuses an
/// issue about a record it does not have, so the product is real) must end in
/// a failed analysis that says so, and leaves nothing behind.
Class BasketOdds.Setup.AnalysisCheck
{

Parameter NEGATIVE = "BO-CHECK-NOSUCH";

ClassMethod Run() As %Status
{
    set sc = $$$OK
    try {
        set item = ##class(BasketOdds.SCO.AnalysisContext).#ITEM
        $$$ThrowOnError(..Items(item))

        // Every open issue that names our process, analysed now.
        kill expect
        set rs = ##class(%SQL.Statement).%ExecDirect(,
            "SELECT ID, uid, triggerObjectId, impactedObjectType, impactedObjectId FROM SC_Data.Issue WHERE processName = ? AND status <> 'closed' ORDER BY uid", item)
        set n = 0
        while rs.%Next() {
            set f = ##class(BasketOdds.SCO.AnalysisContext).Facts(rs.triggerObjectId, rs.impactedObjectType, rs.impactedObjectId, rs.uid)
            set code = ..Expected(f)
            set expect(rs.uid) = $listbuild(rs.ID, f.kind, ##class(BasketOdds.SCO.AnalysisContext).Text(code, f), code, $select(f.kind = "humidity": f.value, 1: ""))
            set count(f.kind) = $get(count(f.kind)) + 1, count("code", code) = $get(count("code", code)) + 1
            set:(f.kind="humidity")&&($zconvert(f.risk, "L")="critical") count("critical") = $get(count("critical")) + 1
            set n = n + 1
            // SCO analyses a new issue by itself and Upsert asks again when the
            // numbers change; ask here only for an issue with no analysis yet, or one that
            // finished before the analysis saved its options. One still queued or running is
            // left alone: SCO refuses a second one, and WaitAll waits for it.
            set last = $list(..Latest(rs.ID), 1)
            continue:(last'="")&&((f.kind="other")||((last'=##class(SC.Core.Data.Internal.IssueAnalysis).#STATUSCOMPLETED)&&(last'=##class(SC.Core.Data.Internal.IssueAnalysis).#STATUSTERMINATED))||((f.kind="order")&&..HasOptions(rs.ID)))
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Analyse(rs.uid, item))
        }
        if n = 0 { $$$ThrowStatus($$$ERROR($$$GeneralError, "No open Basket Odds issue names " _ item)) }
        // A critical spell must end in "protect": the tree cannot quietly send every spell to "watch".
        if $get(count("critical")) && '$get(count("code", "protect")) { $$$ThrowStatus($$$ERROR($$$GeneralError, count("critical") _ " critical spells and no analysis recommends protecting the zone")) }
        // SCO's queue starts one analysis every CallInterval seconds (5). Three times that and a
        // margin, so a slow machine does not fail the build; a fast one leaves as soon as it ends.
        $$$ThrowOnError(..WaitAll(.expect, 15 * n + 300))

        set uid = "", wrong = 0, options = 0
        for {
            set uid = $order(expect(uid), 1, row)
            quit:uid=""
            set a = ..Latest($list(row, 1))
            set want = $select(($list(row, 2) = "supplier") || ($list(row, 2) = "shortage") || ($list(row, 2) = "humidity"): ##class(SC.Core.Data.Internal.IssueAnalysis).#STATUSWORKFLOW, 1: ##class(SC.Core.Data.Internal.IssueAnalysis).#STATUSCOMPLETED)
            if $list(a, 1) '= want {
                $$$ThrowStatus($$$ERROR($$$GeneralError, "Analysis of " _ uid _ " ended " _ $list(a, 1) _ ": " _ $list(a, 3)))
            }
            if $list(a, 2) '= $list(row, 3) {
                set msg = "Analysis of " _ uid _ " recommends """ _ $list(a, 2)
                    _ """, expected """ _ $list(row, 3) _ """ (" _ $list(row, 4) _ ")"
                $$$ThrowStatus($$$ERROR($$$GeneralError, msg))
            }
            if $list(a, 4) '[ ("-> " _ $list(row, 4)) {
                $$$ThrowStatus($$$ERROR($$$GeneralError, "Analysis of " _ uid _ " took path " _ $list(a, 4)))
            }
            // Waiting for a choice must not cost the issue its severity (SCO copies the analysis's own over it).
            &sql(SELECT severity, urgency INTO :severity, :urgency FROM SC_Data.Issue WHERE uid = :uid)
            if ('severity) || ('urgency) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Issue " _ uid _ " has no severity or urgency after its analysis")) }
            set options = options + ..Options(uid, $list(row, 1), $list(row, 2), $list(row, 4), $list(row, 5))
        }

        // Negative test: an order issue with no promised order behind it.
        do ..Negative(item)

        write "Issue analysis: ", n, " Basket Odds issues analysed by SCO through ", item, " (",
            +$get(count("supplier")), " late supplier, ", +$get(count("shortage")), " missing part, ", +$get(count("order")), " promised order, ", +$get(count("humidity")),
            " humidity), every recommendation as expected, ", options, " options saved as SCO action scenarios with the expected one recommended; an order issue with no promised order fails the analysis", !
    } catch ex {
        set sc = ex.AsStatus()
        do ..Cleanup()
    }
    quit sc
}

/// The options of the newest analysis of an issue: option 0 is to do nothing, numbered from 0,
/// exactly one recommended, and it is the option the expected recommendation names. Returns how many.
ClassMethod Options(uid As %String, issueId As %Integer, kind As %String, code As %String, stock As %Numeric = "") As %Integer
{
    &sql(SELECT TOP 1 ID INTO :aid FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = :issueId ORDER BY ID DESC)
    set a = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(aid), n = a.scenarios.Count(), recs = ""
    if kind = "other" quit n
    if n < 2 { $$$ThrowStatus($$$ERROR($$$GeneralError, "Analysis of " _ uid _ " lists " _ n _ " options, expected 2 or more")) }
    for i = 1:1:n {
        set o = a.scenarios.GetAt(i)
        if o.optionNumber '= (i - 1) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Analysis of " _ uid _ " option " _ i _ " is numbered " _ o.optionNumber)) }
        if (i = 1) && (o.optionName '= "Do nothing") { $$$ThrowStatus($$$ERROR($$$GeneralError, "Analysis of " _ uid _ " option 0 is " _ o.optionName)) }
        if (o.description = "") || ((kind = "supplier") && (o.optionName '= "Buy per the buy plan") && (o.timeImpact = "")) {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Analysis of " _ uid _ " option " _ o.optionName _ " has no description or no baskets late"))
        }
        set:o.recommended recs = recs _ $listbuild(o.optionName)
        // No option is worse than doing nothing, and no text says "+-": a loss read as a gain once.
        if i = 1 { set none = o.timeImpact, noneCost = o.costImpact }
        if (none '= "") && (o.timeImpact '= "") && (o.timeImpact > none) {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Analysis of " _ uid _ " option " _ o.optionName _ " leaves " _ o.timeImpact _ " baskets late, more than doing nothing (" _ none _ ")"))
        }
        if (o.description [ "+-") || (o.description [ "US$ -") { $$$ThrowStatus($$$ERROR($$$GeneralError, "Analysis of " _ uid _ " option " _ o.optionName _ " reads: " _ o.description)) }
        if (kind '= "order") && (o.costImpact = "") { $$$ThrowStatus($$$ERROR($$$GeneralError, "Analysis of " _ uid _ " option " _ o.optionName _ " has no cost")) }
        if o.recommended && (kind = "supplier") && (o.timeImpact = "") { $$$ThrowStatus($$$ERROR($$$GeneralError, "Analysis of " _ uid _ " recommends " _ o.optionName _ " with no baskets late measured")) }
    }
    // Humidity: doing nothing about a critical spell costs the stock at stake, and the recommended
    // option is never dearer than another one (a watch spell once recommended its costliest option).
    // (stock is the value the check reads itself; it is 0 once the lots have been moved out).
    if (kind = "humidity") && (code = "protect") && (+noneCost '= +stock) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Analysis of " _ uid _ ": doing nothing about a critical spell costs " _ noneCost _ ", the stock exposed is " _ stock)) }
    if kind = "humidity" {
        for i = 1:1:n {
            set o = a.scenarios.GetAt(i)
            set:o.recommended recCost = o.costImpact
        }
        for i = 1:1:n {
            set o = a.scenarios.GetAt(i)
            if o.costImpact < recCost { $$$ThrowStatus($$$ERROR($$$GeneralError, "Analysis of " _ uid _ " recommends an option costing " _ recCost _ " over " _ o.optionName _ " at " _ o.costImpact)) }
        }
    }
    // Dates read as in the app, not as ISO text.
    for i = 1:1:n {
        quit:kind="order"
        set t = a.scenarios.GetAt(i).description
        if $locate(t, "\d{4}-\d\d-\d\d") { $$$ThrowStatus($$$ERROR($$$GeneralError, "Analysis of " _ uid _ " has an ISO date: " _ t)) }
    }
    set want = ##class(BasketOdds.SCO.AnalysisContext).OptionName(code)
    if recs '= $listbuild(want) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Analysis of " _ uid _ " recommends options " _ $listtostring(recs) _ ", expected " _ want)) }
    quit n
}

/// True if the newest analysis of an issue (by %ID) lists its options.
ClassMethod HasOptions(issueId As %Integer) As %Boolean
{
    set aid = ""
    &sql(SELECT TOP 1 ID INTO :aid FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = :issueId ORDER BY ID DESC)
    set a = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(aid)
    quit $isobject(a) && (a.scenarios.Count() > 0)
}

/// The rules, from the facts alone.
ClassMethod Expected(f As %DynamicObject) As %String
{
    if f.kind = "supplier" {
        quit $select(f.late < 1: "track", f.gain >= 1: "onTime", 1: "buyElsewhere")
    }
    if f.kind = "shortage" {
        quit $select((f.chance < 0.5) || (f.call = ""): "buyBackup", 1: "callFirst")
    }
    if f.kind = "order" {
        quit $select(f.chance >= 0.9: "keep", f.todo [ "Too late": "lower", 1: "act")
    }
    if f.kind = "humidity" {
        // The spell says "Critical"; a case-sensitive compare sent every spell to "watch" once.
        quit $select($zconvert(f.risk, "L") = "critical": "protect", 1: "watch")
    }
    quit "other"
}

/// Our process and SCO's queue and router are in the production and enabled.
ClassMethod Items(item As %String) As %Status
{
    set prod = ##class(BasketOdds.Setup.Production).#PRODUCTION
    for name = item, "Queue Issue Analysis", "Run Issue Analysis" {
        &sql(SELECT Enabled, ClassName INTO :on, :class FROM Ens_Config.Item WHERE Production = :prod AND Name = :name)
        if SQLCODE '= 0 { return $$$ERROR($$$GeneralError, "Production item " _ name _ " missing") }
        if 'on { return $$$ERROR($$$GeneralError, "Production item " _ name _ " disabled") }
        if (name = item) && (class '= "BasketOdds.SCO.AnalysisProcess") {
            return $$$ERROR($$$GeneralError, "Production item " _ name _ " runs " _ class)
        }
    }
    quit $$$OK
}

/// Status, recommendation, message and path of the newest analysis of an issue (by %ID).
ClassMethod Latest(issueId As %Integer) As %List
{
    set (status, rec, msg, path) = ""
    &sql(SELECT TOP 1 %EXACT(status), recommendation, statusMessage, supportingData INTO :status, :rec, :msg, :path
         FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = :issueId ORDER BY ID DESC)
    quit $listbuild(status, rec, msg, path)
}

/// Waits until the newest analysis of every issue has finished.
ClassMethod WaitAll(ByRef expect, seconds As %Integer) As %Status
{
    set done = ##class(SC.Core.Data.Internal.IssueAnalysis).#STATUSCOMPLETED
    set failed = ##class(SC.Core.Data.Internal.IssueAnalysis).#STATUSFAILED
    set waits = ##class(SC.Core.Data.Internal.IssueAnalysis).#STATUSWORKFLOW
    for i = 1:1:seconds {
        set open = "", uid = ""
        for {
            set uid = $order(expect(uid), 1, row)
            quit:uid=""
            set s = $list(..Latest($list(row, 1)), 1)
            if (s '= done) && (s '= failed) && (s '= waits) { set open = uid  quit }
        }
        quit:open=""
        hang 1
    }
    quit $select(open = "": $$$OK, 1: $$$ERROR($$$GeneralError, "Analysis of " _ open _ " not finished in " _ seconds _ " s; see the production Event Log"))
}

ClassMethod Negative(item As %String)
{
    do ..Cleanup()
    &sql(SELECT TOP 1 uid INTO :product FROM SC_Data.Product ORDER BY uid)
    set issue = {"uid": (..#NEGATIVE), "description": "Basket Odds check: promised order that does not exist",
        "triggerType": "API", "triggerObjectId": "BasketOdds.Engine.Promises",
        "impactedObjectType": "Product", "impactedObjectId": (product), "status": "open",
        "severity": 3, "urgency": 3}
    $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Upsert(issue))
    $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Analyse(..#NEGATIVE, item))
    set neg = ..#NEGATIVE
    &sql(SELECT ID INTO :id FROM SC_Data.Issue WHERE uid = :neg)
    kill one
    set one(..#NEGATIVE) = $listbuild(id)
    $$$ThrowOnError(..WaitAll(.one, 180))
    set a = ..Latest(id)
    if ($list(a, 1) '= ##class(SC.Core.Data.Internal.IssueAnalysis).#STATUSFAILED) || ($list(a, 3) '[ ("Promised order " _ ..#NEGATIVE _ " not found")) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "Negative test: analysis of an order issue with no promised order ended " _ $list(a, 1) _ ": " _ $list(a, 3)))
    }
    do ..Cleanup()
    &sql(SELECT COUNT(*) INTO :left FROM SC_Data.Issue WHERE uid = :neg)
    if left { $$$ThrowStatus($$$ERROR($$$GeneralError, "Negative test issue was not removed")) }
}

/// Removes the negative-test issue and its analyses (test rows only).
ClassMethod Cleanup()
{
    set neg = ..#NEGATIVE
    &sql(SELECT ID INTO :id FROM SC_Data.Issue WHERE uid = :neg)
    quit:SQLCODE'=0
    &sql(DELETE FROM SC_Core_Data_Internal.IssueAnalysis WHERE issueId = :id)
    &sql(DELETE FROM SC_Data.Issue WHERE ID = :id)
}

}
