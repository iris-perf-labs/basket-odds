/// Promised store orders (see BasketOdds.Data.Promise). A promise is checked by
/// the simulation first (src/python/basketodds/promise.py): the new order's
/// chance, with and without the purchases it needs, and what it does to the
/// orders already accepted. Promising writes a real SCO sales order with the
/// same uid, so the stock it needs is taken by the same allocation rule as
/// every other store order, in every later run and every later promise.
Class BasketOdds.Engine.Promises
{

/// Below this chance of the parts being ready a promised order is at risk.
Parameter LEVEL = 0.9;

/// Marks our sales orders in SCO (SalesOrder.dataSource).
Parameter SOURCE = "BasketOdds";

/// Throws 400 or 404 on bad input; returns the due day and the customer's ship-to location.
ClassMethod Validate(customer As %String, product As %String, baskets As %String, by As %String, Output due As %Date, Output shipTo As %String)
{
    if customer = "" {
        throw ##class(BasketOdds.API.Error).New(400, "customer is required, for example CUST001")
    }
    do ##class(BasketOdds.API.Goal).Validate(product, baskets, by, .due)
    set shipTo = ""
    &sql(SELECT COALESCE(shipToLocationId, primaryLocationId) INTO :shipTo FROM SC_Data.Customer WHERE uid = :customer)
    if SQLCODE '= 0 {
        throw ##class(BasketOdds.API.Error).New(404, "No customer " _ customer)
    }
}

/// The check the app shows before "Promise this order".
ClassMethod Check(customer As %String, product As %String, baskets As %String, by As %String) As %DynamicObject
{
    set customer = $zconvert($zstrip(customer, "<>W"), "U"), product = $zconvert($zstrip(product, "<>W"), "U")
    do ..Validate(customer, product, baskets, by, .due)
    set json = ..Compute(##class(BasketOdds.Humidity.Model).PythonPath(), ##class(BasketOdds.Config).AsOf(),
        ##class(BasketOdds.Config).Horizon(), customer, product, +baskets, due, ##class(BasketOdds.Config).Seed())
    quit ##class(%DynamicObject).%FromJSON(json)
}

ClassMethod Compute(pythonPath As %String, asOf As %Date, horizon As %Date, customer As %String, product As %String, baskets As %Integer, due As %Date, seed As %Integer) As %String [ Language = python ]
{
    import sys
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    from basketodds.promise import promise_json
    from basketodds.store import from_horolog

    def query(sql, *params):
        return list(iris.sql.exec(sql, *params))

    class Cache:
        """^BasketOdds.PromiseCache: the check of the same order on the same data, shared by
        every process, so promising right after checking does not simulate again."""
        g = iris.gref("^BasketOdds.PromiseCache")

        def get(self, key):
            return self.g.get([key], None)

        def set(self, key, value):
            self.g[key] = value

    return promise_json(query, from_horolog(asOf), from_horolog(horizon), customer, product, baskets, from_horolog(due), seed=seed,
                        cache=Cache())
}

ClassMethod Recompute(pythonPath As %String, asOf As %Date, horizon As %Date, uid As %String, seed As %Integer) As %String [ Language = python ]
{
    import sys
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    from basketodds.promise import recheck_json
    from basketodds.store import from_horolog

    def query(sql, *params):
        return list(iris.sql.exec(sql, *params))

    return recheck_json(query, from_horolog(asOf), from_horolog(horizon), uid, seed=seed)
}

/// Checks the promise again on the server and, if it can be made, writes the
/// SCO sales order and our record. withPurchase = 1 approves the purchases the
/// check needs (BasketOdds.Engine.Actions, as planned purchases) in the same step.
ClassMethod Create(body As %DynamicObject) As BasketOdds.Data.Promise
{
    if '$SYSTEM.Security.Check(##class(BasketOdds.Engine.Actions).#RESOURCE, "USE") {
        throw ##class(BasketOdds.API.Error).New(403, "Promising an order needs the " _ ##class(BasketOdds.Engine.Actions).#RESOURCE _ " resource")
    }
    set note = $zstrip(body.note, "<>W")
    if $length(note) > 500 {
        throw ##class(BasketOdds.API.Error).New(400, "note is limited to 500 characters")
    }
    set customer = $zconvert($zstrip(body.customer, "<>W"), "U"), product = $zconvert($zstrip(body.product, "<>W"), "U")
    do ..Validate(customer, product, body.baskets _ "", body.by, .due, .shipTo)
    set buy = (body.withPurchase = 1) || (body.withPurchase = "true")
    // The answer the user saw may be old: the server checks again.
    set r = ..Check(customer, product, body.baskets _ "", body.by)
    if 'r.canPromise {
        throw ##class(BasketOdds.API.Error).New(409, "Cannot promise: " _ r.why)
    }
    if r.needsPurchase && 'buy {
        throw ##class(BasketOdds.API.Error).New(409, "Cannot promise without the purchases: the order reaches "
            _ $fnumber(r.chance * 100, "", 0) _ "% with what is on hand and on the way")
    }
    set asOf = ##class(BasketOdds.Config).AsOf(), started = 0
    set price = ..UnitPrice(product)
    try {
        tstart
        set started = 1
        set p = ##class(BasketOdds.Data.Promise).%New()
        set p.uid = "BO-ORDER-" _ $translate($justify($increment(^BasketOdds.ActionId), 5), " ", "0")
        set p.customerId = customer, p.productId = product, p.baskets = +body.baskets, p.due = due, p.note = note
        set p.createdBy = $username, p.createdAt = $zdatetime($horolog, 3), p.unitPrice = price
        set p.chanceAtPromise = $select(r.needsPurchase: r.withPurchase.chance, 1: r.chance)
        set p.checkedAsOf = asOf, p.chance = p.chanceAtPromise, p.status = "onTrack"
        set p.chanceShips = $select(r.needsPurchase: r.withPurchase.chanceShips, 1: r.chanceShips), p.blockingPart = r.blockingPart
        $$$ThrowOnError(p.%Save())
        do ..WriteSalesOrder(p, shipTo)
        if r.needsPurchase {
            set uids = "", iter = r.withPurchase.orders.%GetIterator()
            while iter.%GetNext(, .o) {
                set effect = "Measured with the promise check (" _ r.runs _ " futures): order " _ p.uid _ " parts ready by "
                    _ $zdate(due, 3) _ " " _ $fnumber(r.chance * 100, "", 0) _ "% -> " _ $fnumber(r.withPurchase.chance * 100, "", 0)
                    _ "% with the purchases; arrives by " _ o.arriveBy90 _ " in 9 futures out of 10."
                set change = {"item": (o.part), "supplier": (o.supplier), "units": (o.units), "orderBy": (o.orderOn),
                    "measured": {"effect": (effect), "value": (o.value), "arriveBy90": (o.arriveBy90)}}
                set why = "For promised order " _ p.uid _ " (" _ $fnumber(p.baskets, ",", 0) _ " " _ ##class(BasketOdds.SCO.AnalysisContext).Name("Product", product) _ " to " _ ##class(BasketOdds.SCO.AnalysisContext).Name("Customer", customer) _ " by " _ ##class(BasketOdds.SCO.AnalysisContext).Day($zdate(due, 3)) _ ")"
                $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("buy", "new", "approve", why, .a, change))
                set uids = uids _ $select(uids = "": "", 1: ",") _ a.uid
            }
            set p.purchases = uids
            $$$ThrowOnError(p.%Save())
        }
        do ..History(p, "", $select(p.purchases '= "": "Nothing: on track with the purchases approved with it.", 1: "Nothing: the order is on track."))
        tcommit
        set started = 0
    } catch ex {
        trollback:started 1
        throw ex
    }
    quit p
}

/// The SCO sales order of a promise: one order, one line, status OPEN, the
/// committed ship day as the due day. dataSource and sourceOrderId say it came
/// from Basket Odds.
ClassMethod WriteSalesOrder(p As BasketOdds.Data.Promise, shipTo As %String)
{
    set day = $zdate(p.due, 3) _ " 00:00:00"
    set o = ##class(SC.Data.SalesOrder).%New()
    set o.uid = p.uid, o.customerId = p.customerId, o.orderStatus = "OPEN", o.shipToLocationId = shipTo
    set o.orderPlacedDate = $zdate(##class(BasketOdds.Config).AsOf(), 3) _ " 00:00:00"
    set o.committedShipDate = day, o.requestedShipDate = day
    set o.dataSource = ..#SOURCE, o.sourceOrderId = p.uid, o.customerPoNumber = p.uid
    set o.orderCurrency = "USD", o.orderValue = p.baskets * p.unitPrice
    $$$ThrowOnError(o.%Save())
    set l = ##class(SC.Data.SalesOrderLine).%New()
    set l.uid = p.uid _ "-10", l.salesOrderId = p.uid, l.lineNumber = 10, l.productId = p.productId
    set l.quantity = p.baskets, l.status = "Active", l.unitOfMeasure = "Each"
    set l.value = p.baskets * p.unitPrice, l.valueCurrency = "USD"
    $$$ThrowOnError(l.%Save())
}

/// Price per basket: the newest store order line of the product.
ClassMethod UnitPrice(product As %String) As %Numeric
{
    set price = 0
    &sql(SELECT TOP 1 value / quantity INTO :price FROM SC_Data.SalesOrderLine
         WHERE productId = :product AND quantity > 0 AND value > 0 ORDER BY ID DESC)
    quit $select(SQLCODE = 0: $fnumber(price, "", 2), 1: 0)
}

/// Cancels a promise: the SCO sales order becomes CANCELLED, so its parts are
/// free for the next run. The purchases approved with it are cancelled too, each
/// with its own audit row, unless SCO already shows them further along.
ClassMethod Cancel(uid As %String, note As %String = "") As BasketOdds.Data.Promise
{
    if '$SYSTEM.Security.Check(##class(BasketOdds.Engine.Actions).#RESOURCE, "USE") {
        throw ##class(BasketOdds.API.Error).New(403, "Cancelling a promised order needs the " _ ##class(BasketOdds.Engine.Actions).#RESOURCE _ " resource")
    }
    set p = ##class(BasketOdds.Data.Promise).UidIndexOpen(uid)
    if '$isobject(p) {
        throw ##class(BasketOdds.API.Error).New(404, "No promised order " _ uid)
    }
    if ",cancelled,shipped," [ ("," _ p.status _ ",") {
        throw ##class(BasketOdds.API.Error).New(409, uid _ " is already " _ p.status)
    }
    set note = $zstrip(note, "<>W"), started = 0
    try {
        tstart
        set started = 1
        &sql(UPDATE SC_Data.SalesOrder SET orderStatus = 'CANCELLED' WHERE uid = :uid)
        if SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$GeneralError, "Sales order not cancelled: SQLCODE " _ SQLCODE)) }
        &sql(UPDATE SC_Data.SalesOrderLine SET status = 'Cancelled' WHERE salesOrderId = :uid)
        if SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$GeneralError, "Sales order lines not cancelled: SQLCODE " _ SQLCODE)) }
        set p.status = "cancelled"
        set:note'="" p.note = $extract(p.note _ $select(p.note = "": "", 1: " | ") _ "Cancelled: " _ note, 1, 500)
        $$$ThrowOnError(p.%Save())
        if p.issueUid '= "" {
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Close(p.issueUid, "Order cancelled by " _ $username, $username, "noLongerValid"))
        }
        for i = 1:1:$length(p.purchases, ",") {
            set buy = ##class(BasketOdds.Data.Action).UidIndexOpen($piece(p.purchases, ",", i))
            continue:'$isobject(buy)
            do:buy.status="approved" ##class(BasketOdds.Engine.Actions).Cancel(buy.uid, "Promised order " _ p.uid _ " cancelled" _ $select(note '= "": ": " _ note, 1: ""))
        }
        do ..History(p, "", "Cancelled by " _ $username)
        tcommit
        set started = 0
    } catch ex {
        trollback:started 1
        throw ex
    }
    quit p
}

/// Checks every promised order still open. Returns how many are at risk.
ClassMethod CheckAll(Output atRisk As %Integer) As %Status
{
    set sc = $$$OK, atRisk = 0, n = 0
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM BasketOdds_Data.Promise WHERE status IN ('onTrack', 'atRisk')")
    while rs.%Next() {
        set p = ##class(BasketOdds.Data.Promise).UidIndexOpen(rs.uid)
        set one = ..CheckOne(p)
        set:$$$ISERR(one) sc = $$$ADDSC(sc, one)
        set n = n + 1, atRisk = atRisk + (p.status = "atRisk")
    }
    write "Promised orders: ", n, " checked, ", atRisk, " at risk", !
    quit sc
}

/// Runs the promise check again for one order on the business date, keeps the
/// result, and opens, refreshes or closes its SCO issue.
ClassMethod CheckOne(p As BasketOdds.Data.Promise) As %Status
{
    set sc = $$$OK
    try {
        set asOf = ##class(BasketOdds.Config).AsOf(), system = ##class(BasketOdds.Engine.Actions).#SYSTEMUSER
        set r = ##class(%DynamicObject).%FromJSON(..Recompute(##class(BasketOdds.Humidity.Model).PythonPath(), asOf,
            ##class(BasketOdds.Config).Horizon(), p.uid, ##class(BasketOdds.Config).Seed()))
        set p.checkedAsOf = asOf, p.oddsRun = ##class(BasketOdds.Engine.Odds).LatestRun()
        if 'r.open {
            // SCO no longer shows baskets to ship on it.
            set p.status = "shipped"
            $$$ThrowOnError(p.%Save())
            do:p.issueUid'="" ..CloseIssue(p, "Shipped, as SCO shows on " _ $zdate(asOf, 3) _ ".")
            do ..History(p, r, "SCO shows it shipped")
            quit
        }
        if p.due < asOf {
            set p.status = "pastDue"
            $$$ThrowOnError(p.%Save())
            do:p.issueUid'="" ..CloseIssue(p, "Committed day " _ $zdate(p.due, 3) _ " has passed without the shipment.")
            do ..History(p, r, "Committed day passed")
            quit
        }
        set todo = ..Todo(p, r)
        set p.chance = r.chance, p.chanceShips = r.chanceShips, p.blockingPart = r.blockingPart
        if r.chance < ..#LEVEL {
            set p.status = "atRisk", p.issueUid = p.uid
            $$$ThrowOnError(p.%Save())
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Upsert(..Issue(p, r, todo)))
        } else {
            set p.status = "onTrack"
            $$$ThrowOnError(p.%Save())
            do:p.issueUid'="" ..CloseIssue(p, "Back on track on " _ $zdate(asOf, 3) _ ": " _ $fnumber(r.chance * 100, "", 0) _ "% chance.")
        }
        do ..History(p, r, todo)
    } catch ex {
        set sc = ex.AsStatus()
        set:ex.%IsA("BasketOdds.API.Error") sc = $$$ERROR($$$GeneralError, ex.HttpStatus _ " " _ ex.Name)
    }
    quit sc
}

ClassMethod CloseIssue(p As BasketOdds.Data.Promise, note As %String)
{
    $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Close(p.issueUid, note, ##class(BasketOdds.Engine.Actions).#SYSTEMUSER))
    set p.issueUid = ""
    $$$ThrowOnError(p.%Save())
}

ClassMethod History(p As BasketOdds.Data.Promise, r, todo As %String)
{
    set c = ##class(BasketOdds.Data.PromiseCheck).%New()
    set c.promiseUid = p.uid, c.checkedAsOf = ##class(BasketOdds.Config).AsOf(), c.checkedAt = $zdatetime($horolog, 3)
    set c.oddsRun = p.oddsRun, c.status = p.status, c.todo = $extract(todo, 1, 500)
    if $isobject(r) && r.open {
        set c.chance = r.chance, c.chanceShips = r.chanceShips, c.blockingPart = r.blockingPart
    } else {
        set c.chance = p.chance, c.chanceShips = p.chanceShips, c.blockingPart = p.blockingPart
    }
    $$$ThrowOnError(c.%Save())
}

/// The first thing to do for a promised order at risk, from the check.
ClassMethod Todo(p As BasketOdds.Data.Promise, r As %DynamicObject) As %String
{
    if r.chance >= ..#LEVEL {
        quit "Nothing: the order is on track."
    }
    set b = r.purchase
    if $isobject(b) && b.orders.%Size() {
        set o = b.orders.%Get(0)
        quit "Order " _ o.units _ " " _ o.part _ " from " _ o.supplier _ " by " _ o.orderBy _ $select(b.orders.%Size() > 1: " (and " _ (b.orders.%Size() - 1) _ " more)", 1: "")
            _ ": " _ $fnumber(b.chance * 100, "", 0) _ "% with it."
    }
    quit "Too late to order " _ r.blockingPart _ " for " _ $zdate(p.due, 3) _ ": ask " _ p.customerId _ " to move the date or take fewer baskets."
}

ClassMethod Issue(p As BasketOdds.Data.Promise, r As %DynamicObject, todo As %String) As %DynamicObject
{
    set asOf = ##class(BasketOdds.Config).AsOf()
    set data = {"order": (p.uid), "customer": (p.customerId), "product": (p.productId), "baskets": (p.baskets),
        "by": ($zdate(p.due, 3)), "chance": (r.chance), "bottleneck": (r.blockingPart),
        "checked": ($zdate(asOf, 3)), "record": "BasketOdds_Data.PromiseCheck"}.%ToJSON()
    quit {
        "uid": (p.uid),
        "description": ($extract("Promised order at risk: " _ $fnumber(p.baskets, ",", 0) _ " " _ ##class(BasketOdds.SCO.AnalysisContext).Name("Product", p.productId) _ " to " _ ##class(BasketOdds.SCO.AnalysisContext).Name("Customer", p.customerId)
            _ " by " _ ##class(BasketOdds.SCO.AnalysisContext).Day($zdate(p.due, 3)) _ ", " _ $fnumber(r.chance * 100, "", 0) _ "% chance. " _ todo, 1, 128)),
        "triggerType": "API",
        "triggerObjectId": "BasketOdds.Engine.Promises",
        "impactedObjectType": "SalesOrder",
        "impactedObjectId": (p.uid),
        "status": "open",
        "severity": ($select(r.chance < 0.5: 2, 1: 3)),
        "urgency": ($select(p.due - asOf <= 3: 1, p.due - asOf <= 10: 2, 1: 3)),
        "processName": (##class(BasketOdds.SCO.AnalysisContext).#ITEM),
        "issueData": ($extract(data, 1, 512))
    }
}

}
