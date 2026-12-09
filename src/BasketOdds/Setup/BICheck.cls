/// Checks the BI views (schema BasketOdds_BI) against the tables they read, so a report built
/// on them shows the same numbers as the API: same orders, same expected on time, same buy plan.
Class BasketOdds.Setup.BICheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK
    try {
        set runId = ##class(BasketOdds.Engine.Odds).LatestRun()
        if runId = "" $$$ThrowStatus($$$ERROR($$$GeneralError, "BI check needs an odds run"))
        set run = ##class(BasketOdds.Data.OddsRun).%OpenId(runId)
        set errors = ""

        &sql(SELECT COUNT(*), SUM(ChanceOnTime), SUM(CASE WHEN ChanceBand = 'Late' THEN 1 ELSE 0 END),
                    SUM(CASE WHEN Customer IS NULL THEN 1 ELSE 0 END)
             INTO :orders, :onTime, :late, :noName FROM BasketOdds_BI.Orders)
        if SQLCODE < 0 $$$ThrowStatus($$$ERROR($$$GeneralError, "BasketOdds_BI.Orders: SQLCODE " _ SQLCODE))
        set:orders'=run.openOrders errors = errors _ $listbuild("orders " _ orders _ " vs run " _ run.openOrders)
        set:$zabs(onTime - run.ordersOnTimeMean)>0.5 errors = errors _ $listbuild("on time " _ $fnumber(onTime, "", 1) _ " vs run " _ run.ordersOnTimeMean)
        set:late'=run.alreadyLate errors = errors _ $listbuild("late " _ late _ " vs run " _ run.alreadyLate)
        set:noName>0 errors = errors _ $listbuild(noName _ " orders without a customer name")

        &sql(SELECT SUM(Planned) INTO :planned FROM BasketOdds_BI.PlanWeeks)
        set:planned'=run.planBaskets errors = errors _ $listbuild("plan baskets " _ planned _ " vs run " _ run.planBaskets)

        &sql(SELECT COUNT(*), SUM(CASE WHEN Part IS NULL OR Supplier IS NULL THEN 1 ELSE 0 END) INTO :buys, :buyNoName FROM BasketOdds_BI.BuyPlan)
        &sql(SELECT COUNT(*) INTO :buyRows FROM BasketOdds_Data.BuyLine WHERE oddsRun = :runId)
        set:buys'=buyRows errors = errors _ $listbuild("buy plan " _ buys _ " vs table " _ buyRows)
        set:buyNoName>0 errors = errors _ $listbuild(buyNoName _ " purchases without a part or supplier name")

        &sql(SELECT COUNT(*) INTO :cuts FROM BasketOdds_BI.LineCuts)
        &sql(SELECT COUNT(*) INTO :cutRows FROM BasketOdds_Data.BuyCut WHERE oddsRun = :runId)
        set:cuts'=cutRows errors = errors _ $listbuild("line cuts " _ cuts _ " vs table " _ cutRows)

        &sql(SELECT SUM(ExpiresUnusedValue) INTO :loss FROM BasketOdds_BI.ShelfLoss)
        set:$zabs(loss - run.shelfProjectedValue)>1 errors = errors _ $listbuild("shelf loss " _ loss _ " vs run " _ run.shelfProjectedValue)

        &sql(SELECT COUNT(*) INTO :promised FROM BasketOdds_BI.PromisedOrders)
        &sql(SELECT COUNT(*) INTO :promiseRows FROM BasketOdds_Data.Promise)
        set:promised'=promiseRows errors = errors _ $listbuild("promised orders " _ promised _ " vs table " _ promiseRows)

        write "BI check: ", orders, " orders (", $fnumber(onTime, "", 1), " expected on time, ", late, " late), ",
            planned, " plan baskets, ", buys, " purchases, ", cuts, " line cuts, $", $fnumber(loss, ",", 0), " expiring unused, ", promised, " promised orders", !
        if errors '= "" set sc = $$$ERROR($$$GeneralError, "BI views differ: " _ $listtostring(errors, "; "))
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

}
