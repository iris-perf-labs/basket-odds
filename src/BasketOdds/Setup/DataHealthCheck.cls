/// Checks the newest data-health run against what the engine actually did:
/// the open orders it left out are the stale ones the health rule counts, and
/// the expired lots it never offers are the ones the health rule counts.
Class BasketOdds.Setup.DataHealthCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK
    try {
        set at = ##class(BasketOdds.Engine.Health).LatestRun()
        set runId = ##class(BasketOdds.Engine.Odds).LatestRun()
        if (at = "") || (runId = "") {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Health check needs a health run and an odds run"))
        }
        set errors = ""
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT ruleKey, total, bad FROM BasketOdds_Data.HealthRule WHERE ranAt = ?", at)
        while rs.%Next() {
            set rule(rs.ruleKey) = $listbuild(rs.total, rs.bad)
            set:(rs.bad<0)||(rs.bad>rs.total) errors = errors _ $listbuild(rs.ruleKey _ " counts more bad rows than rows")
        }
        // Open orders: the odds cover every open order except the stale ones.
        set stale = $get(rule("SC_Data.SalesOrder.openNothingLeft"))
        &sql(SELECT COUNT(*) INTO :inOdds FROM BasketOdds_Data.OrderOdds WHERE oddsRun = :runId)
        if (stale = "") || ($list(stale, 1) - $list(stale, 2) '= inOdds) {
            set errors = errors _ $listbuild("open orders " _ $listget(stale, 1) _ " - stale " _ $listget(stale, 2) _ " but the odds cover " _ inOdds)
        }
        // Expired lots: the shelf-life view counts the same ones.
        set expired = $get(rule("SC_Data.ProductInventory.expiredOnHand"))
        &sql(SELECT SUM(expiredLots) INTO :shelfExpired FROM BasketOdds_Data.ShelfLoss WHERE oddsRun = :runId)
        if (expired = "") || ($list(expired, 2) '= +shelfExpired) {
            set errors = errors _ $listbuild("expired lots health " _ $listget(expired, 2) _ " shelf life " _ +shelfExpired)
        }
        write "Health check: ", $listget(stale, 2), " stale open orders left out (odds cover ", inOdds, "), ",
            $listget(expired, 2), " expired lots never offered", !
        if errors '= "" {
            set sc = $$$ERROR($$$GeneralError, "Health differs: " _ $listtostring(errors, "; "))
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

}
