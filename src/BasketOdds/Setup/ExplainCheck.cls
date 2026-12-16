/// Every number the API answers has a "?": its field name is in the glossary
/// (GET /explain). Walks the answers of the read routes, collects the name of
/// every numeric field, and reports the ones without an explanation. Also the
/// other way: a glossary entry that no answer uses is a stale one.
/// Negative test: with one entry taken out of the glossary, the check must
/// report that field.
Class BasketOdds.Setup.ExplainCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK
    try {
        // The options of the shortage issue are in the answers only while SCO waits for a choice; a
        // check before this one may have closed and reopened it, and SCO takes about a minute to offer
        // them again.
        for i = 1:1:60 {
            set w = {}.%FromJSON(##class(BasketOdds.SCO.Choice).Offers()), ready = 0, it = w.%GetIterator()
            while it.%GetNext(.k, .o) { set:(k [ "BO-WAIT-")&&o.waiting&&$isobject(o.options)&&o.options.%Size() ready = 1 }
            quit:ready
            hang 3
        }
        do ..Fields(.fields)
        set glossary = ##class(BasketOdds.API.Explain).Glossary()
        set errors = ..Problems(.fields, glossary)
        // Negative test: drop one entry.
        set first = $order(fields(""))
        set partial = ##class(%DynamicObject).%FromJSON(glossary.%ToJSON())
        do partial.%Remove(first)
        set bad = ..Problems(.fields, partial)
        if $listfind(bad, first _ " has no explanation") = 0 {
            set errors = errors _ $listbuild("negative test: removing " _ first _ " was not reported")
        }
        if errors '= "" {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Explain check: " _ $listtostring(errors, "; ")))
        }
        set n = 0, k = ""
        for {
            set k = $order(fields(k))
            quit:k=""
            set n = n + 1
        }
        write "Explain check: ", n, " numeric fields in the API answers, each with an explanation; negative test caught ", first, !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

ClassMethod Problems(ByRef fields, glossary As %DynamicObject) As %List
{
    set errors = "", k = ""
    for {
        set k = $order(fields(k), 1, where)
        quit:k=""
        set:'glossary.%IsDefined(k) errors = errors _ $listbuild(k _ " has no explanation")
    }
    set iter = glossary.%GetIterator()
    while iter.%GetNext(.k, .entry) {
        set:'$data(fields(k)) errors = errors _ $listbuild(k _ " is explained but no answer has it")
        if ($zstrip(entry.meaning, "<>W") = "") || ($zstrip(entry.how, "<>W") = "") {
            set errors = errors _ $listbuild(k _ " has an empty explanation")
        }
    }
    quit errors
}

/// fields(name) = first route where it was seen.
ClassMethod Fields(Output fields)
{
    kill fields
    set run = ##class(BasketOdds.Engine.Odds).LatestRun()
    &sql(SELECT TOP 1 partId, supplierId INTO :part, :sup FROM BasketOdds_Data.BuyLine WHERE oddsRun = :run AND supplierId IS NOT NULL)
    &sql(SELECT TOP 1 uid INTO :action FROM BasketOdds_Data.Action)
    set:SQLCODE'=0 action = ""
    set answers("status") = ##class(BasketOdds.API.Session).Status()
    set answers("me") = ##class(BasketOdds.API.Session).Me()
    set answers("shelf") = ##class(BasketOdds.API.Shelf).Report()
    set answers("stock") = ##class(BasketOdds.API.Stock).Report()
    set answers("buy") = ##class(BasketOdds.API.Buy).Report(part)
    set answers("buy/preview") = ##class(BasketOdds.Engine.Purchase).Preview(part, sup, 100, "")
    set answers("backtest") = ##class(BasketOdds.API.Backtest).Report()
    set answers("health") = ##class(BasketOdds.API.Health).Report()
    set answers("dashboard") = ##class(BasketOdds.API.Dashboard).Report()
    set answers("actions") = ##class(BasketOdds.API.Actions).List()
    set:action'="" answers("actions/uid") = ##class(BasketOdds.API.Actions).One(action)
    // A promised order, written and rolled back, so its answer counts on a fresh install too.
    tstart
    try {
        set uid = ##class(BasketOdds.Engine.Promises).Create({"customer": "CUST001", "product": "PROD001", "baskets": 1,
            "by": ($zdate(##class(BasketOdds.Config).AsOf() + 7, 3))}).uid
        set answers("orders") = ##class(BasketOdds.API.Promises).List()
        set answers("orders/uid") = ##class(BasketOdds.API.Promises).One(uid)
    } catch ex {
        trollback 1
        throw ex
    }
    trollback 1
    // A promise that needs purchases: its answer carries them.
    set by = ##class(BasketOdds.Config).AsOf() + 12, need = ##class(BasketOdds.Setup.PromisesCheck).NeedsPurchase($zdate(by, 3))
    if need = "" { $$$ThrowStatus($$$ERROR($$$GeneralError, "No PROD003 order needs purchases: the purchase fields cannot be checked")) }
    set answers("promise") = ##class(BasketOdds.API.Promises).Check("CUST001", "PROD003", need, $zdate(by, 3))
    // An accepted order a promise would hurt: none in the contest data, the row shape counts anyway.
    set answers("promise/harmed") = [{"baskets": 0, "chanceBefore": 0, "chanceAfter": 0}]
    set answers("goal") = ##class(BasketOdds.API.Goal).Report("PROD001", 100, ##class(BasketOdds.Config).AsOf() + 7)
    set answers("lots/next") = ##class(BasketOdds.API.Lots).Next(part)
    // PART004 always has lots that can ship (the example of the contest Q&A), so the pick rows show.
    set answers("lots/next/qty") = ##class(BasketOdds.API.Lots).Next("PART004", , , , 100000)
    set answers("board") = ##class(%DynamicObject).%FromJSON(##class(BasketOdds.API.Board).Report())
    set answers("reach") = ##class(%DynamicObject).%FromJSON(##class(BasketOdds.Engine.Reach).Latest())
    // A what-if that cannot be met without buying: its answer carries the purchase plan.
    set answers("goal/purchase") = ##class(BasketOdds.API.Goal).Report("PROD003", need, by)
    // /status lists sensors only while a scenario with sensors is on; the row shape counts anyway.
    set answers("status/sensors") = [(##class(BasketOdds.Setup.Scenario).SensorRow("ZONE", 0, 0, 0, 0))]
    set route = ""
    for {
        set route = $order(answers(route), 1, answer)
        quit:route=""
        do ..Walk(answer, route, .fields)
    }
}

ClassMethod Walk(node, route As %String, ByRef fields)
{
    set iter = node.%GetIterator()
    while iter.%GetNext(.key, .value) {
        set type = node.%GetTypeOf(key)
        if (type = "object") || (type = "array") {
            do ..Walk(value, route, .fields)
        } elseif (type = "number") && '$isvalidnum(key) {
            set:'$data(fields(key)) fields(key) = route
        }
    }
}

}
