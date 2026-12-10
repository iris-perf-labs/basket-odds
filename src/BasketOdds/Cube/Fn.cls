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

/// The name a cube member shows in SCO dashboards and KPIs (the code stays in the data).
ClassMethod Label(value As %String) As %String
{
    quit $case(value, "DueThisWeek": "Due this week", "NoDate": "No date", "Under21Days": "21 days or less",
        "StoreReady": "Store ready", "DOCK": "Dock", "PERIM": "Perimeter", "CORE": "Core", : value)
}

/// Shelf life of a lot on the business date: Expired, Under21Days (cannot
/// ship to a store, the store needs 21 days) or StoreReady. NoDate when the
/// lot has no expiration date.
ClassMethod Shelf(expiration As %String) As %String
{
    set day = ..Day(expiration)
    quit:day="" "NoDate"
    set asOf = ##class(BasketOdds.Config).AsOf()
    quit $select(day < asOf: "Expired", day <= (asOf + 21): "Under21Days", 1: "StoreReady")
}

/// Where a store order stands on the business date, same rule as the odds run:
/// an order is open while its status is Open or PartialShip and some line still
/// has baskets left to ship.
///   Shipped      nothing left to ship (or the order is closed)
///   Late         open and the committed ship day has passed
///   DueThisWeek  open and due within 7 days of the business date
///   Later        open and due after that
///   NoDate       open without a committed ship date
ClassMethod OrderTiming(uid As %String, status As %String, committed As %String) As %String
{
    quit:'..IsOpen(uid, status) "Shipped"
    set day = ..Day(committed)
    quit:day="" "NoDate"
    set asOf = ##class(BasketOdds.Config).AsOf()
    quit $select(day < asOf: "Late", day <= (asOf + 7): "DueThisWeek", 1: "Later")
}

/// Baskets still to ship on an open order, 0 for a shipped or closed one.
ClassMethod OpenBaskets(uid As %String, status As %String) As %Integer
{
    quit:'..IsOpen(uid, status) 0
    quit ..OpenUnits(uid)
}

ClassMethod IsOpen(uid As %String, status As %String) As %Boolean
{
    set status = $zconvert(status, "U")
    quit:(status'="OPEN")&&(status'="PARTIALSHIP") 0
    quit ..OpenUnits(uid) > 0
}

/// Units ordered minus units shipped, summed over the lines that still have
/// something left (a line shipped in excess does not cancel another line).
ClassMethod OpenUnits(uid As %String) As %Integer
{
    set left = 0
    &sql(DECLARE lines CURSOR FOR
         SELECT l.quantity - ISNULL((SELECT SUM(s.quantityShipped) FROM SC_Data.SalesShipmentLine s
                WHERE s.salesOrderLineId = l.uid), 0)
         INTO :rest FROM SC_Data.SalesOrderLine l WHERE l.salesOrderId = :uid)
    &sql(OPEN lines)
    for {
        &sql(FETCH lines)
        quit:SQLCODE'=0
        set:rest>0 left = left + rest
    }
    &sql(CLOSE lines)
    quit left
}

/// Calendar day of a timestamp ("YYYY-MM-DD hh:mm:ss"), or empty.
ClassMethod Day(timestamp As %String) As %Date
{
    quit:timestamp="" ""
    quit $zdateh($piece(timestamp, " "), 3, , , , , , , "")
}

}
