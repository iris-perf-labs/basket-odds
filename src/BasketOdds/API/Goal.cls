/// Goal simulator: "N baskets of product X by day D". The engine is
/// src/python/basketodds/goalplan.py; this class checks the input and calls it.
Class BasketOdds.API.Goal
{

Parameter MAXBASKETS = 20000;

/// quick: 100 futures and no earliest-day search, for the app's simulator, which reads the
/// floor and the earliest day from the stored table (GET /reach) and asks only for the purchase.
ClassMethod Plan(product As %String, baskets As %String, by As %String, quick As %String = "") As %DynamicObject
{
    set product = $zconvert($zstrip(product, "<>W"), "U")
    do ..Validate(product, baskets, by, .due)
    quit ..Report(product, +baskets, due, (quick = 1) || ($zconvert(quick, "L") = "true"))
}

/// Throws 400 or 404 on bad input; returns the due day.
ClassMethod Validate(product As %String, baskets As %String, by As %String, Output due As %Date)
{
    if product = "" {
        throw ##class(BasketOdds.API.Error).New(400, "product is required, for example ?product=PROD003&baskets=300&by=2026-12-23")
    }
    if (baskets '? 1.5N) || (+baskets < 1) || (+baskets > ..#MAXBASKETS) {
        throw ##class(BasketOdds.API.Error).New(400, "baskets must be a whole number from 1 to " _ ..#MAXBASKETS)
    }
    set asOf = ##class(BasketOdds.Config).AsOf()
    set horizon = ##class(BasketOdds.Config).Horizon()
    set due = $zdateh(by, 3, , , , , , , "")
    if due = "" {
        throw ##class(BasketOdds.API.Error).New(400, "by must be a date as YYYY-MM-DD")
    }
    if (due < asOf) || (due > horizon) {
        throw ##class(BasketOdds.API.Error).New(400, "by must be from " _ $zdate(asOf, 3) _ " to " _ $zdate(horizon, 3))
    }
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.BOM WHERE productId = :product)
    if 'n {
        throw ##class(BasketOdds.API.Error).New(404, "No recipe (BOM) for product " _ product)
    }
}

/// The goal simulator's answer for valid input.
ClassMethod Report(product As %String, baskets As %Integer, due As %Date, quick As %Boolean = 0) As %DynamicObject
{
    set json = ..Compute(##class(BasketOdds.Humidity.Model).PythonPath(), ##class(BasketOdds.Config).AsOf(),
        ##class(BasketOdds.Config).Horizon(), product, baskets, due, ##class(BasketOdds.Config).Seed(), quick)
    quit ##class(%DynamicObject).%FromJSON(json)
}

ClassMethod Compute(pythonPath As %String, asOf As %Date, horizon As %Date, product As %String, baskets As %Integer, due As %Date, seed As %Integer, quick As %Boolean = 0) As %String [ Language = python ]
{
    import sys
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    from basketodds.goalplan import report_json
    from basketodds.store import from_horolog

    def query(sql, *params):
        return list(iris.sql.exec(sql, *params))

    return report_json(query, from_horolog(asOf), from_horolog(horizon), product, baskets, from_horolog(due), seed=seed,
                       quick=bool(quick))
}

}
