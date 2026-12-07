/// Humidity rules shared by the cube, the KPI and the issue job.
/// A zone is judged by the most sensitive stock it holds right now: a zone
/// with cookies has tighter limits than a zone with only nuts.
Class BasketOdds.Humidity.Rules
{

/// Limits of the most sensitive category with usable stock in the zone, as
/// $listbuild(warnAbove, criticalAbove, category). Empty if the zone holds no
/// stock with a limit.
ClassMethod ZoneLimits(zone As %String) As %List
{
    if $data(%BasketOddsLimits(zone), cached) {
        quit cached
    }
    set result = ""
    set asOf = ##class(BasketOdds.Config).AsOf()
    set sql = "SELECT TOP 1 l.warnAbove, l.criticalAbove, l.category "
        _ "FROM BasketOdds_Data.LotSlot s "
        _ "JOIN SC_Data.ProductInventory i ON i.uid = s.lotUid "
        _ "JOIN SC_Data.Product p ON p.uid = i.productId "
        _ "JOIN BasketOdds_Data.HumidityLimit l ON l.category = p.productCategory "
        _ "WHERE s.zoneCode = ? AND i.quantity > 0 AND CAST(i.expirationDate AS DATE) >= ? "
        _ "ORDER BY l.warnAbove, l.criticalAbove"
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql, zone, asOf)
    if rs.%Next() {
        set result = $listbuild(+rs.warnAbove, +rs.criticalAbove, rs.category)
    }
    // Cached for the length of one cube build or one assessment run.
    set %BasketOddsLimits(zone) = result
    quit result
}

/// Forget cached limits (call after slotting or limits change).
ClassMethod Reset()
{
    kill %BasketOddsLimits
}

/// Critical, Watch, OK, or NoLimit for one zone-hour.
ClassMethod Level(zone As %String, rh As %Integer) As %String
{
    set limits = ..ZoneLimits(zone)
    quit:limits="" "NoLimit"
    quit:rh="" "NoReading"
    quit $select(rh > $list(limits, 2): "Critical", rh > $list(limits, 1): "Watch", 1: "OK")
}

/// Past, Next7Days or Later, relative to the business date.
ClassMethod Window(hour As %String) As %String
{
    set day = ##class(BasketOdds.Cube.Fn).Day(hour)
    set asOf = ##class(BasketOdds.Config).AsOf()
    quit $select(day = "": "Unknown", day < asOf: "Past", day < (asOf + 7): "Next7Days", 1: "Later")
}

}
