/// Checks the newest delivery backtest against plain SQL: for every cutoff,
/// the shipments in transit with an ETA from the next day to the business
/// date (the questions), and how many arrived by their ETA (the answers).
/// Also: the bands add up to the questions, the scores are possible, the engine beats the
/// best single number, and chances of 90% or more are at most 5 points too hopeful.
/// The next-working-day question is recounted the same way, overdue trucks included.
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
        set errors = errors _ ..NextWorkingDay(bt)
        // The test it never saw: learned on the middle morning, asked on every later one, and the
        // claim of the README: better than the best single number there too.
        set h = $select(bt.heldOut '= "": ##class(%DynamicObject).%FromJSON(bt.heldOut), 1: "")
        if '$isobject(h) || 'h.questions || (h.cutoffs '= (bt.asOf - $zdateh(h.firstMorning, 3))) || ($zdateh(h.learnedOn, 3) '= (bt.firstCutoff + ((bt.asOf - bt.firstCutoff) \ 2))) {
            set errors = errors _ $listbuild("held-out test missing or not on the middle morning")
        } elseif h.brier '< h.brierHindsight {
            set errors = errors _ $listbuild("held out: no better than the best single number")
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

/// Every truck on the road on each morning, the overdue ones apart, and whether it was here in
/// time; and per part and morning, whether at least one of its deliveries was.
ClassMethod NextWorkingDay(bt As BasketOdds.Data.Backtest) As %List
{
    set n = ##class(%DynamicObject).%FromJSON(bt.nextWorkingDay), asOf = bt.asOf, errors = ""
    set road = "FROM SC_Data.SupplyShipment s WHERE CAST(s.actualShipDate AS DATE) <= ? AND (s.actualTimeOfArrival IS NULL OR CAST(s.actualTimeOfArrival AS DATE) > ?)"
    // Only suppliers with a delivery by then have trips to draw from.
    set road = road _ " AND EXISTS (SELECT 1 FROM SC_Data.SupplyShipment d WHERE d.supplierId = s.supplierId AND CAST(d.actualTimeOfArrival AS DATE) <= ?)"
    set here = "CASE WHEN CAST(s.actualTimeOfArrival AS DATE) <= ? THEN 1 ELSE 0 END"
    set late = "CASE WHEN CAST(s.estimatedTimeOfArrival AS DATE) <= ? THEN 1 ELSE 0 END"
    set (q, yes, over, overYes, parts, partsYes) = 0
    for c = bt.firstCutoff:1:asOf - n.days {
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n, SUM(" _ here _ ") AS yes, SUM(" _ late _ ") AS o, SUM((" _ late _ ") * (" _ here _ ")) AS oy " _ road,
            c + n.days, c, c, c + n.days, c, c, c)
        if rs.%SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message)) }
        do rs.%Next()
        set q = q + rs.n, yes = yes + rs.yes, over = over + rs.o, overYes = overYes + rs.oy
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n, SUM(g) AS yes FROM (SELECT l.productId, MAX(" _ here _ ") AS g FROM SC_Data.SupplyShipmentLine l "
            _ "JOIN SC_Data.SupplyShipment s ON s.uid = l.supplyShipmentId " _ $piece(road, "FROM SC_Data.SupplyShipment s ", 2, 99) _ " GROUP BY l.productId)", c + n.days, c, c, c)
        if rs.%SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message)) }
        do rs.%Next()
        set parts = parts + rs.n, partsYes = partsYes + rs.yes
    }
    for row = $listbuild("every", q, yes), $listbuild("overdue", over, overYes), $listbuild("anyOfPart", parts, partsYes) {
        set name = $list(row, 1), want = $list(row, 2), got = n.%Get(name)
        set came = $select(want: +$fnumber($list(row, 3) / want, "", 4), 1: "")
        if (got.questions '= want) || (+got.cameTrue '= +came) {
            set errors = errors _ $listbuild("next working day, " _ name _ ": engine " _ got.questions _ "/" _ got.cameTrue _ " sql " _ want _ "/" _ came)
        }
    }
    // The claims on screen: the overdue trucks are in it, and one of the deliveries of a part does come.
    set:'over errors = errors _ $listbuild("no overdue truck was asked about")
    set:((n.anyOfPart.meanChance - n.anyOfPart.cameTrue) > .02) errors = errors _ $listbuild("one of the deliveries of a part came " _ n.anyOfPart.cameTrue _ ", given " _ n.anyOfPart.meanChance)
    write "Next working day: ", q, " trucks asked about (", over, " past their ETA), ", yes, " here in ", n.days, " days; at least one delivery of a part, ", partsYes, " of ", parts, !
    quit errors
}

}
