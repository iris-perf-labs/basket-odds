/// Checks the stock coverage (GET /stock) two ways:
///   1. per part, on hand and on the way equal what the simulation engine reads
///      from SCO on its own (src/python/basketodds/source.py), so the screen and
///      the odds talk about the same units;
///   2. every part that still misses units by the horizon has a purchase in the
///      buy plan of the run, and no covered part has one.
/// Negative test: a shifted count must be reported.
Class BasketOdds.Setup.StockCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK
    try {
        set report = ##class(BasketOdds.API.Stock).Report()
        set engine = ##class(%DynamicObject).%FromJSON(..Engine(##class(BasketOdds.Humidity.Model).PythonPath(),
            ##class(BasketOdds.Config).AsOf(), ##class(BasketOdds.Config).Horizon()))
        set errors = ..Problems(report, engine, 0)
        set bad = ..Problems(report, engine, 1)
        set:bad="" errors = errors _ $listbuild("negative test: a shifted on-hand count was not reported")
        if errors '= "" {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Stock check: " _ $listtostring(errors, "; ")))
        }
        set s = report.summary
        write "Stock check: ", report.parts.%Size(), " parts (", s.short, " short within 7 days, ", s.watch, " before the horizon, ",
            s.covered, " covered), on hand and on the way equal the engine, buy plan matches; negative test caught ", $listlength(bad), !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// skew adds one unit to the first part's on-hand count (negative test).
ClassMethod Problems(report As %DynamicObject, engine As %DynamicObject, skew As %Boolean) As %List
{
    set errors = ""
    set runId = report.oddsRun
    for i = 0:1:report.parts.%Size() - 1 {
        set row = report.parts.%Get(i), part = row.item
        set e = engine.%Get(part)
        set onHand = row.onHand + $select(skew && (i = 0): 1, 1: 0)
        set wantHand = $select($isobject(e): e.onHand, 1: 0), wantWay = $select($isobject(e): e.inbound, 1: 0)
        set:onHand'=wantHand errors = errors _ $listbuild(part _ " on hand " _ onHand _ " engine " _ wantHand)
        set way = row.inTransit + row.onOrder + row.approvedHere
        set:way'=wantWay errors = errors _ $listbuild(part _ " on the way " _ way _ " engine " _ wantWay)
        set:(row.storeReady + row.under21Days + row.expired)'=row.onHand errors = errors _ $listbuild(part _ " shelf-life split does not add up")
        &sql(SELECT COUNT(*) INTO :buys FROM BasketOdds_Data.BuyLine WHERE oddsRun = :runId AND partId = :part)
        if (row.missingByHorizon90 > 0) && 'buys {
            set errors = errors _ $listbuild(part _ " misses " _ row.missingByHorizon90 _ " units but the buy plan has no purchase")
        }
        if (row.missingByHorizon90 = 0) && buys {
            set errors = errors _ $listbuild(part _ " is covered but the buy plan buys it")
        }
    }
    quit errors
}

/// Per part, units on hand and on the way as the simulation engine reads them.
ClassMethod Engine(pythonPath As %String, asOf As %Date, horizon As %Date) As %String [ Language = python ]
{
    import sys
    import json
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    from basketodds.source import build_snapshot
    from basketodds.store import from_horolog

    def query(sql, *params):
        return list(iris.sql.exec(sql, *params))

    snap = build_snapshot(query, from_horolog(asOf), from_horolog(horizon))
    out = {}
    for part, _, qty in snap["lots"]:
        out.setdefault(part, {"onHand": 0, "inbound": 0})["onHand"] += qty
    for item in snap["inbound"]:
        out.setdefault(item["part"], {"onHand": 0, "inbound": 0})["inbound"] += item["qty"]
    return json.dumps(out)
}

}
