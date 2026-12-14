/// %UnitTest wrapper over the checks the installer runs, so they can be run again at any time
/// from the standard IRIS test manager: scripts/unit-tests.sh, or in a terminal
/// do ##class(%UnitTest.Manager).DebugRunTestCase("", "BasketOdds.Tests.Checks")
/// Each check compares what the engine stored with SQL written apart from it; the ones that
/// write (actions, promised orders) roll back their own transaction.
Class BasketOdds.Tests.Checks Extends %UnitTest.TestCase
{

Method TestKPIs()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.KPIs).Check(), "KPIs match SQL")
}

Method TestLots()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.LotsCheck).Run(), "next lot picking")
}

Method TestHumidity()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.HumidityCheck).Run(), "humidity spells and actions")
}

Method TestOdds()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.OddsCheck).Run(), "latest simulation run and buy plan")
}

Method TestTravel()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.TravelCheck).Run(), "shipments on the road drawn from travel times, rolled back")
}

Method TestBacktest()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.BacktestCheck).Run(), "backtest and calibration")
}

Method TestDataHealth()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.DataHealthCheck).Run(), "data health rules")
}

Method TestActions()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.ActionsCheck).Run(), "actions end to end, rolled back")
}

Method TestPromises()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.PromisesCheck).Run(), "promised orders, rolled back")
}

Method TestBIViews()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.BICheck).Run(), "BI views match the tables they read")
}

Method TestPurchases()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.PurchaseCheck).Run(), "Adjusted and planned purchases are measured, saved, audited and refused when wrong")
}

Method TestReceipt()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.ReceiptCheck).Run(), "A delivery received at the dock enters SCO's stock, leaves the day's figures alone and can be undone")
}

Method TestStock()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.StockCheck).Run(), "Stock coverage equals the engine and the buy plan")
}

Method TestExplain()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.ExplainCheck).Run(), "Every number in the API answers has an explanation")
}

Method TestDocs()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.DocsCheck).Run(), "The API documentation lists every route and nothing else, and its page is served")
}

Method TestScenario()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.ScenarioCheck).Run(1), "The storm week switches on and off and puts every value back")
}

Method TestAnalysis()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.AnalysisCheck).Run(), "SCO analyses every Basket Odds issue through our process with the expected recommendation")
}

Method TestUndo()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.UndoCheck).Run(), "Undo writes a new record, reopens or cancels, and refuses what SCO already has")
}

Method TestAudit()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.AuditCheck).Run(), "Every field change is recorded, cannot be edited and the reader cannot write")
}

Method TestDashboard()
{
    do $$$AssertStatusOK(##class(BasketOdds.Setup.Dashboard).Check(), "Dashboard pivots run and late orders match SQL and the run")
}

/// A query that fails must throw, never come back as an empty result.
Method TestFailedQueryThrows()
{
    set thrown = 0
    try {
        do ##class(BasketOdds.API.SQL).Run("SELECT x FROM BasketOdds_Data.NoSuchTable")
    } catch ex {
        set thrown = 1
    }
    do $$$AssertTrue(thrown, "a failed query throws")
}

}
