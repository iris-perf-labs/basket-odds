/// Checks task 3 end to end against plain SQL:
///   - every weather hour has an estimate for every zone;
///   - the humidity cube counts the same critical hours per zone as SQL,
///     with each zone's limit taken independently from the stock it holds;
///   - every spell has an SCO issue with the same uid.
Class BasketOdds.Setup.HumidityCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK
    try {
        set errors = ""
        &sql(SELECT COUNT(*) INTO :weather FROM BasketOdds_Data.WeatherHour WHERE temperature IS NOT NULL AND dewPoint IS NOT NULL)
        &sql(SELECT COUNT(*) INTO :zones FROM BasketOdds_Data.Zone)
        &sql(SELECT COUNT(*) INTO :estimates FROM BasketOdds_Data.ZoneHumidity)
        if estimates '= (weather * zones) {
            set errors = errors _ $listbuild("zone estimates " _ estimates _ ", expected " _ (weather * zones))
        }

        set asOf = ##class(BasketOdds.Config).AsOf()
        set from = $zdate(asOf, 3) _ " 00:00:00"
        set to = $zdate(asOf + 7, 3) _ " 00:00:00"
        // Critical limit of a zone = lowest critical limit among the usable stock it holds.
        set sql = "SELECT z.code, "
            _ "(SELECT MIN(l.criticalAbove) FROM BasketOdds_Data.LotSlot s "
            _ " JOIN SC_Data.ProductInventory i ON i.uid = s.lotUid "
            _ " JOIN SC_Data.Product p ON p.uid = i.productId "
            _ " JOIN BasketOdds_Data.HumidityLimit l ON l.category = p.productCategory "
            _ " WHERE s.zoneCode = z.code AND i.quantity > 0 AND CAST(i.expirationDate AS DATE) >= ?) AS lim "
            _ "FROM BasketOdds_Data.Zone z"
        set rs = ##class(%SQL.Statement).%ExecDirect(, sql, asOf)
        set total = 0
        while rs.%Next() {
            set zone = rs.code
            set lim = rs.lim
            set want = 0
            if lim '= "" {
                &sql(SELECT COUNT(*) INTO :want FROM BasketOdds_Data.ZoneHumidity
                     WHERE zoneCode = :zone AND readingHour >= :from AND readingHour < :to AND relativeHumidity > :lim)
            }
            set got = ..CubeCriticalHours(zone)
            if got '= want {
                set errors = errors _ $listbuild(zone _ " critical hours cube " _ got _ " sql " _ want)
            }
            set total = total + want
        }

        &sql(SELECT COUNT(*) INTO :spells FROM BasketOdds_Data.HumiditySpell WHERE assessedAsOf = :asOf)
        &sql(SELECT COUNT(*) INTO :issues FROM BasketOdds_Data.HumiditySpell s, SC_Data.Issue i
             WHERE i.uid = s.uid AND s.assessedAsOf = :asOf)
        if issues '= spells {
            set errors = errors _ $listbuild(spells _ " spells but " _ issues _ " SCO issues")
        }
        // A watch spell never asks to move stock; only a critical one may.
        &sql(SELECT COUNT(*) INTO :watchMoves FROM BasketOdds_Data.HumiditySpell
             WHERE assessedAsOf = :asOf AND riskLevel = 'Watch' AND action LIKE 'Move %')
        if watchMoves {
            set errors = errors _ $listbuild(watchMoves _ " watch spells ask to move stock")
        }
        set errors = errors _ ..MoveCheck(asOf)
        write "Humidity check: ", weather, " weather hours, ", estimates, " zone estimates, ",
            total, " critical zone-hours in the next 7 days, ", spells, " spells with SCO issues", !
        if errors '= "" {
            set sc = $$$ERROR($$$GeneralError, "Humidity differs: " _ $listtostring(errors, "; "))
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Completing a "move to the core racks" spell moves its lots: inside a
/// transaction that is rolled back, the spell is decided as Sam does it, and
/// the zone must hold none of the exposed lots afterwards and the core must
/// hold them, with the action as reason.
/// Negative test: a watch spell moves nothing.
ClassMethod MoveCheck(asOf As %Date) As %List
{
    set errors = ""
    &sql(SELECT TOP 1 uid, zoneCode, peakHumidity INTO :uid, :zone, :peak FROM BasketOdds_Data.HumiditySpell
         WHERE assessedAsOf = :asOf AND riskLevel = 'Critical' AND zoneCode <> 'CORE' AND action %STARTSWITH 'Move ' ORDER BY startHour)
    quit:SQLCODE'=0 ""
    set sql = "SELECT COUNT(*) AS n FROM BasketOdds_Data.LotSlot s "
        _ "JOIN SC_Data.ProductInventory i ON i.uid = s.lotUid "
        _ "JOIN SC_Data.Product p ON p.uid = i.productId "
        _ "JOIN BasketOdds_Data.HumidityLimit l ON l.category = p.productCategory "
        _ "WHERE s.zoneCode = ? AND i.quantity > 0 AND CAST(i.expirationDate AS DATE) >= ? AND l.warnAbove < ?"
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql, zone, asOf, peak), before = $select(rs.%Next(): rs.n, 1: 0)
    quit:before=0 ""
    tstart
    try {
        &sql(SELECT TOP 1 uid INTO :watch FROM BasketOdds_Data.HumiditySpell WHERE assessedAsOf = :asOf AND riskLevel = 'Watch')
        if SQLCODE = 0 {
            &sql(SELECT COUNT(*) INTO :slots FROM BasketOdds_Data.LotSlot WHERE reason = 'moved by check-watch')
            $$$ThrowOnError(##class(BasketOdds.Engine.Actions).MoveLots(watch, "check-watch"))
            &sql(SELECT COUNT(*) INTO :after FROM BasketOdds_Data.LotSlot WHERE reason = 'moved by check-watch')
            set:after'=slots errors = errors _ $listbuild("a watch spell moved lots")
        }
        // The whole path: Sam marks the spell moved (POST /actions), the issue closes, the lots move.
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("humidity", uid, "approve", "move check", .action))
        set moved = "moved by " _ action.uid
        set rs = ##class(%SQL.Statement).%ExecDirect(, sql, zone, asOf, peak), left = $select(rs.%Next(): rs.n, 1: -1)
        &sql(SELECT COUNT(*) INTO :core FROM BasketOdds_Data.LotSlot WHERE zoneCode = 'CORE' AND reason = :moved)
        set:left'=0 errors = errors _ $listbuild(uid _ ": " _ left _ " exposed lots still in " _ zone _ " after the move")
        set:core'=before errors = errors _ $listbuild(uid _ ": " _ core _ " lots moved to the core, expected " _ before)
    } catch ex {
        set errors = errors _ $listbuild("move check failed: " _ ex.DisplayString())
    }
    trollback 1
    quit errors
}

ClassMethod CubeCriticalHours(zone As %String) As %Integer
{
    set mdx = "SELECT [Measures].[%COUNT] ON 0 FROM [BOZoneHumidity] "
        _ "WHERE ([zone].[H1].[code].&[" _ ##class(BasketOdds.Cube.Fn).Label(zone) _ "], [risk].[H1].[level].&[Critical], [window].[H1].[period].&[Next7Days])"
    set result = ##class(%DeepSee.ResultSet).%ExecuteDirect(mdx, , .sc)
    $$$ThrowOnError(sc)
    quit +result.%GetOrdinalValue(1)
}

}
