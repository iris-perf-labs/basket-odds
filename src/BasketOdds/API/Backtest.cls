/// Newest delivery backtest: how often the chances the engine gives came true.
Class BasketOdds.API.Backtest
{

ClassMethod Report() As %DynamicObject
{
    set id = ##class(BasketOdds.Engine.Backtest).Latest()
    if id = "" {
        throw ##class(BasketOdds.API.Error).New(404, "No backtest yet: run BasketOdds.Engine.Backtest")
    }
    set bt = ##class(BasketOdds.Data.Backtest).%OpenId(id)
    quit {
        "asOf": ($zdate(bt.asOf, 3)),
        "question": "Will this shipment, still on its way, arrive on or before its ETA?",
        "method": ("Rolling origin: every day from " _ $zdate(bt.firstCutoff, 3) _ " to the day before " _ $zdate(bt.asOf, 3)
            _ ", the engine only knew the deliveries that had arrived by then, gave each shipment in transit its chance"
            _ " with the same code as the simulation, and the real arrival said yes or no."),
        "questions": (bt.points),
        "shipments": (bt.shipments),
        "cutoffs": (bt.cutoffs),
        "cameTrue": (+bt.cameTrue),
        "brier": (+bt.brier),
        "brierPlainShare": (+bt.brierBase),
        "brierSupplierShare": (+bt.brierSupplier),
        "brierHindsight": (+bt.brierHindsight),
        "skill": (+bt.skill),
        "meaning": ("Brier is the mean of (chance - outcome) squared: 0 is perfect. Giving everyone the plain share of"
            _ " on-time deliveries scores " _ $fnumber(bt.brierBase, "", 4) _ "; the engine scores " _ $fnumber(bt.brier, "", 4) _ ", "
            _ $fnumber(bt.skill * 100, "", 0) _ "% better. Giving each supplier its own share scores "
            _ $fnumber(bt.brierSupplier, "", 4) _ ", and the best single number, known only afterwards, " _ $fnumber(bt.brierHindsight, "", 4)
            _ ". In each band below, a calibrated forecast has the mean chance close to the share that came true."
            _ " A shipment is asked again every day it travels, so the questions are not independent."),
        "bands": (##class(%DynamicArray).%FromJSON(bt.bands)),
        "nextWorkingDay": (..NextWorkingDay(bt.nextWorkingDay))
    }
}

/// The question the app's first sentence answers, with the overdue trucks in it.
ClassMethod NextWorkingDay(json As %String) As %DynamicObject
{
    set n = ##class(%DynamicObject).%FromJSON(json)
    set n.question = "Will it be here within " _ n.days _ " days (from the data's day to the next working day)? Asked for every truck on the road, the ones past their ETA too."
    set n.groups = {
        "every": "Every truck on the road.",
        "overdue": "The ones already past their ETA that morning.",
        "sure": "The ones given a chance of 90% or more.",
        "anyOfPart": "Per part and morning: at least one of the deliveries that carry the part."
    }
    quit n
}

}
