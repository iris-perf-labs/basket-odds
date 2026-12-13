/// Checks that the day's simulation, not only the backtest, draws each shipment
/// on the road from its supplier's travel times (src/python/basketodds/travel.py):
///   1. every shipment on the road carries its travel times;
///   2. an ETA given on a call, and one moved by the storm scenario, count instead.
/// The second part writes inside a transaction that is always rolled back.
Class BasketOdds.Setup.TravelCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK, level = $tlevel
    try {
        set all = ..OnTheRoad(), errors = ""
        if 'all.shipments {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Travel check: no shipment on the road"))
        }
        set:all.usualTrip.%Size()'=all.shipments errors = errors _ $listbuild(all.usualTrip.%Size() _ " of " _ all.shipments _ " shipments use the travel times")
        set called = all.usualTrip.%Get(0), stormed = all.usualTrip.%Get(1)
        if (called = "") || (stormed = "") {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Travel check: " _ $listtostring(errors, "; ")))
        }
        tstart
        set day = ##class(BasketOdds.Config).AsOf()
        &sql(INSERT INTO BasketOdds_Data.Action (uid, kind, status, ref, arriveBy) VALUES ('TRAVEL-CHECK', 'chase', 'done', :called, :day))
        if SQLCODE {
            $$$ThrowStatus($$$ERROR($$$SQLError, SQLCODE, $get(%msg)))
        }
        set ^BasketOdds.Scenario("eta", stormed) = "2026-12-14 09:00:00"
        set news = ..OnTheRoad().usualTrip.%ToJSON()
        trollback 1
        set:news[called errors = errors _ $listbuild("the ETA given on a call is ignored")
        set:news[stormed errors = errors _ $listbuild("the ETA moved by the storm is ignored")
        if errors '= "" {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Travel check: " _ $listtostring(errors, "; ")))
        }
        write "Travel check: ", all.shipments, " shipments on the road drawn from their supplier's travel times; an ETA from a call or the storm counts instead", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    if $tlevel > level {
        trollback $tlevel - level
    }
    quit sc
}

/// Shipments on the road, and the uids of the ones drawn from the travel times.
ClassMethod OnTheRoad() As %DynamicObject
{
    quit ##class(%DynamicObject).%FromJSON(..Engine(##class(BasketOdds.Humidity.Model).PythonPath(),
        ##class(BasketOdds.Config).AsOf(), ##class(BasketOdds.Config).Horizon()))
}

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

    road = [i for i in build_snapshot(query, from_horolog(asOf), from_horolog(horizon))["inbound"] if i["kind"] == "transit"]
    return json.dumps({"shipments": len({i["ref"] for i in road}),
                       "usualTrip": sorted({i["ref"] for i in road if i.get("pool")})})
}

}
