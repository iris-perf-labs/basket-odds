/// Newest data-health run: per SCO table, a score and the rules behind it.
Class BasketOdds.API.Health
{

ClassMethod Report() As %DynamicObject
{
    set at = ##class(BasketOdds.Engine.Health).LatestRun()
    if at = "" {
        throw ##class(BasketOdds.API.Error).New(404, "No data health run yet: run BasketOdds.Engine.Health")
    }
    set tables = {}, order = []
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT tableName, ruleKey, rule, total, bad, handling, asOf, tableRows "
        _ "FROM BasketOdds_Data.HealthRule WHERE ranAt = ? ORDER BY tableName, ruleKey", at)
    while rs.%Next() {
        set asOf = rs.asOf
        set t = tables.%Get(rs.tableName)
        if t = "" {
            set t = {"table": (rs.tableName), "rows": (+rs.tableRows), "rowsToFix": 0, "rules": []}
            do tables.%Set(rs.tableName, t), order.%Push(rs.tableName)
        }
        set t.rowsToFix = t.rowsToFix + rs.bad
        do t.rules.%Push({"rule": (rs.rule), "rowsLooked": (+rs.total), "breaking": (+rs.bad),
            "share": ($select(rs.total: $fnumber(rs.bad / rs.total * 100, "", 1) + 0, 1: 0)), "whatTheAppDoes": (rs.handling)})
    }
    set list = []
    set iter = order.%GetIterator()
    while iter.%GetNext(, .name) {
        set t = tables.%Get(name)
        set fix = $select(t.rowsToFix > t.rows: t.rows, 1: t.rowsToFix)
        set t.score = $select(t.rows: $fnumber((1 - (fix / t.rows)) * 100, "", 1) + 0, 1: 100)
        do list.%Push(t)
    }
    // The weather feed: what the Data Integration pipeline loaded, from where and when.
    set weather = {"rows": 0}
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT COUNT(*) AS n, MIN(readingHour) AS fromHour, MAX(readingHour) AS toHour, "
        _ "MAX(loadedAt) AS loaded, MAX(source) AS src FROM BasketOdds_Data.WeatherHour")
    if rs.%Next() && (+rs.n > 0) {
        set weather = {"rows": (+rs.n), "fromHour": (rs.fromHour), "toHour": (rs.toHour), "loadedAt": (rs.loaded), "source": (rs.src)}
    }
    quit {
        "asOf": ($zdate(asOf, 3)),
        "checkedAt": (at),
        "weather": (weather),
        "scoreMeaning": "Per table: share of its rows that break no rule (100 = nothing to fix). A row breaking two rules is counted twice, so the score can only be lower than the truth, never higher.",
        "tables": (list)
    }
}

}
