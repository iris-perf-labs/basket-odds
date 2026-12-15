/// One fact, one number. The other checks compare each number with the tables; this one compares
/// the numbers with each other: the same thing said by two answers, two screens or two sentences
/// must be the same number, or the install fails.
/// Negative test: one number is changed in a copy of the answers, and the check must see it.
Class BasketOdds.Setup.AgreeCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK
    try {
        set all = ..Answers(), errors = ..Differences(all, .facts)
        // Negative test: one delivery holds up one basket more in the suggestion than in SCO's options.
        if all.actions.suggestions.expedite.%Size() {
            set wrong = {}.%FromJSON(all.%ToJSON()), x = wrong.actions.suggestions.expedite.%Get(0), x.lateBaskets = x.lateBaskets + 1
            set:..Differences(wrong)="" errors = errors _ $listbuild("negative test: a number that differs was not caught")
        }
        if errors '= "" { $$$ThrowStatus($$$ERROR($$$GeneralError, "The app contradicts itself: " _ $listtostring(errors, "; "))) }
        write "Agree check: ", facts, " facts told in more than one place, the same number everywhere; a changed one is caught", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// What the screens read.
ClassMethod Answers() As %DynamicObject
{
    quit {
        "board": (##class(%DynamicObject).%FromJSON(##class(BasketOdds.API.Board).Report())),
        "actions": (##class(BasketOdds.API.Actions).List()),
        "buy": (##class(BasketOdds.API.Buy).Report("")),
        "shelf": (##class(BasketOdds.API.Shelf).Report()),
        "health": (##class(BasketOdds.API.Health).Report())
    }
}

ClassMethod Differences(a As %DynamicObject, Output facts As %Integer) As %List
{
    set err = "", facts = 0, b = a.board, asOf = $zdate(##class(BasketOdds.Config).AsOf(), 3)
    set shipDay = $zdate(##class(BasketOdds.SCO.AnalysisContext).ShipDay(##class(BasketOdds.Config).AsOf()), 3)

    // Store orders: the baskets still to ship, per order and behind the open revenue.
    set (baskets, late) = 0, it = b.orders.%GetIterator()
    while it.%GetNext(, .o) { set baskets = baskets + o.baskets, late = late + o.late }
    set (units, open) = 0, it = b.revenue.%GetIterator()
    while it.%GetNext(, .o) { set units = units + o.openUnits, open = open + o.open }
    set basket = $select(units: $fnumber(open / units, "", 2), 1: 0)
    do ..Same("value of an average basket still to ship: screens, SCO options", basket, ##class(BasketOdds.SCO.AnalysisContext).BasketValue(), .err, .facts)
    do ..Same("baskets still to ship: orders, open revenue", baskets, units, .err, .facts)
    do ..Same("orders already late: list, summary", late, b.summary.alreadyLate, .err, .facts)
    do ..Same("open orders: list, summary", b.orders.%Size(), b.summary.openOrders, .err, .facts)

    // Deliveries on the road: the list, the suppliers, and the purchase lines they carry.
    set trucks = 0, it = b.suppliers.%GetIterator()
    while it.%GetNext(, .o) { set trucks = trucks + o.inTransit }
    do ..Same("deliveries on the road: list, suppliers", b.inbound.%Size(), trucks, .err, .facts)
    kill line
    set (carried, pastEta) = 0, it = b.inbound.%GetIterator()
    while it.%GetNext(, .o) {
        set:(o.eta'="")&&($zdateh(o.eta, 3)<$zdateh(asOf, 3)) pastEta = pastEta + 1
        set lt = o.lines.%GetIterator()
        while lt.%GetNext(, .l) { set:'$data(line(l.line)) carried = carried + 1, line(l.line) = "" }
    }
    set onTruck = 0, it = b.openPurchases.%GetIterator()
    while it.%GetNext(, .o) { set:o.shippedUnits>0 onTruck = onTruck + 1 }
    do ..Same("purchase lines on a truck: purchases, deliveries", onTruck, carried, .err, .facts)
    do ..Same("deliveries past their ETA: list, data health", pastEta, ..Breaking(a.health, "Shipments in transit past their ETA"), .err, .facts)
    do ..Same("purchase lines received and still open: none is on a truck", ..Breaking(a.health, "Lines of open purchase orders already received") + onTruck, carried, .err, .facts)

    // Expired stock: the lots, the write-off list, the data health.
    set expired = 0, it = b.lots.%GetIterator()
    while it.%GetNext(, .o) { set:(o.expires'="")&&($zdateh($extract(o.expires, 1, 10), 3)<$zdateh(asOf, 3)) expired = expired + 1 }
    do ..Same("expired lots: stock, write-off", expired, a.shelf.discardNow.%Size(), .err, .facts)
    do ..Same("expired lots: stock, data health", expired, ..Breaking(a.health, "Lots past their expiration date"), .err, .facts)

    // A humid spell: the list of lots, the count, the text of what to do, the SCO issue and its options.
    set it = b.spells.%GetIterator()
    while it.%GetNext(, .o) {
        set (n, u) = 0, lt = o.exposedLots.%GetIterator()
        while lt.%GetNext(, .l) { if $zdateh($extract(l.expires, 1, 10), 3) > $zdateh(shipDay, 3) { set n = n + 1, u = u + l.units } }
        do ..Same(o.uid _ " lots: list, spell", n, o.lots, .err, .facts)
        do ..Same(o.uid _ " units: list, spell", u, o.units, .err, .facts)
        do:$match(o.action, "(Move|Check) .*") ..Same(o.uid _ " lots: list, what to do", n, +$piece(o.action, " ", 2), .err, .facts)
        set text = ..IssueText(o.uid)
        do ..Same(o.uid _ " lots: list, SCO issue", n, +$piece($piece(text, "), ", 2), " ", 1), .err, .facts)
        set offer = b.offers.%Get(o.uid)
        if $isobject(offer) && offer.options.%Size() { do ..Same(o.uid _ " lots: list, SCO option to do nothing", n, +offer.options.%Get(0).description, .err, .facts) }
    }

    // A part store orders wait for: the pick list, the SCO issue and its option to do nothing.
    kill waits, missing, held
    set it = b.wave.orders.%GetIterator()
    while it.%GetNext(, .o) {
        set st = o.short.%GetIterator()
        while st.%GetNext(, .l) {
            set waits(l.item) = $get(waits(l.item)) + 1, missing(l.item) = $get(missing(l.item)) + l.units, held(l.item) = $get(held(l.item)) + o.baskets
        }
    }
    set item = ""
    for {
        set item = $order(waits(item))
        quit:item=""
        set uid = ##class(BasketOdds.Engine.Shortage).#PREFIX _ item _ "-" _ $translate(shipDay, "-"), text = ..IssueText(uid)
        continue:text=""
        do ..Same(uid _ " orders: pick list, SCO issue", waits(item), +text, .err, .facts)
        do ..Same(uid _ " units: pick list, SCO issue", missing(item), +$translate($piece(text, "wait for ", 2), ","), .err, .facts)
        set offer = b.offers.%Get(uid)
        continue:'$isobject(offer)||(offer.options.%Size()<2)
        do ..Same(uid _ " orders: pick list, option to do nothing", waits(item), +offer.options.%Get(0).description, .err, .facts)
        do ..Same(uid _ " baskets: pick list, option to do nothing", held(item), offer.options.%Get(0).basketsWaiting, .err, .facts)
        // Calling or doing nothing, the same deliveries come: the average late cannot differ, nor pass the baskets that wait.
        do:offer.options.%Get(1).name="Call the supplier first" ..Same(uid _ " late on average: doing nothing, calling", offer.options.%Get(0).basketsLate, offer.options.%Get(1).basketsLate, .err, .facts)
        do ..Same(uid _ " late on average: at most the baskets that wait", 1, offer.options.%Get(0).basketsLate <= held(item), .err, .facts)
    }

    // A late delivery: the ask on Today, and the options SCO weighs for it.
    set it = a.actions.suggestions.expedite.%GetIterator()
    while it.%GetNext(, .o) {
        set late = $fnumber(o.lateBaskets, "", 0), gain = $select(o.gainBaskets < 1: 0, 1: $fnumber(o.gainBaskets, "", 0)), uid = ##class(BasketOdds.Engine.LateShipments).#PREFIX _ o.ref
        set text = ..IssueText(uid)
        do:text'="" ..Same(uid _ " baskets: ask, SCO issue", late, +$translate($piece(text, "holds up ", 2), ","), .err, .facts)
        set offer = b.offers.%Get(uid)
        // Chosen already, or SCO still at it: there are no options to compare.
        continue:'$isobject(offer)||(offer.options.%Size()<2)
        do ..Same(uid _ " late baskets: ask, option to do nothing", late, offer.options.%Get(0).basketsLate, .err, .facts)
        do ..Same(uid _ " late baskets: ask, text of doing nothing", late, +offer.options.%Get(0).description, .err, .facts)
        do ..Same(uid _ " late baskets on its day: ask, option to hold the date", late - gain, offer.options.%Get(1).basketsLate, .err, .facts)
        do ..Same(uid _ " cost of doing nothing: baskets x average basket, SCO option", late * basket, offer.options.%Get(0).cost, .err, .facts)
        do:gain ..Same(uid _ " baskets gained: ask, text of holding the date", gain, +$piece(offer.options.%Get(1).description, ": +", 2), .err, .facts)
    }

    // The purchases: the plan, the suggestions, the season told on Today.
    do ..Same("purchases suggested: plan, actions", a.buy.buy.%Size(), a.actions.suggestions.buy.%Size(), .err, .facts)
    do ..Same("baskets on time as things are: plan, Today", a.buy.check.now.basketsOnTime, b.summary.buyCheck.now.basketsOnTime, .err, .facts)
    do ..Same("baskets on time with the purchases: plan, Today", a.buy.check.withBuys.basketsOnTime, b.summary.buyCheck.withBuys.basketsOnTime, .err, .facts)
    set value = 0, it = a.buy.buy.%GetIterator()
    while it.%GetNext(, .o) {
        set value = value + o.value
        do ..Same("purchase of " _ o.item _ " from " _ o.supplier _ " offers itself as the alternative", +(("; " _ o.alsoInTime) [ ("; " _ o.supplier _ " by ")), 0, .err, .facts)
    }
    do ..Same("cost of the purchases: lines, plan", +$fnumber(value, "", 2), +a.buy.check.buyValue, .err, .facts)
    quit err
}

ClassMethod Same(what As %String, one, other, ByRef err As %List, ByRef facts As %Integer)
{
    set facts = facts + 1
    set:(+one)'=(+other) err = err _ $listbuild(what _ ": " _ one _ " and " _ other)
}

ClassMethod IssueText(uid As %String) As %String
{
    set text = ""
    &sql(SELECT description INTO :text FROM SC_Data.Issue WHERE uid = :uid)
    quit text
}

/// Rows that break a data health rule, by the start of its text.
ClassMethod Breaking(health As %DynamicObject, rule As %String) As %Integer
{
    set n = "", it = health.tables.%GetIterator()
    while it.%GetNext(, .t) {
        set rt = t.rules.%GetIterator()
        while rt.%GetNext(, .r) { set:$extract(r.rule, 1, $length(rule))=rule n = r.breaking }
    }
    quit n
}

}
