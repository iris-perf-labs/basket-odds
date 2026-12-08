/// Checks saved goals inside a transaction that is rolled back:
///   - a goal the data cannot meet (the bottleneck part is short) is at risk,
///     with the same chance the goal simulator gives on its own, and an open
///     SCO issue that says what to do;
///   - a goal of one basket is on track, with no issue;
///   - cancelling the goal at risk closes its issue;
///   - each check is kept as history.
Class BasketOdds.Setup.GoalsCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK, errors = ""
    tstart
    try {
        set asOf = ##class(BasketOdds.Config).AsOf(), by = $zdate(asOf + 12, 3)
        set hard = ##class(BasketOdds.Engine.Goals).Create("PROD003", "1500", by, "installer check")
        set direct = ##class(BasketOdds.API.Goal).Report("PROD003", 1500, asOf + 12)
        set:hard.status'="atRisk" errors = errors _ $listbuild("1500 PROD003 is " _ hard.status)
        set:+hard.chance'=+direct.chance errors = errors _ $listbuild("chance saved " _ hard.chance _ " simulator " _ direct.chance)
        set:##class(BasketOdds.Setup.ActionsCheck).IssueStatus(hard.uid)'="open" errors = errors _ $listbuild("issue " _ ##class(BasketOdds.Setup.ActionsCheck).IssueStatus(hard.uid))

        set easy = ##class(BasketOdds.Engine.Goals).Create("PROD003", "1", by)
        set:easy.status'="onTrack" errors = errors _ $listbuild("1 PROD003 is " _ easy.status)
        set:##class(BasketOdds.Setup.ActionsCheck).IssueStatus(easy.uid)'="missing" errors = errors _ $listbuild("an on-track goal has an issue")

        do ##class(BasketOdds.Engine.Goals).Cancel(hard.uid)
        set:##class(BasketOdds.Setup.ActionsCheck).IssueStatus(hard.uid)'="closed" errors = errors _ $listbuild("issue after cancel " _ ##class(BasketOdds.Setup.ActionsCheck).IssueStatus(hard.uid))
        set uid = hard.uid
        &sql(SELECT COUNT(*) INTO :n FROM BasketOdds_Data.GoalCheck WHERE goalUid = :uid)
        set:n'=1 errors = errors _ $listbuild("history rows " _ n)
        &sql(SELECT todo INTO :todo FROM BasketOdds_Data.GoalCheck WHERE goalUid = :uid)
        write "Goals check: 1,500 PROD003 by ", by, " at risk (", $fnumber(direct.chance * 100, "", 0), "%; ", $get(todo),
            "), 1 basket on track, cancel closes the issue", !
    } catch ex {
        set sc = ex.AsStatus()
        set:ex.%IsA("BasketOdds.API.Error") sc = $$$ERROR($$$GeneralError, ex.HttpStatus _ " " _ ex.Name)
    }
    trollback 1  // only our level: an IPM install runs inside its own transaction
    if $$$ISOK(sc) && (errors '= "") {
        set sc = $$$ERROR($$$GeneralError, "Goals differ: " _ $listtostring(errors, "; "))
    }
    quit sc
}

}
