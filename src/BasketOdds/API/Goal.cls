/// Goal simulator: "N baskets of product X by day D". The engine is
/// src/python/basketodds/goalplan.py; this class checks the input and calls it.
Class BasketOdds.API.Goal
{

Parameter MAXBASKETS = 20000;

ClassMethod Plan(product As %String, baskets As %String, by As %String) As %DynamicObject
{
    set product = $zconvert($zstrip(product, "<>W"), "U")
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
    set json = ..Compute(##class(BasketOdds.Humidity.Model).PythonPath(), asOf, horizon, product, +baskets, due, ##class(BasketOdds.Config).Seed())
    quit ##class(%DynamicObject).%FromJSON(json)
}

ClassMethod Compute(pythonPath As %String, asOf As %Date, horizon As %Date, product As %String, baskets As %Integer, due As %Date, seed As %Integer) As %String [ Language = python ]
{
    import sys
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    from basketodds.goalplan import report_json
    from basketodds.store import from_horolog

    def query(sql, *params):
        return list(iris.sql.exec(sql, *params))

    return report_json(query, from_horolog(asOf), from_horolog(horizon), product, baskets, from_horolog(due), seed=seed)
}

}
