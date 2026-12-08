/// A purchase the planner shapes: a suggested one with another quantity,
/// supplier or order day, or one the buy plan did not suggest. Preview measures
/// it in the simulation before anything is saved (src/python/basketodds/whatif.py).
Class BasketOdds.Engine.Purchase
{

Parameter MAXUNITS = 100000;

/// Checks the input; throws 400 or 404. Returns the order day ($horolog),
/// the business date when orderBy is empty.
ClassMethod Validate(item As %String, supplier As %String, units As %String, orderBy As %String) As %Date
{
    if (item = "") || (supplier = "") {
        throw ##class(BasketOdds.API.Error).New(400, "item and supplier are required, for example ?item=PART008&supplier=SUP-0001&units=500")
    }
    if (units '? 1.6N) || (+units < 1) || (+units > ..#MAXUNITS) {
        throw ##class(BasketOdds.API.Error).New(400, "units must be a whole number from 1 to " _ ..#MAXUNITS)
    }
    set asOf = ##class(BasketOdds.Config).AsOf(), horizon = ##class(BasketOdds.Config).Horizon()
    if orderBy = "" {
        set day = asOf
    } else {
        set day = $zdateh(orderBy, 3, , , , , , , "")
        if day = "" {
            throw ##class(BasketOdds.API.Error).New(400, "orderBy must be a date as YYYY-MM-DD")
        }
        if (day < asOf) || (day > horizon) {
            throw ##class(BasketOdds.API.Error).New(400, "orderBy must be from " _ $zdate(asOf, 3) _ " to " _ $zdate(horizon, 3))
        }
    }
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.BOM WHERE itemId = :item)
    if 'n {
        throw ##class(BasketOdds.API.Error).New(404, "No recipe (BOM) uses " _ item _ ": only parts of a basket can be bought here")
    }
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.Supplier WHERE uid = :supplier)
    if 'n {
        throw ##class(BasketOdds.API.Error).New(404, "No supplier " _ supplier)
    }
    quit day
}

/// GET /buy/preview: the measured effect of the purchase on top of SCO and
/// the decisions already approved.
ClassMethod Preview(item As %String, supplier As %String, units As %String, orderBy As %String) As %DynamicObject
{
    set item = $zconvert($zstrip(item, "<>W"), "U"), supplier = $zstrip(supplier, "<>W")
    set day = ..Validate(item, supplier, units, $zstrip(orderBy, "<>W"))
    quit ..Measure(item, supplier, +units, day)
}

ClassMethod Measure(item As %String, supplier As %String, units As %Integer, day As %Date) As %DynamicObject
{
    set json = ..Compute(##class(BasketOdds.Humidity.Model).PythonPath(), ##class(BasketOdds.Config).AsOf(),
        ##class(BasketOdds.Config).Horizon(), item, supplier, units, day, ##class(BasketOdds.Config).Seed())
    set answer = ##class(%DynamicObject).%FromJSON(json)
    set answer.meaning = "Same simulation and futures as the odds run, with and without this purchase. Without = SCO plus the decisions already approved here. gain = with minus without; a negative expiredValue gain means less shelf-life loss."
    quit answer
}

ClassMethod Compute(pythonPath As %String, asOf As %Date, horizon As %Date, item As %String, supplier As %String, units As %Integer, day As %Date, seed As %Integer) As %String [ Language = python ]
{
    import sys
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    from basketodds.whatif import preview_json
    from basketodds.store import from_horolog

    def query(sql, *params):
        return list(iris.sql.exec(sql, *params))

    return preview_json(query, from_horolog(asOf), from_horolog(horizon), item, supplier, units, from_horolog(day), seed=seed)
}

}
