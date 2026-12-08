/// Runs the odds engine (src/python/basketodds/odds.py) on the SCO data and
/// keeps the results by run: odds per accepted order, demand plan coverage per
/// product and week, supplier impact, and measured "ask the supplier" options.
Class BasketOdds.Engine.Odds
{

/// Runs the engine with the settings in BasketOdds.Config. Returns the new run id.
ClassMethod Run(Output runId As %Integer, rule As %String = "EDD") As %Status
{
    set sc = $$$OK
    set runId = ""
    try {
        // Decisions SCO already shows done stop counting as on the way.
        do ##class(BasketOdds.Engine.Actions).Reconcile()
        set run = ##class(BasketOdds.Data.OddsRun).%New()
        set run.asOf = ##class(BasketOdds.Config).AsOf()
        set run.horizon = ##class(BasketOdds.Config).Horizon()
        set run.runs = ##class(BasketOdds.Config).Runs()
        set run.optionRuns = ##class(BasketOdds.Config).OptionRuns()
        set run.seed = ##class(BasketOdds.Config).Seed()
        set run.allocationRule = rule
        set run.mrslDays = 21
        set run.startedAt = $zdatetime($horolog, 3)
        $$$ThrowOnError(run.%Save())
        set runId = run.%Id()

        set json = ..Compute(##class(BasketOdds.Humidity.Model).PythonPath(), runId, run.asOf, run.horizon,
            run.runs, run.optionRuns, run.seed, rule, run.mrslDays)
        set summary = ##class(%DynamicObject).%FromJSON(json)
        set names = $listbuild("openOrders", "alreadyLate", "ordersOnTimeMean", "ordersOnTimeP10", "ordersOnTimeP90",
            "planBaskets", "planOnTimeMean", "planLateMean", "planNeverMean", "seconds",
            "shelfExpiredValue", "shelfUnder21Value", "shelfProjectedValue", "buyCheck")
        set ptr = 0
        while $listnext(names, ptr, name) {
            set $property(run, name) = summary.%Get(name)
        }
        $$$ThrowOnError(run.%Save())
        write "Odds: run ", runId, ", ", summary.openOrders, " open orders (", summary.alreadyLate, " already late), ",
            summary.ordersOnTimeMean, " expected on time; demand plan ", summary.planOnTimeMean, " of ",
            summary.planBaskets, " baskets on time, ", summary.planNeverMean, " with no parts; ",
            summary.options, " supplier options; shelf life: $", $fnumber(summary.shelfExpiredValue, ",", 0),
            " expired, $", $fnumber(summary.shelfUnder21Value, ",", 0), " under 21 days, $",
            $fnumber(summary.shelfProjectedValue, ",", 0), " projected to expire unused by the horizon; ", summary.purchaseCuts, " purchase lines to review; buy plan: ",
            summary.buyLines, " purchases, ", summary.buyCuts, " lines to reduce; ", summary.seconds, " s", !
        $$$ThrowOnError(##class(BasketOdds.Engine.LateShipments).Raise(runId))
        $$$ThrowOnError(##class(BasketOdds.Engine.Reach).Store(runId))
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Id of the newest run, or "" if none.
ClassMethod LatestRun() As %Integer
{
    &sql(SELECT MAX(ID) INTO :id FROM BasketOdds_Data.OddsRun WHERE seconds IS NOT NULL)
    quit $select(SQLCODE = 0: id, 1: "")
}

ClassMethod Compute(pythonPath As %String, runId As %Integer, asOf As %Date, horizon As %Date, runs As %Integer, optionRuns As %Integer, seed As %Integer, rule As %String, mrslDays As %Integer) As %String [ Language = python ]
{
    import sys
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    from basketodds.store import run_and_store

    def execute(sql, *params):
        return iris.sql.exec(sql, *params)

    return run_and_store(execute, runId, asOf, horizon, runs, optionRuns, seed, rule=rule, mrsl_days=mrslDays)
}

}
