/// Who is signed in and what they can do (GET /me), and where the numbers come
/// from (GET /status): the simulation run behind every screen, when it ran,
/// with which settings, the data health check and the next daily run.
Class BasketOdds.API.Session
{

/// GET /me. The screen shows or hides the approve buttons with canApprove;
/// the server checks the same resource again on every POST.
ClassMethod Me() As %DynamicObject
{
    set canApprove = ''$SYSTEM.Security.Check(##class(BasketOdds.Engine.Actions).#RESOURCE, "USE")
    set role = $select(canApprove: "planner", 1: "viewer")
    set answer = {
        "user": ($username),
        "role": (role),
        "roleMeaning": ($select(canApprove: "Can approve, reject and cancel suggestions and promise store orders. Every decision is signed with this user in the audit trail.", 1: "Reads every screen; cannot approve, change or save anything.")),
        "canApprove": (canApprove),
        "canRead": 1
    }
    do answer.%Set("canApprove", canApprove, "boolean")
    do answer.%Set("canRead", 1, "boolean")
    quit answer
}

/// GET /status. ready is false (HTTP 503) until the first run and data
/// health check exist.
ClassMethod Status() As %DynamicObject
{
    set runId = ##class(BasketOdds.Engine.Odds).LatestRun()
    set healthAt = ##class(BasketOdds.Engine.Health).LatestRun()
    set asOf = ##class(BasketOdds.Config).AsOf()
    set answer = {"ready": (runId && (healthAt '= "")), "asOf": ($zdate(asOf, 3)), "user": ($username)}
    do answer.%Set("ready", answer.ready, "boolean")
    // Kept for the clients written before the run block existed.
    set answer.oddsRun = runId, answer.dataHealthAt = healthAt
    if runId {
        set run = ##class(BasketOdds.Data.OddsRun).%OpenId(runId)
        set answer.run = {
            "id": (runId), "startedAt": (run.startedAt), "seconds": (+run.seconds),
            "asOf": ($zdate(run.asOf, 3)), "horizon": ($zdate(run.horizon, 3)),
            "futures": (+run.runs), "futuresForOptions": (+run.optionRuns), "seed": (+run.seed),
            "allocationRule": (run.allocationRule), "shelfLifeDaysForStores": (+run.mrslDays),
            "current": (run.asOf = asOf)
        }
        do answer.run.%Set("current", run.asOf = asOf, "boolean")
    }
    if healthAt '= "" {
        &sql(SELECT COUNT(*), SUM(CASE WHEN bad > 0 THEN 1 ELSE 0 END), SUM(bad) INTO :rules, :failing, :badRows
             FROM BasketOdds_Data.HealthRule WHERE ranAt = :healthAt)
        set answer.dataHealth = {"at": (healthAt), "rules": (+rules), "rulesWithFindings": (+failing), "rowsWithFindings": (+badRows)}
    }
    set answer.nextDailyRun = ..NextDaily()
    // Which data the numbers stand on: the contest data, or our own storm week on top of it.
    set answer.scenario = $select(##class(BasketOdds.Setup.Scenario).Current() = "": "contest data", 1: ##class(BasketOdds.Setup.Scenario).Current())
    set answer.sensors = ##class(BasketOdds.Setup.Scenario).Sensors()
    if 'answer.ready {
        set answer.missing = $select('runId: "no simulation run yet", 1: "no data health check yet")
    }
    quit answer
}

/// Next start of the daily task (follow actions, run the odds, check data), or "".
ClassMethod NextDaily() As %String
{
    set next = ""
    try {
        set id = ##class(%SYS.Task).FindId(##class(BasketOdds.Engine.Daily).#TaskName)
        if id '= "" {
            set task = ##class(%SYS.Task).%OpenId(id)
            set:task.DayNextScheduled'="" next = $zdatetime(task.DayNextScheduled _ "," _ task.TimeNextScheduled, 3)
        }
    } catch {
        set next = ""
    }
    quit next
}

}
