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
    // Proof that the rows came through the Data Integration pipeline: the production and its messages.
    set weather.pipeline = ..Pipeline()
    quit {
        "asOf": ($zdate(asOf, 3)),
        "checkedAt": (at),
        "weather": (weather),
        "scoKpis": (..ScoKpis()),
        "scoreMeaning": "Per table: share of its rows that break no rule (100 = nothing to fix). A row breaking two rules is counted twice, so the score can only be lower than the truth, never higher.",
        "tables": (list)
    }
}

/// The KPIs registered in SCO, with the value of SCO's own KPI query now: the MDX that SCO's
/// KPI API builds for each one (ConstructKpiValueMdx and its base), run on the cube. Not
/// GetKpiValue: in SCO 1.7.3 it writes a dump of %request into the HTTP answer (bugs/).
ClassMethod ScoKpis() As %DynamicArray
{
    set out = [], defs = ##class(BasketOdds.Setup.KPIs).Definitions(), api = "SC.Core.API.KPI.KpiApiImpl"
    // The query builders read their filters from %request: an empty one of their own.
    new %request
    set %request = ##class(%CSP.Request).%New()
    set none = ##class(%ListOfDataTypes).%New()
    set it = defs.%GetIterator()
    while it.%GetNext(, .def) {
        set k = {"name": (def.name), "label": (def.label), "cube": (def.deepseeKpiSpec.cube), "valueType": (def.deepseeKpiSpec.valueType)}
        try {
            set kpi = ##class(SC.Core.Analytics.KPI.KpiDefinition).%OpenId($classmethod(api, "GetKpiIdByName", def.name))
            $$$ThrowOnError(..Mdx($classmethod(api, "ConstructKpiValueMdx", kpi, 0, none, none), .raw))
            if k.valueType = "percentage" {
                $$$ThrowOnError(..Mdx($classmethod(api, "constructKpiValueBaseMdx", kpi, 0, none, none), .base))
                do k.%Set("value", $select(base: $fnumber(raw / base * 100, "", 0), 1: 0), "number"), k.%Set("raw", raw, "number"), k.%Set("base", base, "number")
            } else {
                do k.%Set("value", raw, "number")
            }
        } catch ex {
            set k.error = ex.DisplayString()
        }
        do out.%Push(k)
    }
    quit out
}

/// One number from an MDX query.
ClassMethod Mdx(mdx As %String, Output value As %Numeric) As %Status
{
    set value = 0, result = ##class(%DeepSee.ResultSet).%ExecuteDirect(mdx, , .sc)
    quit:$$$ISERR(sc) sc
    set value = +result.%GetOrdinalValue(1)
    quit $$$OK
}

/// The weather pipeline in the SCO production: hosts, running state, messages and errors.
ClassMethod Pipeline() As %DynamicObject
{
    set p = {"production": (##class(BasketOdds.Setup.Production).#PRODUCTION),
        "service": "BasketOdds.DI.BS.WeatherFileService", "process": "BasketOdds.DI.BP.WeatherProcess",
        "transform": "BasketOdds.DI.DTL.WeatherTransformation", "messages": 0, "errors": 0, "lastMessageAt": ""}
    try {
        do p.%Set("running", ##class(Ens.Director).IsProductionRunning(), "boolean")
        set rs = ##class(BasketOdds.API.SQL).Run("SELECT COUNT(*) AS n, MAX(TimeCreated) AS lastAt, SUM(CASE WHEN IsError = 1 THEN 1 ELSE 0 END) AS errs "
            _ "FROM Ens.MessageHeader WHERE SourceConfigName = ? OR TargetConfigName = ?", p.process, p.process)
        if rs.%Next() {
            set p.messages = +rs.n, p.errors = +rs.errs, p.lastMessageAt = $piece(rs.lastAt, ".")
        }
    } catch ex {
        set p.problem = ex.DisplayString()
    }
    quit p
}

}
