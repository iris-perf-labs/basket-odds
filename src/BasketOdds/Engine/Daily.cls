/// The daily run, as an IRIS task: on the public demo, start the demo day over; follow approved actions in SCO, run the
/// odds and the buy plan, check the data health and every promised order. Each
/// order whose parts are ready in less than 90% of futures raises or refreshes its SCO issue.
Class BasketOdds.Engine.Daily Extends %SYS.Task.Definition
{

Parameter TaskName = "Basket Odds daily";

Method OnTask() As %Status
{
    set sc = $$$OK
    // Public demo: undo yesterday's decisions first (lots go back to their zones), then look at
    // the weather again, so every visitor starts from the same day. Off unless turned on.
    set:##class(BasketOdds.Config).DemoReset() sc = ..DemoDayOver()
    do ##class(BasketOdds.SCO.Order).PlaceDue()
    do ##class(BasketOdds.Engine.Actions).Reconcile()
    // No analysis stays waiting for Sam on an issue that is already closed (SCO/Choice.cls).
    do ##class(BasketOdds.SCO.Choice).EndOrphans()
    set sc = $$$ADDSC(sc, ##class(BasketOdds.Engine.Odds).Run())
    set sc = $$$ADDSC(sc, ##class(BasketOdds.Engine.Health).Run())
    set sc = $$$ADDSC(sc, ##class(BasketOdds.Engine.Promises).CheckAll())
    quit sc
}

/// Undoes every decision of the demo day (lots go back to their zones), then reads the weather
/// again: in this order, so a humid spell whose lots were moved is found again.
ClassMethod DemoDayOver() As %Status
{
    set sc = $$$OK
    try {
        set r = ##class(BasketOdds.API.Actions).ResetDemo({"note": "Demo day started over by the daily task"})
        write "Demo reset: ", r.promisesCancelled, " promised orders cancelled, ", r.undone, " decisions undone, ", r.kept.%Size(), " kept", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit $$$ADDSC(sc, ##class(BasketOdds.Humidity.Assess).Run())
}

}
