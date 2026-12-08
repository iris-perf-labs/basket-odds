/// The goal simulator's table, written at every odds run so the screen answers at once
/// (src/python/basketodds/reach.py). The same futures as a goal check: accepted store
/// orders first, the demand plan left out.
Class BasketOdds.Engine.Reach
{

/// Futures per table: enough for the 10% quantile the simulator reads, quick to write.
Parameter RUNS = 200;

ClassMethod Store(runId As %Integer) As %Status
{
    set sc = $$$OK
    try {
        set run = ##class(BasketOdds.Data.OddsRun).%OpenId(runId, , .sc)
        $$$ThrowOnError(sc)
        set t0 = $zhorolog
        set json = ..Compute(##class(BasketOdds.Humidity.Model).PythonPath(), run.asOf, run.horizon, ..#RUNS, run.seed)
        set row = $select(##class(BasketOdds.Data.Reach).RunExists(runId, .id): ##class(BasketOdds.Data.Reach).%OpenId(id), 1: ##class(BasketOdds.Data.Reach).%New())
        set row.oddsRun = runId, row.runs = ..#RUNS, row.seconds = $zhorolog - t0
        do row.body.Clear()
        $$$ThrowOnError(row.body.Write(json))
        $$$ThrowOnError(row.%Save())
        set table = ##class(%DynamicObject).%FromJSON(json)
        write "Goal simulator table: ", table.products.%Size(), " baskets x ", table.days.%Size(), " days, ",
            ..#RUNS, " futures, ", $fnumber(row.seconds, "", 1), " s", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// The table of the newest run that has one; throws 503 if none yet.
ClassMethod Latest() As %Stream.GlobalCharacter
{
    &sql(SELECT TOP 1 ID INTO :id FROM BasketOdds_Data.Reach ORDER BY oddsRun DESC)
    if SQLCODE '= 0 {
        throw ##class(BasketOdds.API.Error).New(503, "The goal simulator table is not ready yet: it is written by the next odds run.")
    }
    quit ##class(BasketOdds.Data.Reach).%OpenId(id).body
}

ClassMethod Compute(pythonPath As %String, asOf As %Date, horizon As %Date, runs As %Integer, seed As %Integer) As %String [ Language = python ]
{
    import sys
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    from basketodds.reach import reach_json
    from basketodds.store import from_horolog

    def query(sql, *params):
        return list(iris.sql.exec(sql, *params))

    return reach_json(query, from_horolog(asOf), from_horolog(horizon), runs=runs, seed=seed)
}

}
