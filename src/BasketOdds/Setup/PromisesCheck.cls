/// Checks promised orders inside a transaction that is rolled back:
///   - an order the data cannot make even with purchases is refused (409), and
///     one that needs purchases (the smallest of a few sizes that does, since
///     approvals change what fits) is refused without them: nothing is written;
///   - an order that fits is promised: an OPEN SCO sales order with the same
///     uid, dataSource BasketOdds, that the engine reads as an accepted order;
///   - an order that needs purchases is promised with them approved;
///   - without those purchases its daily check puts it at risk, with an open
///     SCO issue; cancelling it closes the issue and cancels the sales order;
///   - each step is kept as history.
Class BasketOdds.Setup.PromisesCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK, errors = ""
    tstart
    try {
        set asOf = ##class(BasketOdds.Config).AsOf(), by = $zdate(asOf + 12, 3)
        // Approvals made since the install change what fits: find an order that needs purchases now.
        set need = ..NeedsPurchase(by)
        if need = "" { $$$ThrowStatus($$$ERROR($$$GeneralError, "No PROD003 order up to 12,000 by " _ by _ " needs purchases and can be promised with them")) }
        // Negative tests: refused, nothing written (orders Sam promised before stay as they are).
        &sql(SELECT COUNT(*) INTO :before FROM SC_Data.SalesOrder WHERE dataSource = 'BasketOdds')
        for case = $listbuild(20000, by, 1), $listbuild(need, by, 0) {
            set refused = ""
            try {
                do ##class(BasketOdds.Engine.Promises).Create({"customer": "CUST001", "product": "PROD003",
                    "baskets": ($list(case, 1)), "by": ($list(case, 2)), "withPurchase": ($list(case, 3))})
            } catch e {
                set refused = $select(e.%IsA("BasketOdds.API.Error"): e.HttpStatus, 1: e.Name)
            }
            set:refused'=409 errors = errors _ $listbuild($list(case, 1) _ " PROD003 not refused: " _ refused)
        }
        &sql(SELECT COUNT(*) INTO :n FROM SC_Data.SalesOrder WHERE dataSource = 'BasketOdds')
        set:n'=before errors = errors _ $listbuild((n - before) _ " sales orders written by the refusals")

        // An order that fits.
        set fit = ##class(BasketOdds.Engine.Promises).Create({"customer": "CUST001", "product": "PROD003", "baskets": 100, "by": (by)})
        set uid = fit.uid, (status, source, qty) = ""
        &sql(SELECT o.orderStatus, o.dataSource, l.quantity INTO :status, :source, :qty
             FROM SC_Data.SalesOrder o JOIN SC_Data.SalesOrderLine l ON l.salesOrderId = o.uid WHERE o.uid = :uid)
        set:(status'="OPEN")||(source'="BasketOdds")||(qty'=100) errors = errors _ $listbuild("sales order " _ status _ " " _ source _ " " _ qty)
        set:fit.status'="onTrack" errors = errors _ $listbuild("100 PROD003 is " _ fit.status)

        // An order that needs purchases.
        set big = ##class(BasketOdds.Engine.Promises).Create({"customer": "CUST002", "product": "PROD003", "baskets": (need), "by": (by), "withPurchase": 1})
        set bought = $length(big.purchases, ",") * (big.purchases '= "")
        set:'bought errors = errors _ $listbuild(need _ " PROD003 promised with no purchase")
        for i = 1:1:bought {
            set a = ##class(BasketOdds.Data.Action).UidIndexOpen($piece(big.purchases, ",", i))
            set:a.status'="approved" errors = errors _ $listbuild("purchase " _ a.uid _ " is " _ a.status)
        }
        // Take the purchases away: the daily check must see the order at risk.
        for i = 1:1:bought {
            do ##class(BasketOdds.Engine.Actions).Cancel($piece(big.purchases, ",", i), "installer check")
        }
        $$$ThrowOnError(##class(BasketOdds.Engine.Promises).CheckOne(big))
        set:big.status'="atRisk" errors = errors _ $listbuild(need _ " PROD003 without its purchases is " _ big.status)
        set:##class(BasketOdds.Setup.ActionsCheck).IssueStatus(big.uid)'="open" errors = errors _ $listbuild("issue " _ ##class(BasketOdds.Setup.ActionsCheck).IssueStatus(big.uid))
        set:##class(BasketOdds.Setup.ActionsCheck).IssueStatus(fit.uid)'="missing" errors = errors _ $listbuild("an on-track order has an issue")

        do ##class(BasketOdds.Engine.Promises).Cancel(big.uid, "installer check")
        set:##class(BasketOdds.Setup.ActionsCheck).IssueStatus(big.uid)'="closed" errors = errors _ $listbuild("issue after cancel " _ ##class(BasketOdds.Setup.ActionsCheck).IssueStatus(big.uid))
        set buid = big.uid
        &sql(SELECT orderStatus INTO :status FROM SC_Data.SalesOrder WHERE uid = :buid)
        set:status'="CANCELLED" errors = errors _ $listbuild("cancelled order is " _ status _ " in SCO")
        &sql(SELECT COUNT(*) INTO :n FROM BasketOdds_Data.PromiseCheck WHERE promiseUid = :buid)
        set:n'=3 errors = errors _ $listbuild("history rows " _ n)
        &sql(SELECT TOP 1 todo INTO :todo FROM BasketOdds_Data.PromiseCheck WHERE promiseUid = :buid AND status = 'atRisk')
        // Cancelling a promise cancels the purchases approved with it.
        set again = ##class(BasketOdds.Engine.Promises).Create({"customer": "CUST002", "product": "PROD003", "baskets": (need), "by": (by), "withPurchase": 1})
        do ##class(BasketOdds.Engine.Promises).Cancel(again.uid, "installer check")
        for i = 1:1:$length(again.purchases, ",") * (again.purchases '= "") {
            set a = ##class(BasketOdds.Data.Action).UidIndexOpen($piece(again.purchases, ",", i))
            set:a.status'="cancelled" errors = errors _ $listbuild("purchase " _ a.uid _ " of a cancelled promise is " _ a.status)
        }
        // Starting the demo day over cancels every open promise, so the next visitor starts clean.
        set r = ##class(BasketOdds.API.Actions).ResetDemo({"note": "installer check"})
        set fit = ##class(BasketOdds.Data.Promise).UidIndexOpen(fit.uid)
        set:fit.status'="cancelled" errors = errors _ $listbuild("a promise is " _ fit.status _ " after the demo reset")
        set:r.promisesCancelled<1 errors = errors _ $listbuild("the demo reset cancelled " _ r.promisesCancelled _ " promises")
        write "Promised orders check: 20,000 PROD003 and ", $fnumber(need, ",", 0), " without purchases refused; 100 PROD003 promised as an OPEN SCO sales order; ",
            $fnumber(need, ",", 0), " promised with ", bought, " purchase(s), at risk once they are cancelled (", $get(todo), "); cancel closes the issue and the order and cancels its purchases; the demo reset cancels open promises", !
    } catch ex {
        set sc = ex.AsStatus()
        set:ex.%IsA("BasketOdds.API.Error") sc = $$$ERROR($$$GeneralError, ex.HttpStatus _ " " _ ex.Name)
    }
    trollback 1  // only our level: an IPM install runs inside its own transaction
    if $$$ISOK(sc) && (errors '= "") {
        set sc = $$$ERROR($$$GeneralError, "Promised orders differ: " _ $listtostring(errors, "; "))
    }
    quit sc
}

/// Baskets of PROD003 by the day that need purchases and can be promised with them ("" if none).
ClassMethod NeedsPurchase(by As %String) As %Integer
{
    for baskets = 1500, 3000, 4500, 6000, 9000, 12000 {
        set r = ##class(BasketOdds.Engine.Promises).Check("CUST001", "PROD003", baskets, by)
        return:r.needsPurchase&&r.canPromise baskets
    }
    quit ""
}

}
