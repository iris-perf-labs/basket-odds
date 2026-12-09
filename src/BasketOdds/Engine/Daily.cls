/// The daily run, as an IRIS task: follow approved actions in SCO, run the
/// odds and the buy plan, check the data health and every promised order. Each
/// order whose parts are ready in less than 90% of futures raises or refreshes its SCO issue.
Class BasketOdds.Engine.Daily Extends %SYS.Task.Definition
{

Parameter TaskName = "Basket Odds daily";

Method OnTask() As %Status
{
    set sc = $$$OK
    do ##class(BasketOdds.Engine.Actions).Reconcile()
    set sc = $$$ADDSC(sc, ##class(BasketOdds.Engine.Odds).Run())
    set sc = $$$ADDSC(sc, ##class(BasketOdds.Engine.Health).Run())
    set sc = $$$ADDSC(sc, ##class(BasketOdds.Engine.Promises).CheckAll())
    quit sc
}

}
