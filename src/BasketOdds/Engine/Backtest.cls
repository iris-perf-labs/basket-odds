/// Runs the delivery backtest and keeps the result (BasketOdds.Data.Backtest).
Class BasketOdds.Engine.Backtest
{

ClassMethod Run(Output id As %Integer) As %Status
{
    set sc = $$$OK, id = ""
    try {
        set asOf = ##class(BasketOdds.Config).AsOf()
        set json = ..Compute(##class(BasketOdds.Humidity.Model).PythonPath(), asOf)
        set r = ##class(%DynamicObject).%FromJSON(json)
        if 'r.points {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Backtest: no deliveries to learn from"))
        }
        set bt = ##class(BasketOdds.Data.Backtest).%New()
        set bt.asOf = asOf, bt.ranAt = $zdatetime($horolog, 3)
        set bt.firstCutoff = r.firstCutoff
        for name = "points", "shipments", "cutoffs", "cameTrue", "brier", "brierBase", "brierSupplier", "brierHindsight", "skill" {
            set $property(bt, name) = r.%Get(name)
        }
        set bt.bands = r.bands.%ToJSON()
        set bt.nextWorkingDay = r.nextWorkingDay.%ToJSON()
        set r.heldOut.learnedOn = $zdate(r.heldOut.learnedOn, 3), r.heldOut.firstMorning = $zdate(r.heldOut.firstMorning, 3)
        set bt.heldOut = r.heldOut.%ToJSON()
        $$$ThrowOnError(bt.%Save())
        set id = bt.%Id()
        write "Backtest: ", r.points, " questions on ", r.shipments, " shipments over ", r.cutoffs, " cutoffs; Brier ",
            r.brier, " vs ", r.brierBase, " for the plain on-time share (skill ", r.skill, ")", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

ClassMethod Latest() As %Integer
{
    &sql(SELECT MAX(ID) INTO :id FROM BasketOdds_Data.Backtest)
    quit $select(SQLCODE = 0: id, 1: "")
}

ClassMethod Compute(pythonPath As %String, asOf As %Date) As %String [ Language = python ]
{
    import sys
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    from basketodds.backtest import run_json
    from basketodds.store import from_horolog

    def query(sql, *params):
        return list(iris.sql.exec(sql, *params))

    return run_json(query, from_horolog(asOf))
}

}
