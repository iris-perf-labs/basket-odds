/// Saved goals and their daily check (see BasketOdds.Data.Goal).
Class BasketOdds.Engine.Goals
{

/// Below this chance a goal is at risk and gets an SCO issue.
Parameter LEVEL = 0.9;

ClassMethod Create(product As %String, baskets As %String, by As %String, note As %String = "") As BasketOdds.Data.Goal
{
    if '$SYSTEM.Security.Check(##class(BasketOdds.Engine.Actions).#RESOURCE, "USE") {
        throw ##class(BasketOdds.API.Error).New(403, "Saving a goal needs the " _ ##class(BasketOdds.Engine.Actions).#RESOURCE _ " resource")
    }
    // Same validation as the goal simulator.
    set product = $zconvert($zstrip(product, "<>W"), "U")
    do ##class(BasketOdds.API.Goal).Validate(product, baskets, by, .due)
    if $length(note) > 500 {
        throw ##class(BasketOdds.API.Error).New(400, "note is limited to 500 characters")
    }
    set g = ##class(BasketOdds.Data.Goal).%New()
    set g.uid = "BO-GOAL-" _ $translate($justify($increment(^BasketOdds.ActionId), 5), " ", "0")
    set g.productId = product, g.baskets = +baskets, g.due = due, g.note = $zstrip(note, "<>W")
    set g.createdBy = $username, g.createdAt = $zdatetime($horolog, 3)
    $$$ThrowOnError(g.%Save())
    $$$ThrowOnError(..CheckOne(g))
    quit g
}

ClassMethod Cancel(uid As %String) As BasketOdds.Data.Goal
{
    if '$SYSTEM.Security.Check(##class(BasketOdds.Engine.Actions).#RESOURCE, "USE") {
        throw ##class(BasketOdds.API.Error).New(403, "Cancelling a goal needs the " _ ##class(BasketOdds.Engine.Actions).#RESOURCE _ " resource")
    }
    set g = ##class(BasketOdds.Data.Goal).UidIndexOpen(uid)
    if '$isobject(g) {
        throw ##class(BasketOdds.API.Error).New(404, "No goal " _ uid)
    }
    if g.status = "cancelled" {
        throw ##class(BasketOdds.API.Error).New(409, uid _ " is already cancelled")
    }
    set g.status = "cancelled"
    $$$ThrowOnError(g.%Save())
    if g.issueUid '= "" {
        $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Close(g.issueUid, "Goal cancelled by " _ $username, $username, "noLongerValid"))
    }
    quit g
}

/// Checks every goal that is not cancelled. Returns how many are at risk.
ClassMethod CheckAll(Output atRisk As %Integer) As %Status
{
    set sc = $$$OK, atRisk = 0, n = 0
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM BasketOdds_Data.Goal WHERE status IS NULL OR status IN ('onTrack', 'atRisk')")
    while rs.%Next() {
        set g = ##class(BasketOdds.Data.Goal).UidIndexOpen(rs.uid)
        set one = ..CheckOne(g)
        set:$$$ISERR(one) sc = $$$ADDSC(sc, one)
        set n = n + 1, atRisk = atRisk + (g.status = "atRisk")
    }
    write "Goals: ", n, " checked, ", atRisk, " at risk", !
    quit sc
}

/// Runs the goal simulator for one goal on the business date, keeps the
/// result, and opens, refreshes or closes its SCO issue.
ClassMethod CheckOne(g As BasketOdds.Data.Goal) As %Status
{
    set sc = $$$OK
    try {
        set asOf = ##class(BasketOdds.Config).AsOf()
        if g.due < asOf {
            set g.status = "pastDue", g.checkedAsOf = asOf
            $$$ThrowOnError(g.%Save())
            if g.issueUid '= "" {
                $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Close(g.issueUid, "Due date " _ $zdate(g.due, 3) _ " has passed.", ##class(BasketOdds.Engine.Actions).#SYSTEMUSER, "noLongerValid"))
            }
            quit
        }
        set r = ##class(BasketOdds.API.Goal).Report(g.productId, g.baskets, g.due)
        set todo = ..Todo(r)
        set c = ##class(BasketOdds.Data.GoalCheck).%New()
        set c.goalUid = g.uid, c.checkedAsOf = asOf, c.checkedAt = $zdatetime($horolog, 3)
        set c.chance = r.chance, c.verdict = r.verdict, c.mostWith90 = r.mostWith90, c.bottleneck = r.bottleneck
        set c.earliestDayFor90 = $select(r.earliestDayFor90 = "": "", 1: $zdateh(r.earliestDayFor90, 3)), c.todo = todo
        $$$ThrowOnError(c.%Save())
        set g.checkedAsOf = asOf, g.chance = r.chance, g.mostWith90 = r.mostWith90
        if r.chance < ..#LEVEL {
            set g.status = "atRisk", g.issueUid = g.uid
            $$$ThrowOnError(g.%Save())
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Upsert(..Issue(g, r, todo)))
        } else {
            set g.status = "onTrack"
            $$$ThrowOnError(g.%Save())
            if g.issueUid '= "" {
                $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Close(g.issueUid, "Back on track on " _ $zdate(asOf, 3) _ ": " _ $fnumber(r.chance * 100, "", 0) _ "% chance.", ##class(BasketOdds.Engine.Actions).#SYSTEMUSER))
                set g.issueUid = ""
                $$$ThrowOnError(g.%Save())
            }
        }
    } catch ex {
        set sc = ex.AsStatus()
        set:ex.%IsA("BasketOdds.API.Error") sc = $$$ERROR($$$GeneralError, ex.HttpStatus _ " " _ ex.Name)
    }
    quit sc
}

/// The first thing to do for a goal at risk, from the simulator's answer.
ClassMethod Todo(r As %DynamicObject) As %String
{
    if r.chance >= ..#LEVEL {
        quit "Nothing: the goal is on track."
    }
    set todo = "Short of " _ r.bottleneck _ "; most with 90%: " _ r.mostWith90 _ " baskets."
    set iter = r.parts.%GetIterator()
    while iter.%GetNext(, .p) {
        continue:(p.part'=r.bottleneck)||('p.orderMore.%Size())
        set o = p.orderMore.%Get(0)
        if o.stillInTime {
            set todo = "Order about " _ p.shortWith90 _ " more " _ p.part _ " from " _ o.supplier _ " by " _ o.orderBy _ "."
        } else {
            set todo = "Too late to order " _ p.part _ " for this day; most with 90%: " _ r.mostWith90 _ " baskets"
                _ $select(r.earliestDayFor90 '= "": ", all of them by " _ r.earliestDayFor90, 1: "") _ "."
        }
    }
    quit todo
}

ClassMethod Issue(g As BasketOdds.Data.Goal, r As %DynamicObject, todo As %String) As %DynamicObject
{
    set asOf = ##class(BasketOdds.Config).AsOf()
    set data = {"goal": (g.uid), "product": (g.productId), "baskets": (g.baskets), "by": ($zdate(g.due, 3)),
        "chance": (r.chance), "mostWith90": (r.mostWith90), "earliestFor90": (r.earliestDayFor90),
        "bottleneck": (r.bottleneck), "checked": ($zdate(asOf, 3)), "record": "BasketOdds_Data.GoalCheck"}.%ToJSON()
    quit {
        "uid": (g.uid),
        "description": ($extract("Goal at risk: " _ $fnumber(g.baskets, ",", 0) _ " " _ g.productId _ " by " _ $zdate(g.due, 3)
            _ ", " _ $fnumber(r.chance * 100, "", 0) _ "% chance. " _ todo, 1, 128)),
        "triggerType": "API",
        "triggerObjectId": "BasketOdds.Engine.Goals",
        "impactedObjectType": "Product",
        "impactedObjectId": (g.productId),
        "status": "open",
        "severity": ($select(r.chance < 0.5: 2, 1: 3)),
        "urgency": ($select(g.due - asOf <= 3: 1, g.due - asOf <= 10: 2, 1: 3)),
        "processName": (##class(BasketOdds.SCO.AnalysisContext).#ITEM),
        "issueData": ($extract(data, 1, 512))
    }
}

}
