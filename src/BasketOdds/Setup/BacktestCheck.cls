/// Checks the newest delivery backtest against plain SQL: for every cutoff,
/// the shipments in transit with an ETA from the next day to the business
/// date (the questions), and how many arrived by their ETA (the answers).
/// Also: the bands add up to the questions, the scores are possible, the engine beats the
/// best single number, and chances of 90% or more are at most 5 points too hopeful.
Class BasketOdds.Setup.BacktestCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK
    try {
        set id = ##class(BasketOdds.Engine.Backtest).Latest()
        if id = "" {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "No backtest to check"))
        }
        set bt = ##class(BasketOdds.Data.Backtest).%OpenId(id)
        set asOf = bt.asOf
        set sql = "SELECT COUNT(*) AS n, SUM(CASE WHEN CAST(actualTimeOfArrival AS DATE) <= CAST(estimatedTimeOfArrival AS DATE) "
            _ "AND CAST(actualTimeOfArrival AS DATE) <= ? THEN 1 ELSE 0 END) AS yes FROM SC_Data.SupplyShipment "
            _ "WHERE CAST(actualShipDate AS DATE) <= ? "
            _ "AND (actualTimeOfArrival IS NULL OR CAST(actualTimeOfArrival AS DATE) > ?) "
            _ "AND CAST(estimatedTimeOfArrival AS DATE) > ? AND CAST(estimatedTimeOfArrival AS DATE) <= ?"
        set points = 0, yes = 0
        for cutoff = bt.firstCutoff:1:asOf - 1 {
            set rs = ##class(%SQL.Statement).%ExecDirect(, sql, asOf, cutoff, cutoff, cutoff, asOf)
            if rs.%SQLCODE < 0 {
                $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message))
            }
            do rs.%Next()
            set points = points + rs.n, yes = yes + rs.yes
        }
        set errors = ""
        set came = $select(points: $fnumber(yes / points, "", 3), 1: 0)
        if (points '= bt.points) || (+came '= +bt.cameTrue) {
            set errors = errors _ $listbuild("questions/came true engine " _ bt.points _ "/" _ bt.cameTrue _ " sql " _ points _ "/" _ came)
        }
        set bands = ##class(%DynamicArray).%FromJSON(bt.bands)
        set inBands = 0, iter = bands.%GetIterator()
        while iter.%GetNext(, .b) {
            set inBands = inBands + b.points
            if (b.meanChance < b.from) || (b.meanChance > b.to) || (b.cameTrue < 0) || (b.cameTrue > 1) {
                set errors = errors _ $listbuild("band " _ b.from _ " impossible")
            }
        }
        set:inBands'=bt.points errors = errors _ $listbuild("bands hold " _ inBands _ " of " _ bt.points)
        if (bt.brier < 0) || (bt.brier > 1) || (bt.skill > 1) || (bt.brierBase < 0) || (bt.brierSupplier <= 0) || (bt.brierHindsight <= 0) {
            set errors = errors _ $listbuild("impossible scores")
        }
        // The claims of the README: better than any single number, and a chance of 90% or more keeps its word.
        set:bt.brier'<bt.brierHindsight errors = errors _ $listbuild("no better than the best single number")
        set top = bands.%Get(bands.%Size() - 1)
        if (top.from < .9) || ((top.meanChance - top.cameTrue) > .05) {
            set errors = errors _ $listbuild("chances of 90% or more came true " _ top.cameTrue _ ", given " _ top.meanChance)
        }
        write "Backtest check: ", points, " questions, ", yes, " arrived by the ETA, from ", $zdate(bt.firstCutoff, 3), !
        if errors '= "" {
            set sc = $$$ERROR($$$GeneralError, "Backtest differs: " _ $listtostring(errors, "; "))
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

}
