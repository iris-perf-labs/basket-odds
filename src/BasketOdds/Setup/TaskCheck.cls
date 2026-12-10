/// Check of the day's list ticks (action kind task), inside a transaction that
/// is rolled back: a tick is saved as done with who and when, the same line
/// cannot be ticked twice, undo cancels it and the line can be ticked again;
/// a bad line, a day outside the next week and a reject are refused.
Class BasketOdds.Setup.TaskCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK, errors = ""
    tstart
    try {
        set asOf = ##class(BasketOdds.Config).AsOf()
        set ref = $zdate(asOf + 3, 3) _ "|pick"
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("task", ref, "approve", "", .tick))
        set:(tick.status'="done")||(tick.decidedBy="")||(tick.issueUid'="") errors = errors _ $listbuild("tick saved as " _ tick.status _ " by " _ tick.decidedBy)
        set twice = 0
        try {
            $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("task", ref, "approve", "", .x))
        } catch ex {
            set twice = ex.%IsA("BasketOdds.API.Error") && (ex.HttpStatus = 409)
        }
        set:'twice errors = errors _ $listbuild("the same line was ticked twice")
        do ##class(BasketOdds.Engine.Actions).Undo(tick.uid, "check: not picked yet")
        set uid = tick.uid
        &sql(SELECT status INTO :st FROM BasketOdds_Data.Action WHERE uid = :uid)
        set:st'="cancelled" errors = errors _ $listbuild("undo left " _ st)
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("task", ref, "approve", "check: picked", .again))
        set refused = 0
        set cases = [[(ref _ "x"), "approve"], [($zdate(asOf + 3, 3) _ "|dance"), "approve"], [($zdate(asOf, 3) _ "|pick"), "approve"],
                     [($zdate(asOf + 30, 3) _ "|pick"), "approve"], [($zdate(asOf + 3, 3) _ "|calls"), "reject"], ["pick", "approve"]]
        for i = 0:1:cases.%Size() - 1 {
            set c = cases.%Get(i)
            try {
                $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("task", c.%Get(0), c.%Get(1), "x", .x))
                set errors = errors _ $listbuild("accepted: " _ c.%ToJSON())
            } catch ex {
                if ex.%IsA("BasketOdds.API.Error") && ((ex.HttpStatus = 400) || (ex.HttpStatus = 404)) {
                    set refused = refused + 1
                } else {
                    set errors = errors _ $listbuild("case " _ c.%ToJSON() _ ": " _ ex.DisplayString())
                }
            }
        }
        if errors '= "" {
            set sc = $$$ERROR($$$GeneralError, "Task check: " _ $listtostring(errors, "; "))
        } else {
            write "Task check: " _ ref _ " ticked by " _ tick.decidedBy _ ", second tick refused, undone and ticked again; " _ refused _ " of " _ cases.%Size() _ " bad ticks refused", !
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    trollback 1
    quit sc
}

}
