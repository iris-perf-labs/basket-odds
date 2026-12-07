/// The daily run, as an IRIS task: follow approved actions in SCO, run the
/// odds and the buy plan, check the data health and every saved goal. Each
/// goal below 90% raises or refreshes its SCO issue.
Class BasketOdds.Engine.Daily Extends %SYS.Task.Definition
{

Parameter TaskName = "Basket Odds daily";

Method OnTask() As %Status
{
    set sc = $$$OK
    do ##class(BasketOdds.Engine.Actions).Reconcile()
    set sc = $$$ADDSC(sc, ##class(BasketOdds.Engine.Odds).Run())
    set sc = $$$ADDSC(sc, ##class(BasketOdds.Engine.Health).Run())
    set sc = $$$ADDSC(sc, ##class(BasketOdds.Engine.Goals).CheckAll())
    quit sc
}

}
