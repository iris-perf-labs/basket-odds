Include Ensemble

/// Context of the Basket Odds issue analysis (BasketOdds.SCO.AnalysisProcess).
/// SCO starts an analysis for every open issue that names this process; the
/// process answers each question from the newest Basket Odds numbers and saves
/// a one-line recommendation on SCO's own analysis row, where the SCO issue
/// screens show it.
/// Same rules as the SCO Workbench processes on sc-framework 1.7.3: open the
/// analysis row the router created, never assign issueId, save only the
/// analysis and set its final status here.
Class BasketOdds.SCO.AnalysisContext Extends SC.Core.BP.IssueContext
{

/// Production item name, which is also the processName our issues carry.
Parameter ITEM = "Basket Odds Issue Analysis";

/// Which Basket Odds problem the issue is: supplier, goal, humidity or other.
Property kind As %String(MAXLEN = 16);

/// Answer of the last question: yes or no.
Property answer As %String(MAXLEN = 8);

/// The numbers the questions and the recommendation use (JSON).
Property facts As %String(MAXLEN = 4000);

Property runAnalysisId As %Integer;

Property runIssueUid As %String(MAXLEN = 256);

/// Questions asked and answers, for the analysis supportingData.
Property decisionPath As %String(MAXLEN = 2000);

Property outcome As %String(MAXLEN = 128);

/// Opens the analysis row and the issue, and loads the facts for its kind.
Method Load(request As SC.Core.BP.Message.IssueAnalysisRequest)
{
    set ..runAnalysisId = request.issueAnalysisId, ..runIssueUid = request.issueId
    set ..analysis = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(request.issueAnalysisId)
    if '$isobject(..analysis) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Issue analysis " _ request.issueAnalysisId _ " not found")) }
    set ..analysis.processName = request.targetProcess
    set ..issue = ##class(SC.Core.Util.ScObjectUtil).getObjectByUid("Issue", request.issueId)
    if '$isobject(..issue) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Issue " _ request.issueId _ " not found")) }
    set facts = ..Facts(..issue.triggerObjectId, ..issue.impactedObjectType, ..issue.impactedObjectId, request.issueId)
    set ..kind = facts.kind, ..facts = facts.%ToJSON()
    set ..decisionPath = facts.kind _ ": "
}

/// The facts an analysis of this issue uses. Also called by the check, so it
/// is a class method and reads only tables.
ClassMethod Facts(trigger As %String, type As %String, impacted As %String, issueUid As %String) As %DynamicObject
{
    if trigger = "BasketOdds.Engine.LateShipments" {
        // The delivery itself must still be in SCO.
        if type = "SupplyShipment" {
            &sql(SELECT COUNT(*) INTO :found FROM SC_Data.SupplyShipment WHERE uid = :impacted)
        } else {
            &sql(SELECT COUNT(*) INTO :found FROM SC_Data.PurchaseOrderLine WHERE uid = :impacted)
        }
        if 'found { $$$ThrowStatus($$$ERROR($$$GeneralError, type _ " " _ impacted _ " not found")) }
        set run = ##class(BasketOdds.Engine.Odds).LatestRun()
        set (late, gain, part, units, supplier, planned, kind) = ""
        &sql(SELECT lateBasketsCaused, gainBaskets, partId, units, supplierId, plannedDay, deliveryKind
             INTO :late, :gain, :part, :units, :supplier, :planned, :kind
             FROM BasketOdds_Data.ExpediteOption WHERE oddsRun = :run AND deliveryRef = :impacted)
        quit {"kind": "supplier", "delivery": (impacted), "transit": (kind = "transit"), "supplier": (supplier),
            "planned": ($select(planned = "": "", 1: $zdate(planned, 3))), "part": (part), "units": (+units),
            "late": (+late), "gain": (+gain), "oddsRun": (run)}
    }
    if trigger = "BasketOdds.Engine.Goals" {
        set goal = ##class(BasketOdds.Data.Goal).UidIndexOpen(issueUid)
        if '$isobject(goal) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Goal " _ issueUid _ " not found")) }
        set (todo, best, earliest, bottleneck) = ""
        &sql(SELECT TOP 1 todo, mostWith90, earliestDayFor90, bottleneck INTO :todo, :best, :earliest, :bottleneck
             FROM BasketOdds_Data.GoalCheck WHERE goalUid = :issueUid ORDER BY checkedAsOf DESC, ID DESC)
        quit {"kind": "goal", "goal": (issueUid), "product": (goal.productId), "baskets": (goal.baskets),
            "due": ($zdate(goal.due, 3)), "chance": (+goal.chance), "mostWith90": (best),
            "earliestFor90": ($select(earliest = "": "", 1: $zdate(earliest, 3))), "bottleneck": (bottleneck), "todo": (todo)}
    }
    if trigger = "BasketOdds.Humidity.Assess" {
        set spell = ##class(BasketOdds.Data.HumiditySpell).UidIndexOpen(issueUid)
        if '$isobject(spell) { $$$ThrowStatus($$$ERROR($$$GeneralError, "Humidity spell " _ issueUid _ " not found")) }
        quit {"kind": "humidity", "zone": (spell.zoneCode), "risk": (spell.riskLevel), "peak": (spell.peakHumidity),
            "peakHour": (spell.peakHour), "lots": (spell.lots), "units": (spell.units), "action": (spell.action)}
    }
    quit {"kind": "other", "trigger": (trigger)}
}

/// Answers one question of the tree from the facts: yes or no.
Method Ask(question As %String) As %String
{
    set f = {}.%FromJSON(..facts)
    set yes = $case(question,
        "atRisk": f.late >= ##class(BasketOdds.Engine.LateShipments).#MINBASKETS,
        "onTimeHelps": f.gain >= 1,
        "onTrack": f.chance >= 0.9,
        "canMakeIt": f.todo '[ "Too late",
        "critical": f.risk = "critical",
        : "")
    if yes = "" { $$$ThrowStatus($$$ERROR($$$GeneralError, "Unknown question " _ question)) }
    set ..answer = $select(yes: "yes", 1: "no")
    set ..decisionPath = ..decisionPath _ question _ "=" _ ..answer _ "; "
    quit ..answer
}

/// Sets the recommendation reached.
Method Recommend(code As %String)
{
    set ..outcome = ..Text(code, {}.%FromJSON(..facts))
    set ..decisionPath = ..decisionPath _ "-> " _ code
}

/// The one line SCO shows as the analysis recommendation (128 characters).
ClassMethod Text(code As %String, f As %DynamicObject) As %String
{
    set text = $case(code,
        "track": "No basket depends on this delay now: track the delivery.",
        "onTime": "Ask " _ f.supplier _ " to deliver " _ f.part _ $select(f.transit: " on its ETA ", 1: " by ") _ f.planned
            _ ": +" _ $fnumber(f.gain, ",", 0) _ " baskets on time (" _ $fnumber(f.late, ",", 0) _ " at risk).",
        "buyElsewhere": $fnumber(f.late, ",", 0) _ " baskets at risk and an on-time delivery alone does not save them: buy "
            _ f.part _ " per the buy plan.",
        "keep": "On track: " _ $fnumber(f.chance * 100, "", 0) _ "% chance of " _ $fnumber(f.baskets, ",", 0)
            _ " baskets by " _ f.due _ ". No action.",
        "act": f.todo,
        "lower": "Too late for " _ $fnumber(f.baskets, ",", 0) _ " by " _ f.due _ ": commit to " _ f.mostWith90
            _ $select(f.earliestFor90 '= "": " or move the date to " _ f.earliestFor90, 1: "") _ ".",
        "protect": f.action,
        "watch": "Watch zone " _ f.zone _ ": peak " _ f.peak _ "% at " _ $extract(f.peakHour, 1, 16) _ ", check again at the next forecast.",
        : "Not raised by Basket Odds: review manually.")
    quit $extract(text, 1, 128)
}

/// Saves the recommendation on the analysis row and marks it completed.
Method Finalise()
{
    set ..analysis.recommendation = ..outcome
    set ..analysis.supportingData = $extract(..decisionPath, 1, 512)
    set ..analysis.statusMessage = "Completed by Basket Odds"
    set ..analysis.status = ..analysis.#STATUSCOMPLETED
    $$$ThrowOnError(..analysis.%Save())
}

/// Marks the analysis failed with the error text.
Method Fail()
{
    set msg = $system.Status.GetErrorText(..%LastError)
    $$$LOGERROR(..#ITEM _ " failed for issue " _ ..runIssueUid _ ": " _ msg)
    quit:'$isobject(..analysis)
    set ..analysis.status = ..analysis.#STATUSFAILED
    set ..analysis.statusMessage = $extract(msg, 1, 1024)
    set ..analysis.supportingData = $extract(..decisionPath, 1, 512)
    set sc = ..analysis.%Save()
    if $$$ISERR(sc) { $$$LOGERROR(..#ITEM _ ": could not save the failed analysis: " _ $system.Status.GetErrorText(sc)) }
}

}
