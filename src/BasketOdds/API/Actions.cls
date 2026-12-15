/// Actions: what the newest run suggests, what was decided, and where each
/// decision stands in SCO. GET reads; POST decides (needs BasketOdds_Approve).
Class BasketOdds.API.Actions
{

ClassMethod List() As %DynamicObject
{
    do ##class(BasketOdds.Engine.Actions).Reconcile()
    set runId = ##class(BasketOdds.Engine.Odds).LatestRun()
    set asOf = ##class(BasketOdds.Config).AsOf()
    set sug = {"buy": [], "reduce": [], "expedite": [], "discard": []}
    if runId '= "" {
        set rs = ##class(BasketOdds.API.SQL).Run("SELECT partId, lineNo, supplierId, units, orderBy, arriveBy, value "
            _ "FROM BasketOdds_Data.BuyLine WHERE oddsRun = ? ORDER BY orderBy, partId, lineNo", runId)
        while rs.%Next() {
            set ref = rs.partId _ "|" _ rs.lineNo
            do sug.buy.%Push({"ref": (ref), "item": (rs.partId), "supplier": (rs.supplierId), "units": (+rs.units),
                "orderBy": ($select(rs.orderBy = "": "", 1: $zdate(rs.orderBy, 3))), "arriveBy": ($zdate(rs.arriveBy, 3)),
                "value": (+rs.value), "decided": (##class(BasketOdds.Engine.Actions).OpenFor("buy", ref, runId)),
                "rejected": (##class(BasketOdds.Engine.Actions).RejectedFor("buy", ref, runId))})
        }
        set rs = ##class(BasketOdds.API.SQL).Run("SELECT orderLineRef, supplierId, partId, units, cutUnits, keepUnits, value "
            _ "FROM BasketOdds_Data.BuyCut WHERE oddsRun = ? ORDER BY value DESC", runId)
        while rs.%Next() {
            do sug.reduce.%Push({"ref": (rs.orderLineRef), "item": (rs.partId), "supplier": (rs.supplierId), "units": (+rs.units),
                "reduceBy": (+rs.cutUnits), "keep": (+rs.keepUnits), "value": (+rs.value),
                "decided": (##class(BasketOdds.Engine.Actions).OpenFor("reduce", rs.orderLineRef, "")),
                "rejected": (##class(BasketOdds.Engine.Actions).RejectedFor("reduce", rs.orderLineRef, ""))})
        }
        set rs = ##class(BasketOdds.API.SQL).Run("SELECT deliveryKind, deliveryRef, supplierId, partId, units, lateBasketsCaused, gainBaskets, gainOrders, plannedDay "
            _ "FROM BasketOdds_Data.ExpediteOption WHERE oddsRun = ? ORDER BY rank", runId)
        while rs.%Next() {
            do sug.expedite.%Push({"ref": (rs.deliveryRef), "kind": (rs.deliveryKind), "item": (rs.partId), "supplier": (rs.supplierId),
                "units": (+rs.units), "lateBaskets": (+rs.lateBasketsCaused), "gainBaskets": (+rs.gainBaskets), "gainOrders": (+rs.gainOrders),
                "plannedDay": ($select(rs.plannedDay = "": "", 1: $zdate(rs.plannedDay, 3))),
                "decided": (##class(BasketOdds.Engine.Actions).OpenFor("expedite", rs.deliveryKind _ "|" _ rs.deliveryRef, "")),
                "rejected": (##class(BasketOdds.Engine.Actions).RejectedFor("expedite", rs.deliveryKind _ "|" _ rs.deliveryRef, ""))})
        }
    }
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid, productId, quantity, expirationDate FROM SC_Data.ProductInventory "
        _ "WHERE quantity > 0 ORDER BY expirationDate")
    while rs.%Next() {
        set day = ##class(BasketOdds.Cube.Fn).Day(rs.expirationDate)
        continue:(day="")||(day>=asOf)
        do sug.discard.%Push({"ref": (rs.uid), "item": (rs.productId), "units": (+rs.quantity), "expired": ($zdate(day, 3)),
            "decided": (##class(BasketOdds.Engine.Actions).OpenFor("discard", rs.uid, "")),
            "rejected": (##class(BasketOdds.Engine.Actions).RejectedFor("discard", rs.uid, ""))})
    }
    set tracked = []
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid FROM BasketOdds_Data.Action ORDER BY ID DESC")
    while rs.%Next() {
        do tracked.%Push(..One(rs.uid, 0))
    }
    quit {
        "asOf": ($zdate(asOf, 3)),
        "oddsRun": (runId),
        "howItWorks": "Approve or reject a suggestion with POST /actions {kind, ref, decision, note}. Log a call to a supplier with kind chase, ref the SCO delivery uid, decision approve, note what they said and eta the new day if they gave one: the ETA is written to the delivery in SCO, the committed day is kept for the on-time KPI, and undo puts the old ETA back. A buy can be approved with other units, supplier or orderBy, and a purchase the run did not suggest with ref new plus item, supplier, units, orderBy; try either first with GET /buy/preview. Receive a delivery with kind task, ref YYYY-MM-DD|receive:{SCO delivery uid}: SCO shows it delivered and its lines become stock lots (expires {item: day} takes the day on the label); ref YYYY-MM-DD|receive ticks the dock off and receives every delivery listed in shipments. Undo with POST /actions/{uid}/undo {note}: an approved action is cancelled, a rejected one withdrawn; nothing is deleted. An approved buy counts as a delivery on the way in the next runs, so it is not suggested again. Its purchase order, with the uid of the action, is placed in SCO at once, or on its order day if that comes later; from the next morning's run that order counts instead. Each approved action opens an SCO issue with the same uid, closed with the result when SCO shows it done.",
        "suggestions": (sug),
        "decided": (tracked)
    }
}

ClassMethod One(uid As %String, withEvents As %Boolean = 1) As %DynamicObject
{
    set a = ##class(BasketOdds.Data.Action).UidIndexOpen(uid)
    if '$isobject(a) {
        throw ##class(BasketOdds.API.Error).New(404, "No action " _ uid)
    }
    set o = {"uid": (a.uid), "kind": (a.kind), "status": (a.status), "ref": (a.ref), "item": (a.partId),
        "supplier": (a.supplierId), "units": (a.units), "keep": (a.keepUnits), "origin": (a.origin),
        "suggested": ($select(a.suggested = "": "", 1: {"units": (+$piece(a.suggested, "|")), "supplier": ($piece(a.suggested, "|", 2)), "orderBy": ($piece(a.suggested, "|", 3))})),
        "orderBy": ($select(a.orderBy = "": "", 1: $zdate(a.orderBy, 3))),
        "arriveBy": ($select(a.arriveBy = "": "", 1: $zdate(a.arriveBy, 3))), "value": (+a.value),
        "previousEta": ($select(a.previousDate = "": "", 1: $zdate(a.previousDate, 3))),
        "effect": (a.effect), "note": (a.note), "decidedBy": (a.decidedBy), "decidedAt": (a.decidedAt),
        "purchaseOrderLine": (a.poLineRef), "scoIssue": (a.issueUid), "updatedAt": (a.updatedAt)}
    // The newest change, so a list can say who undid it and why without loading the trail.
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT TOP 1 eventAt, byUser, toStatus, note FROM BasketOdds_Data.ActionEvent "
        _ "WHERE actionUid = ? ORDER BY eventAt DESC, ID DESC", uid)
    if rs.%Next() { set o.lastEvent = {"at": (rs.eventAt), "by": (rs.byUser), "to": (rs.toStatus), "note": (rs.note)} }
    if withEvents {
        set o.history = []
        set rs = ##class(BasketOdds.API.SQL).Run("SELECT eventAt, byUser, fromStatus, toStatus, note FROM BasketOdds_Data.ActionEvent "
            _ "WHERE actionUid = ? ORDER BY eventAt, ID", uid)
        while rs.%Next() {
            do o.history.%Push({"at": (rs.eventAt), "by": (rs.byUser), "from": (rs.fromStatus), "to": (rs.toStatus), "note": (rs.note)})
        }
        set o.fieldHistory = ##class(BasketOdds.API.Audit).Fields(uid)
    }
    quit o
}

ClassMethod Decide(body As %DynamicObject) As %DynamicObject
{
    do ##class(BasketOdds.Engine.Actions).Reconcile()
    set change = {"units": (body.units), "supplier": (body.supplier), "orderBy": (body.orderBy), "item": (body.item), "eta": (body.eta)}
    // Receiving at the dock: the deliveries of the whole list, and expiry days read from the labels.
    if $isobject(body.shipments) { set change.shipments = body.shipments }
    if $isobject(body.expires) { set change.expires = body.expires }
    set sc = ##class(BasketOdds.Engine.Actions).Decide(body.kind, body.ref, body.decision, body.note, .action, change)
    if $$$ISERR(sc) {
        do ##class(%SYS.System).WriteToConsoleLog("Basket Odds decide: " _ $SYSTEM.Status.GetErrorText(sc))
        throw ##class(BasketOdds.API.Error).New(500, "The decision was not saved")
    }
    quit ..One(action.uid)
}

/// Starts the demo day over: every order promised on the demo day is cancelled (with the
/// purchases approved with it), then every decision that can be undone is undone, newest first,
/// with the same rules and records as one undo (nothing is deleted; History keeps both).
ClassMethod ResetDemo(body As %DynamicObject) As %DynamicObject
{
    set note = $select($isobject(body) && (body.note '= ""): body.note, 1: "Demo day started over")
    set done = 0, kept = [], promises = 0
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid FROM BasketOdds_Data.Promise WHERE status NOT IN ('cancelled', 'shipped') ORDER BY ID DESC")
    while rs.%Next() {
        try {
            do ##class(BasketOdds.Engine.Promises).Cancel(rs.uid, note)
            set promises = promises + 1
        } catch ex {
            do kept.%Push({"uid": (rs.uid), "why": ($select(ex.%IsA("BasketOdds.API.Error"): ex.Name, 1: ex.DisplayString()))})
        }
    }
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid FROM BasketOdds_Data.Action WHERE status IN ('approved', 'rejected', 'done') ORDER BY ID DESC")
    while rs.%Next() {
        try {
            do ##class(BasketOdds.Engine.Actions).Undo(rs.uid, note)
            set done = done + 1
        } catch ex {
            // Already acted on in SCO (an order line, an arrival): it stays, and says why.
            do kept.%Push({"uid": (rs.uid), "why": ($select(ex.%IsA("BasketOdds.API.Error"): ex.Name, 1: ex.DisplayString()))})
        }
    }
    quit {"undone": (done), "promisesCancelled": (promises), "kept": (kept)}
}

ClassMethod Undo(uid As %String, body As %DynamicObject) As %DynamicObject
{
    set action = ##class(BasketOdds.Engine.Actions).Undo(uid, body.note)
    quit ..One(action.uid)
}

ClassMethod Cancel(uid As %String, body As %DynamicObject) As %DynamicObject
{
    set action = ##class(BasketOdds.Engine.Actions).Cancel(uid, body.note)
    quit ..One(action.uid)
}

}
