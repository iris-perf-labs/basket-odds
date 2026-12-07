/// Functions used by the Basket Odds cubes. They compare calendar days and use
/// the business date from BasketOdds.Config, never the real clock.
Class BasketOdds.Cube.Fn
{

/// How a supply shipment arrived compared with a target date:
///   OnTime    delivered on or before the target day
///   Late      delivered after the target day
///   Overdue   not delivered yet and the target day has passed
///   InTransit not delivered yet and the target day has not passed
///   NoTarget  the shipment has no target date
/// A delivery dated after the business date counts as not delivered yet.
ClassMethod Arrival(target As %String, actual As %String) As %String
{
    set asOf = ##class(BasketOdds.Config).AsOf()
    set targetDay = ..Day(target)
    set actualDay = ..Day(actual)
    if targetDay = "" {
        quit "NoTarget"
    }
    if (actualDay '= "") && (actualDay <= asOf) {
        quit $select(actualDay <= targetDay: "OnTime", 1: "Late")
    }
    quit $select(targetDay < asOf: "Overdue", 1: "InTransit")
}

/// Delivered or Open, as of the business date.
ClassMethod Delivery(actual As %String) As %String
{
    set actualDay = ..Day(actual)
    quit $select((actualDay '= "") && (actualDay <= ##class(BasketOdds.Config).AsOf()): "Delivered", 1: "Open")
}

/// Days between the target day and the delivery day (negative = early).
/// Empty for shipments not delivered as of the business date.
ClassMethod DaysLate(target As %String, actual As %String) As %Integer
{
    set targetDay = ..Day(target)
    set actualDay = ..Day(actual)
    if (targetDay = "") || (actualDay = "") || (actualDay > ##class(BasketOdds.Config).AsOf()) {
        quit ""
    }
    quit actualDay - targetDay
}

/// Calendar day of a timestamp ("YYYY-MM-DD hh:mm:ss"), or empty.
ClassMethod Day(timestamp As %String) As %Date
{
    quit:timestamp="" ""
    quit $zdateh($piece(timestamp, " "), 3, , , , , , , "")
}

}
