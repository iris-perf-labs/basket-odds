/// Decisions on Basket Odds suggestions: approve, reject, cancel, and follow
/// each one in SCO until it is done (BasketOdds.Data.Action, audit trail in
/// BasketOdds.Data.ActionEvent). An approved action opens an SCO issue with
/// the same uid; the issue is closed, with the result as its note, when SCO
/// shows the action done.
///
/// Approving needs the BasketOdds_Approve resource (USE). Reading does not.
Class BasketOdds.Engine.Actions
{

Parameter RESOURCE = "BasketOdds_Approve";

/// The app itself, in the audit trail, when it sees something happen in SCO.
Parameter SYSTEMUSER = "BasketOdds";

Parameter OPEN = ",approved,ordered,";

/// Approves (decision "approve") or rejects ("reject") a suggestion of the
/// newest odds run. kind: buy (ref "PART008|1"), reduce (purchase order line
/// uid), expedite (delivery ref), discard (expired lot uid), humidity (spell
/// uid; approve = close its issue with the check result in the note), chase
/// (SCO supply shipment uid; approve = log the call, note = what the supplier
/// said, change.eta = the new day they gave, written to the delivery in SCO),
/// task (ref "YYYY-MM-DD|receive", "|pick", "|calls", "|expired" or "|kits": a line of the
/// day's list ticked off; the note is optional). "|receive:{delivery uid}" receives that delivery in
/// SCO (BasketOdds.SCO.Receipt), "|receive" every delivery listed in change.shipments;
/// change.expires {part: day} takes the expiry day read from the label.
/// change (buy only): {units, supplier, orderBy} to approve a suggested
/// purchase with another quantity, supplier or order day, or, with ref "new"
/// and item, a purchase the run did not suggest. Both are measured in the
/// simulation before they are saved, and the measured effect is kept.
/// change.choice {issue, by, move} comes only from BasketOdds.SCO.Choice, never from the REST layer: the
/// decision was an option chosen on that SCO issue, and SCO closes the issue itself.
ClassMethod Decide(kind As %String, ref As %String, decision As %String, note As %String, Output action As BasketOdds.Data.Action, change As %DynamicObject = "") As %Status
{
    set sc = $$$OK, started = 0
    set choice = $select($isobject(change) && $isobject(change.choice): change.choice, 1: "")
    set who = $select($isobject(choice): choice.by, 1: $username)
    try {
        if '$SYSTEM.Security.Check(..#RESOURCE, "USE") {
            throw ##class(BasketOdds.API.Error).New(403, "Approving needs the " _ ..#RESOURCE _ " resource")
        }
        if ",buy,reduce,expedite,discard,humidity,chase,task," '[ ("," _ kind _ ",") {
            throw ##class(BasketOdds.API.Error).New(400, "kind must be buy, reduce, expedite, discard, humidity, chase or task")
        }
        if ((kind = "chase") || (kind = "task")) && (decision '= "approve") {
            throw ##class(BasketOdds.API.Error).New(400, $select(kind = "task": "A task is only ticked off", 1: "A call is only logged") _ ": decision must be approve")
        }
        if (decision '= "approve") && (decision '= "reject") {
            throw ##class(BasketOdds.API.Error).New(400, "decision must be approve or reject")
        }
        set note = $zstrip(note, "<>W")
        if ((decision = "reject") || (kind = "humidity") || (kind = "chase")) && (note = "") {
            throw ##class(BasketOdds.API.Error).New(400, $case(kind, "humidity": "note must say what the check found", "chase": "note must say what the supplier said", : "note must say why it is rejected"))
        }
        set eta = $select($isobject(change): $zstrip(change.eta, "<>W"), 1: "")
        if (eta '= "") && (kind '= "chase") {
            throw ##class(BasketOdds.API.Error).New(400, "eta can only change a chase")
        }
        if $length(note) > 500 {
            throw ##class(BasketOdds.API.Error).New(400, "note is limited to 500 characters")
        }
        set shaped = $isobject(change) && ((change.units '= "") || (change.supplier '= "") || (change.orderBy '= "") || (change.item '= ""))
        if (kind '= "buy") && shaped {
            throw ##class(BasketOdds.API.Error).New(400, "units, supplier, orderBy and item can only change a buy")
        }
        if (ref = "new") && (kind '= "buy") {
            throw ##class(BasketOdds.API.Error).New(400, "ref new is only for a buy")
        }
        if (ref = "new") && (decision '= "approve") {
            throw ##class(BasketOdds.API.Error).New(400, "A purchase the run did not suggest can only be approved")
        }
        if ref = "new" {
            set action = ..Planned(change)
        } else {
            // A suggested purchase without a known supplier can be approved once
            // the planner names one.
            set action = ..FromSuggestion(kind, ref, shaped && (change.supplier '= ""))
            if shaped && (decision = "approve") {
                do ..Adjust(action, change)
            } elseif kind = "buy" {
                set action.origin = "suggested"
            }
            if eta '= "" {
                set day = $zdateh(eta, 3, , , , , , , "")
                set asOf = ##class(BasketOdds.Config).AsOf()
                if (day = "") || (eta '? 4N1"-"2N1"-"2N) {
                    throw ##class(BasketOdds.API.Error).New(400, "eta must be a day as YYYY-MM-DD")
                }
                if (day <= asOf) || (day > (asOf + 90)) {
                    throw ##class(BasketOdds.API.Error).New(400, "eta must be after " _ $zdate(asOf, 3) _ " and within 90 days")
                }
                set action.arriveBy = day
            }
        }
        // Two people deciding the same thing at once: the second waits here, then finds it decided.
        set lockRef = $extract(action.kind _ "|" _ action.ref, 1, 200)
        lock +^BasketOdds.Deciding(lockRef):10
        if '$test {
            set lockRef = ""
            throw ##class(BasketOdds.API.Error).New(409, "Someone else is deciding this right now")
        }
        set dup = ..OpenFor(action.kind, action.ref, $select(kind = "buy": action.oddsRun, 1: ""))
        if dup '= "" {
            throw ##class(BasketOdds.API.Error).New(409, "Already decided as " _ dup)
        }
        set action.uid = ..NewUid(kind)
        set:action.origin="planned" action.ref = action.partId _ "|new|" _ action.uid
        set action.status = $case(decision, "reject": "rejected", : $select((kind = "humidity") || (kind = "chase") || (kind = "task"): "done", 1: "approved"))
        set action.note = note
        set action.decidedBy = who
        set:$isobject(choice) action.choiceIssue = choice.issue
        set action.decidedAt = $zdatetime($horolog, 3)
        set action.decidedAsOf = ##class(BasketOdds.Config).AsOf()
        set action.updatedAt = action.decidedAt
        tstart
        set started = 1
        set again = "", got = ""
        if (kind = "task") && ($piece($piece(ref, "|", 2), ":") = "receive") {
            // The delivery, or the ones named when the whole dock is ticked off, enter SCO's stock now.
            set ship = $piece(ref, ":", 2), ships = $select(ship '= "": [(ship)], $isobject($get(change)) && $isobject(change.shipments): change.shipments, 1: [])
            if ships.%Size() > 200 { throw ##class(BasketOdds.API.Error).New(400, "shipments is limited to 200 deliveries") }
            set it = ships.%GetIterator(), units = 0, lots = 0
            while it.%GetNext(, .one) {
                set new = ##class(BasketOdds.SCO.Receipt).Receive(one, action.arriveBy, action.uid, $select($isobject($get(change)): change.expires, 1: "")), li = new.%GetIterator()
                $$$ThrowOnError(##class(BasketOdds.SCO.Issues).CloseLate(one, action.uid, "Received at the dock", who))
                while li.%GetNext(, .lot) { set units = units + lot.units, lots = lots + 1 }
            }
            if ships.%Size() {
                set got = "Received in SCO: " _ ships.%Size() _ $select(ships.%Size() = 1: " delivery, ", 1: " deliveries, ") _ lots _ $select(lots = 1: " lot, ", 1: " lots, ") _ $fnumber(units, ",", 0) _ " units."
                set action.units = units, action.effect = $extract(action.effect _ " " _ got, 1, 500)
                do ##class(BasketOdds.Engine.Shortage).Settle(action.uid)
            }
        }
        // Approved means ordered: the purchase order is in SCO now, or on its order day if that comes later.
        set ordered = ""
        if (action.status = "approved") && ##class(BasketOdds.SCO.Order).Due(action) { set ordered = ##class(BasketOdds.SCO.Order).Place(action) }
        $$$ThrowOnError(action.%Save())
        $$$ThrowOnError(..Event(action, "", action.status, $zstrip(got _ " " _ ..ChangeNote(action, note) _ " " _ ordered, "<>W"), who))
        if action.status = "approved" {
            set action.issueUid = action.uid
            $$$ThrowOnError(action.%Save())
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Upsert(..Issue(action)))
        } elseif kind = "humidity" {
            set action.issueUid = action.ref
            $$$ThrowOnError(action.%Save())
            if '$isobject(choice) { $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Close(action.ref, "Checked: " _ note, who)) }
            // A spell whose action is to move the stock: the lots now sit in
            // the core, so the next run no longer counts them in the zone.
            if '$isobject(choice) || choice.move { $$$ThrowOnError(..MoveLots(action.ref, action.uid)) }
        } elseif kind = "chase" {
            if action.arriveBy '= "" { $$$ThrowOnError(..SetEta(action.ref, action.arriveBy)) }
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).CloseLate(action.ref, action.uid, "Called: " _ note, who))
        }
        tcommit
        set started = 0
        lock -^BasketOdds.Deciding(lockRef)
        set lockRef = ""
        // Closed here, not by a choice: SCO must stop waiting for one.
        do:((kind="humidity")&&'$isobject(choice))||(got'="") ##class(BasketOdds.SCO.Choice).Sweep()
    } catch ex {
        trollback:started 1
        lock:$get(lockRef)'="" -^BasketOdds.Deciding(lockRef)
        set sc = ex.AsStatus()
        // Keep the HTTP status for the REST layer.
        throw:ex.%IsA("BasketOdds.API.Error") ex
    }
    quit sc
}

/// Writes a new ETA on an SCO delivery, keeping its time of day; day "" clears
/// it (an undo back to a delivery that had none). The committed day is not
/// touched: the supplier stays measured against what it promised.
ClassMethod SetEta(shipmentUid As %String, day As %Date) As %Status
{
    &sql(SELECT estimatedTimeOfArrival INTO :old FROM SC_Data.SupplyShipment WHERE uid = :shipmentUid)
    quit:SQLCODE'=0 $$$ERROR($$$GeneralError, "No SCO delivery " _ shipmentUid)
    set time = $piece(old, " ", 2)
    set new = $select(day = "": "", 1: $zdate(day, 3) _ " " _ $select(time = "": "00:00:00", 1: time))
    &sql(UPDATE SC_Data.SupplyShipment SET estimatedTimeOfArrival = :new WHERE uid = :shipmentUid)
    quit $select(SQLCODE < 0: $$$ERROR($$$SQLError, SQLCODE, $get(%msg)), 1: $$$OK)
}

/// Moves to the core racks the lots a humid spell exposes, when the spell's
/// corrective action is to move them there: the same rule that counted them
/// (BasketOdds.Humidity.Assess, and the lot list of GET /board). The slot
/// keeps the action uid as the reason, so a lot's place can always be traced.
ClassMethod MoveLots(spellUid As %String, actionUid As %String) As %Status
{
    set spell = ##class(BasketOdds.Data.HumiditySpell).UidIndexOpen(spellUid)
    quit:'$isobject(spell) $$$OK
    quit:(spell.riskLevel '= "Critical")||(spell.zoneCode = "CORE")||($extract(spell.action, 1, 5) '= "Move ") $$$OK
    set zone = spell.zoneCode, peak = spell.peakHumidity, shipDay = ##class(BasketOdds.SCO.AnalysisContext).ShipDay(##class(BasketOdds.Config).AsOf())
    set reason = "moved by " _ actionUid
    &sql(UPDATE BasketOdds_Data.LotSlot SET zoneCode = 'CORE', reason = :reason
         WHERE zoneCode = :zone AND lotUid IN (
             SELECT i.uid FROM SC_Data.ProductInventory i
             JOIN SC_Data.Product p ON p.uid = i.productId
             JOIN BasketOdds_Data.HumidityLimit l ON l.category = p.productCategory
             WHERE i.quantity > 0 AND CAST(i.expirationDate AS DATE) > :shipDay AND l.warnAbove < :peak))
    quit $select(SQLCODE < 0: $$$ERROR($$$SQLError, SQLCODE, $get(%msg)), 1: $$$OK)
}

/// Puts back in their zone the lots a humidity check marked moved.
ClassMethod UnmoveLots(spellUid As %String, actionUid As %String) As %Status
{
    // The spell may be gone (a new weather run no longer sees it once its lots left the zone):
    // the zone is then read from the issue code, HUM-<zone>-<start hour>.
    set spell = ##class(BasketOdds.Data.HumiditySpell).UidIndexOpen(spellUid)
    set zone = $select($isobject(spell): spell.zoneCode, 1: $piece(spellUid, "-", 2))
    quit:zone="" $$$OK
    set was = "moved by " _ actionUid, now = "move undone, " _ actionUid
    &sql(UPDATE BasketOdds_Data.LotSlot SET zoneCode = :zone, reason = :now WHERE reason = :was)
    quit $select(SQLCODE < 0: $$$ERROR($$$SQLError, SQLCODE, $get(%msg)), 1: $$$OK)
}

ClassMethod Cancel(uid As %String, note As %String) As BasketOdds.Data.Action
{
    if '$SYSTEM.Security.Check(..#RESOURCE, "USE") {
        throw ##class(BasketOdds.API.Error).New(403, "Cancelling needs the " _ ..#RESOURCE _ " resource")
    }
    set note = $zstrip(note, "<>W")
    if note = "" {
        throw ##class(BasketOdds.API.Error).New(400, "note must say why it is cancelled")
    }
    set action = ##class(BasketOdds.Data.Action).UidIndexOpen(uid)
    if '$isobject(action) {
        throw ##class(BasketOdds.API.Error).New(404, "No action " _ uid)
    }
    if action.status '= "approved" {
        throw ##class(BasketOdds.API.Error).New(409, "Only an approved action can be cancelled; " _ uid _ " is " _ action.status)
    }
    // The action and its SCO issue change together or not at all.
    tstart
    try {
        $$$ThrowOnError(..Move(action, "cancelled", "Cancelled: " _ note, $username))
        do ##class(BasketOdds.SCO.Order).TakeBack(action)
        $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Close(action.issueUid, "Cancelled in Basket Odds: " _ note, $username, "noLongerValid"))
        tcommit
    } catch ex {
        trollback 1
        throw ex
    }
    do ##class(BasketOdds.SCO.Choice).AskAgain(action.choiceIssue, uid _ " cancelled: " _ note)
    quit action
}

/// Undoes a decision with a new audit row, never by deleting: an approved
/// action is cancelled (its SCO issue closed as no longer valid) and a rejected
/// one is withdrawn, so the suggestion is open again. What SCO already shows
/// (ordered, arrived, done) cannot be undone here: the answer says where.
ClassMethod Undo(uid As %String, note As %String) As BasketOdds.Data.Action
{
    if '$SYSTEM.Security.Check(..#RESOURCE, "USE") {
        throw ##class(BasketOdds.API.Error).New(403, "Undoing needs the " _ ..#RESOURCE _ " resource")
    }
    set note = $zstrip(note, "<>W")
    if note = "" {
        throw ##class(BasketOdds.API.Error).New(400, "note must say why it is undone")
    }
    if $length(note) > 400 {
        throw ##class(BasketOdds.API.Error).New(400, "note is limited to 400 characters")
    }
    set action = ##class(BasketOdds.Data.Action).UidIndexOpen(uid)
    if '$isobject(action) {
        throw ##class(BasketOdds.API.Error).New(404, "No action " _ uid)
    }
    if action.status = "approved" {
        quit ..Cancel(uid, note)
    }
    if (action.kind = "humidity") && (action.status = "done") {
        // A check ticked by mistake: the spell's SCO issue opens again and lots
        // marked moved go back to the zone they were in.
        tstart
        set sc = ..Move(action, "cancelled", "Check undone: " _ note, $username)
        set:$$$ISOK(sc) sc = ##class(BasketOdds.SCO.Issues).Reopen(action.ref, note)
        set:$$$ISOK(sc) sc = ..UnmoveLots(action.ref, action.uid)
        if $$$ISERR(sc) {
            trollback 1
            $$$ThrowStatus(sc)
        }
        tcommit
        do ##class(BasketOdds.SCO.Choice).AskAgain(action.ref, note)
        quit action
    }
    if ((action.kind = "chase") || (action.kind = "task")) && (action.status = "done") {
        // Puts the old ETA back, unless the delivery changed since.
        if (action.kind = "chase") && (action.arriveBy '= "") {
            set ref = action.ref
            &sql(SELECT estimatedTimeOfArrival INTO :now FROM SC_Data.SupplyShipment WHERE uid = :ref)
            if (SQLCODE '= 0) || (##class(BasketOdds.Cube.Fn).Day(now) '= action.arriveBy) {
                throw ##class(BasketOdds.API.Error).New(409, uid _ " cannot be undone: the delivery's ETA in SCO changed since the call")
            }
        }
        set again = ""
        tstart
        set sc = ..Move(action, "cancelled", $select(action.kind = "task": "Ticked off by mistake: ", 1: "Call undone: ") _ note, $username)
        set:$$$ISOK(sc)&&(action.kind="chase")&&(action.arriveBy'="") sc = ..SetEta(action.ref, action.previousDate)
        set:$$$ISOK(sc) sc = ##class(BasketOdds.SCO.Issues).ReopenLate(action.uid, "undone: " _ note)
        if $$$ISOK(sc) && (action.kind = "task") && ($piece($piece(action.ref, "|", 2), ":") = "receive") {
            try {
                if ##class(BasketOdds.SCO.Receipt).Undo(action.uid) {
                    do ..Await(note)
                    set again = ##class(BasketOdds.Engine.Shortage).Settle(action.uid)
                }
            } catch ex {
                trollback 1
                throw ex
            }
        }
        if $$$ISERR(sc) {
            trollback 1
            $$$ThrowStatus(sc)
        }
        tcommit
        // The orders wait again: SCO gives the options again.
        for i = 1:1:$listlength(again) { do ##class(BasketOdds.SCO.Choice).AskAgain($list(again, i), note) }
        quit action
    }
    if action.status = "rejected" {
        if (action.kind = "buy") && (..OpenFor(action.kind, action.ref, action.oddsRun) '= "") {
            throw ##class(BasketOdds.API.Error).New(409, "The same suggestion was approved since as " _ ..OpenFor(action.kind, action.ref, action.oddsRun))
        }
        tstart
        set sc = ..Move(action, "withdrawn", "Rejection withdrawn: " _ note, $username)
        if $$$ISERR(sc) {
            trollback 1
            $$$ThrowStatus(sc)
        }
        tcommit
        do ##class(BasketOdds.SCO.Choice).AskAgain(action.choiceIssue, uid _ " withdrawn: " _ note)
        quit action
    }
    set why = $case(action.status,
        "ordered": "SCO already has purchase order line " _ action.poLineRef _ " for it: change or cancel that line in SCO, and Basket Odds follows.",
        "arrived": "it already arrived in SCO.",
        "done": "SCO already shows it done.",
        : "it was already " _ action.status _ ".")
    throw ##class(BasketOdds.API.Error).New(409, uid _ " cannot be undone: " _ why)
}

/// After a receipt is undone: a request or a purchase that was finished because its delivery had
/// arrived waits for it again, with its SCO issue open.
ClassMethod Await(note As %String)
{
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid FROM BasketOdds_Data.Action WHERE (kind = 'expedite' AND status = 'done') OR (kind = 'buy' AND status = 'arrived')")
    while rs.%Next() {
        set a = ##class(BasketOdds.Data.Action).UidIndexOpen(rs.uid)
        continue:..Arrived(a)'=""
        $$$ThrowOnError(..Move(a, $select(a.kind = "buy": "ordered", 1: "approved"), $extract("The delivery is awaited again: " _ note, 1, 500), $username))
        $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Reopen(a.issueUid, "the delivery is awaited again"))
    }
}

/// The day the delivery a request or a purchase waits for arrived, or "".
ClassMethod Arrived(a As BasketOdds.Data.Action) As %Date
{
    set type = $select(a.kind = "buy": "line", 1: $piece(a.ref, "|")), ref = $select(a.kind = "buy": a.poLineRef, 1: $piece(a.ref, "|", 2, *)), day = ""
    if type = "transit" {
        &sql(SELECT CAST(actualTimeOfArrival AS DATE) INTO :day FROM SC_Data.SupplyShipment WHERE uid = :ref)
        quit $select(SQLCODE = 0: day, 1: "")
    }
    set want = ..LineQty(ref)
    quit $select((want '= "") && (..Received(ref) >= want): ##class(BasketOdds.Config).AsOf(), 1: "")
}

/// uid of the newest rejection still standing for a suggestion, or "".
ClassMethod RejectedFor(kind As %String, ref As %String, oddsRun As %String) As %String
{
    set sql = "SELECT TOP 1 uid FROM BasketOdds_Data.Action WHERE kind = ? AND ref = ? AND status = 'rejected'"
    set:oddsRun'="" sql = sql _ " AND oddsRun = " _ +oddsRun
    set rs = ##class(BasketOdds.API.SQL).Run(sql _ " ORDER BY ID DESC", kind, ref)
    quit $select(rs.%Next(): rs.uid, 1: "")
}

/// Looks at SCO and moves every open action that SCO shows done. Returns the
/// number of actions moved.
ClassMethod Reconcile() As %Integer
{
    set moved = 0
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid FROM BasketOdds_Data.Action WHERE status IN ('approved', 'ordered') ORDER BY ID")
    while rs.%Next() {
        set action = ##class(BasketOdds.Data.Action).UidIndexOpen(rs.uid)
        set before = action.status
        set sc = ..ReconcileOne(action)
        if $$$ISERR(sc) {
            do ##class(%SYS.System).WriteToConsoleLog("Basket Odds reconcile " _ rs.uid _ ": " _ $SYSTEM.Status.GetErrorText(sc))
        }
        set:action.status'=before moved = moved + 1
    }
    quit moved
}

ClassMethod ReconcileOne(action As BasketOdds.Data.Action) As %Status
{
    set asOf = ##class(BasketOdds.Config).AsOf()
    if (action.kind = "buy") && (action.status = "approved") && (action.poLineRef '= "") {
        // Placed by this app: from the morning after its day the order counts, and the approval no more.
        set line = action.poLineRef, (day, qty, po) = ""
        &sql(SELECT CAST(p.orderPlacedDate AS DATE), l.quantity, p.uid INTO :day, :qty, :po FROM SC_Data.PurchaseOrderLine l JOIN SC_Data.PurchaseOrder p ON p.uid = l.purchaseOrderId WHERE l.uid = :line)
        if SQLCODE = 100 {
            quit ..Finish(action, "cancelled", "Purchase order line " _ line _ " was taken out of SCO.")
        }
        quit:(SQLCODE'=0)||(day>asOf) $$$OK
        quit ..Move(action, "ordered", "Counted from SCO now: purchase order " _ po _ ", " _ qty _ " units.", ..#SYSTEMUSER)
    }
    if (action.kind = "buy") && (action.status = "approved") {
        // A purchase order line for the same supplier and part, created in SCO
        // after the approval and not already matched to another action; the
        // closest quantity wins.
        set sql = "SELECT TOP 1 %EXACT(l.uid) AS line, l.quantity, %EXACT(p.uid) AS po FROM SC_Data.PurchaseOrderLine l "
            _ "JOIN SC_Data.PurchaseOrder p ON p.uid = l.purchaseOrderId "
            _ "WHERE p.supplierId = ? AND l.productId = ? AND p.recordCreatedTime >= ? "
            _ "AND l.uid NOT IN (SELECT poLineRef FROM BasketOdds_Data.Action WHERE poLineRef IS NOT NULL) "
            _ "ORDER BY ABS(l.quantity - ?)"
        set rs = ##class(BasketOdds.API.SQL).Run(sql, action.supplierId, action.partId, action.decidedAt, action.units)
        if rs.%Next() {
            set action.poLineRef = rs.line
            quit ..Move(action, "ordered", "Ordered in SCO: purchase order " _ rs.po _ ", line " _ rs.line _ ", " _ rs.quantity _ " units.", ..#SYSTEMUSER)
        }
        quit $$$OK
    }
    if (action.kind = "buy") && (action.status = "ordered") {
        set got = ..Received(action.poLineRef), want = ..LineQty(action.poLineRef)
        if (want '= "") && (got >= want) {
            set note = "Arrived: " _ got _ " units received in full on purchase order line " _ action.poLineRef _ "."
            quit ..Finish(action, "arrived", note)
        }
        quit $$$OK
    }
    if action.kind = "reduce" {
        set want = ..LineQty(action.ref)
        if (want = "") || ((want - ..Shipped(action.ref)) <= action.keepUnits) {
            quit ..Finish(action, "done", "Done in SCO: the purchase order line now has " _ $select(want = "": "been removed", 1: (want - ..Shipped(action.ref)) _ " units left to come") _ ".")
        }
        quit $$$OK
    }
    if action.kind = "expedite" {
        set arrived = ..Arrived(action)
        if arrived '= "" {
            quit ..Finish(action, "done", "Delivered on " _ $zdate(arrived, 3) _ $select(arrived <= action.arriveBy: ", on or before ", 1: ", after ") _ "the day asked (" _ $zdate(action.arriveBy, 3) _ ").")
        }
        quit $$$OK
    }
    if action.kind = "discard" {
        set lot = action.ref
        &sql(SELECT quantity INTO :qty FROM SC_Data.ProductInventory WHERE uid = :lot)
        if (SQLCODE '= 0) || (qty <= 0) {
            quit ..Finish(action, "done", "Done in SCO: the lot is no longer in stock.")
        }
    }
    quit $$$OK
}

/// Builds an action from a suggestion of the newest odds run (or SCO data
/// for discard and humidity). Throws 404 when there is no such suggestion.
ClassMethod FromSuggestion(kind As %String, ref As %String, supplierGiven As %Boolean = 0) As BasketOdds.Data.Action
{
    set runId = ##class(BasketOdds.Engine.Odds).LatestRun()
    set asOf = ##class(BasketOdds.Config).AsOf()
    set a = ##class(BasketOdds.Data.Action).%New()
    set a.kind = kind, a.oddsRun = runId, a.ref = ref
    set found = 0
    if kind = "buy" {
        set part = $piece(ref, "|"), line = +$piece(ref, "|", 2)
        &sql(SELECT supplierId, units, orderBy, arriveBy, value INTO :sup, :units, :by, :arrive, :value
             FROM BasketOdds_Data.BuyLine WHERE oddsRun = :runId AND partId = :part AND lineNo = :line)
        if SQLCODE = 0 {
            if (sup = "") && 'supplierGiven {
                throw ##class(BasketOdds.API.Error).New(409, "No supplier has delivered " _ part _ " before: find a source first")
            }
            set found = 1, a.supplierId = sup, a.partId = part, a.units = units, a.orderBy = by, a.arriveBy = arrive
            set a.value = value, a.ref = part _ "|" _ line
            set a.effect = ..PlanEffect(runId)
        }
    } elseif kind = "reduce" {
        &sql(SELECT supplierId, partId, cutUnits, keepUnits, value INTO :sup, :part, :cut, :keep, :value
             FROM BasketOdds_Data.BuyCut WHERE oddsRun = :runId AND orderLineRef = :ref)
        if SQLCODE = 0 {
            set found = 1, a.supplierId = sup, a.partId = part, a.units = cut, a.keepUnits = keep, a.value = value
            set a.effect = "In 9 futures out of 10 at least " _ cut _ " units of this line expire before any basket can use them; no basket is lost by the cut."
        }
    } elseif kind = "expedite" {
        &sql(SELECT deliveryKind, supplierId, partId, units, plannedDay, gainBaskets, gainOrders
             INTO :dk, :sup, :part, :units, :planned, :gain, :gainOrders
             FROM BasketOdds_Data.ExpediteOption WHERE oddsRun = :runId AND deliveryRef = :ref)
        if SQLCODE = 0 {
            set found = 1, a.ref = dk _ "|" _ ref, a.supplierId = sup, a.partId = part, a.units = units
            set a.arriveBy = $select(planned < asOf: asOf + 1, 1: planned)
            set a.effect = "Measured: +" _ gain _ " baskets and +" _ gainOrders _ " orders on time if it arrives by the planned day."
        } else {
            // The delivery store orders wait for on the next shipping day (BasketOdds.Engine.Shortage).
            &sql(SELECT TOP 1 partId, callSupplier, callUnits, shipDay, units, orders, baskets INTO :part, :sup, :units, :planned, :need, :waits, :gain
                 FROM BasketOdds_Data.Shortage WHERE oddsRun = :runId AND callShipment = :ref)
            if SQLCODE = 0 {
                set found = 1, a.ref = "transit|" _ ref, a.supplierId = sup, a.partId = part, a.units = units, a.arriveBy = planned
                set a.effect = "Counted: " _ waits _ " store orders (" _ gain _ " baskets) wait for " _ need _ " of its " _ units _ " units and can ship on " _ $zdate(planned, 3) _ " if it arrives by then."
            }
        }
    } elseif kind = "discard" {
        &sql(SELECT productId, quantity, expirationDate INTO :part, :qty, :exp FROM SC_Data.ProductInventory WHERE uid = :ref)
        if (SQLCODE = 0) && (qty > 0) && (##class(BasketOdds.Cube.Fn).Day(exp) < asOf) {
            set found = 1, a.partId = part, a.units = qty
            &sql(SELECT unitCost INTO :cost FROM BasketOdds_Data.ShelfLoss WHERE oddsRun = :runId AND partId = :part)
            set:SQLCODE=0 a.value = $fnumber(qty * cost, "", 2)
            set a.effect = "Expired on " _ $zdate(##class(BasketOdds.Cube.Fn).Day(exp), 3) _ ": still counted as stock in SCO."
        }
    } elseif kind = "task" {
        // A line of the day's list: the working day it belongs to and which line.
        set day = $zdateh($piece(ref, "|"), 3, , , , , , , ""), what = $piece(ref, "|", 2)
        if (day '= "") && (day > asOf) && (day <= (asOf + 7)) && (",receive,pick,calls,expired,kits," [ ("," _ what _ ",")) && ($length(ref, "|") = 2) && (what '= "") {
            set found = 1, a.arriveBy = day
            set a.effect = $case(what, "receive": "Deliveries received at the dock", "pick": "Store orders picked from the pick list",
                "calls": "Suppliers with late deliveries called", "expired": "Expired lots pulled off the shelf",
                : "Short-dated lots moved to the kit bench") _ " for " _ $zdate(day, 3) _ "."
        } elseif (day '= "") && (day > asOf) && (day <= (asOf + 7)) && ($length(ref, "|") = 2) && ($piece(what, ":") = "receive") {
            // One delivery of the dock list, ticked as it comes in: it must be an SCO delivery.
            set ship = $piece(what, ":", 2)
            &sql(SELECT supplierId INTO :sup FROM SC_Data.SupplyShipment WHERE uid = :ship)
            if (ship '= "") && (SQLCODE = 0) {
                set found = 1, a.arriveBy = day, a.supplierId = sup
                // Named as Sam reads it on the dock list: supplier and purchase orders.
                &sql(SELECT name INTO :supName FROM SC_Data.Supplier WHERE uid = :sup)
                set:SQLCODE'=0 supName = sup
                set pos = "", rs = ##class(BasketOdds.API.SQL).Run("SELECT DISTINCT purchaseOrderId FROM SC_Data.SupplyShipmentLine WHERE supplyShipmentId = ? AND purchaseOrderId IS NOT NULL", ship)
                while rs.%Next() { set pos = pos _ $select(pos = "": "", 1: ", ") _ "PO " _ $zconvert($extract(rs.purchaseOrderId, 1, 8), "L") }
                set a.effect = "Delivery from " _ supName _ $select(pos '= "": " (" _ pos _ ")", 1: "") _ " received at the dock for " _ $zdate(day, 3) _ "."
            }
        }
    } elseif kind = "chase" {
        &sql(SELECT supplierId, estimatedTimeOfArrival, committedTimeOfArrival, actualTimeOfArrival INTO :sup, :eta, :com, :act
             FROM SC_Data.SupplyShipment WHERE uid = :ref)
        if (SQLCODE = 0) && (act '= "") && (##class(BasketOdds.Cube.Fn).Day(act) > asOf) {
            throw ##class(BasketOdds.API.Error).New(409, "SCO already shows this delivery as received on " _ $extract(act, 1, 10))
        }
        if (SQLCODE = 0) && (act = "") {
            &sql(SELECT SUM(quantityShipped) INTO :units FROM SC_Data.SupplyShipmentLine WHERE supplyShipmentId = :ref)
            set found = 1, a.supplierId = sup, a.units = +$get(units), a.previousDate = ##class(BasketOdds.Cube.Fn).Day(eta)
            set comDay = ##class(BasketOdds.Cube.Fn).Day(com)
            set a.effect = "Committed for " _ $select(comDay = "": "no day", 1: $zdate(comDay, 3)) _ ", ETA in SCO " _ $select(a.previousDate = "": "none", 1: $zdate(a.previousDate, 3)) _ "."
        }
    } elseif kind = "humidity" {
        set spell = ##class(BasketOdds.Data.HumiditySpell).UidIndexOpen(ref)
        if $isobject(spell) {
            set found = 1, a.units = spell.units
            // What the forecast measured for the spell when Sam decided, not the advice again (the lot count is the app's, by the day on screen).
            set a.effect = "Measured: up to " _ spell.peakHumidity _ "% humidity, " _ spell.hours _ " h above " _ spell.warnAbove _ "%, against the " _ spell.criticalAbove _ "% action limit for " _ $zconvert(spell.limitCategory, "L") _ "."
        }
    }
    if 'found {
        throw ##class(BasketOdds.API.Error).New(404, "No " _ kind _ " suggestion " _ ref _ " in the newest run")
    }
    quit a
}

/// A purchase the run did not suggest: item, supplier, units, orderBy.
ClassMethod Planned(change As %DynamicObject) As BasketOdds.Data.Action
{
    if '$isobject(change) {
        throw ##class(BasketOdds.API.Error).New(400, "A new purchase needs item, supplier and units")
    }
    set item = $zconvert($zstrip(change.item, "<>W"), "U"), supplier = $zstrip(change.supplier, "<>W")
    set day = ##class(BasketOdds.Engine.Purchase).Validate(item, supplier, change.units, $zstrip(change.orderBy, "<>W"))
    set a = ##class(BasketOdds.Data.Action).%New()
    set a.kind = "buy", a.origin = "planned", a.oddsRun = ##class(BasketOdds.Engine.Odds).LatestRun()
    set a.partId = item, a.supplierId = supplier, a.units = +change.units, a.orderBy = day
    // A purchase approved with a promised order was already measured by the promise check
    // (BasketOdds.Engine.Promises); the REST layer never passes "measured".
    if $isobject(change.measured) {
        set a.effect = $extract(change.measured.effect, 1, 500), a.value = change.measured.value
        set a.arriveBy = $zdateh(change.measured.arriveBy90, 3, , , , , , , "")
    } else {
        do ..Measured(a)
    }
    quit a
}

/// A suggested purchase with another quantity, supplier or order day. What
/// the run suggested is kept in suggested, and the change in the audit trail.
ClassMethod Adjust(a As BasketOdds.Data.Action, change As %DynamicObject)
{
    set units = $select(change.units '= "": change.units, 1: a.units)
    set supplier = $select(change.supplier '= "": $zstrip(change.supplier, "<>W"), 1: a.supplierId)
    // An order-by day already past means "order today", as the buy plan shows it.
    set asOf = ##class(BasketOdds.Config).AsOf()
    set sugDay = $select(a.orderBy = "": asOf, a.orderBy < asOf: asOf, 1: a.orderBy)
    set orderBy = $select(change.orderBy '= "": change.orderBy, 1: $zdate(sugDay, 3))
    set day = ##class(BasketOdds.Engine.Purchase).Validate(a.partId, supplier, units, orderBy)
    if (+units = a.units) && (supplier = a.supplierId) && (day = sugDay) {
        set a.origin = "suggested"
        quit
    }
    set a.suggested = a.units _ "|" _ a.supplierId _ "|" _ $select(a.orderBy = "": "", 1: $zdate(a.orderBy, 3))
    set a.origin = "adjusted", a.units = +units, a.supplierId = supplier, a.orderBy = day
    do ..Measured(a)
}

/// Measures a shaped purchase in the simulation: effect, value, arrival day.
ClassMethod Measured(a As BasketOdds.Data.Action)
{
    set p = ##class(BasketOdds.Engine.Purchase).Measure(a.partId, a.supplierId, a.units, a.orderBy)
    set a.effect = p.effect, a.value = p.value
    set a.arriveBy = $zdateh(p.arriveBy90, 3)
}

/// The audit note of the first event: what the planner changed, then the note.
ClassMethod ChangeNote(a As BasketOdds.Data.Action, note As %String) As %String
{
    if a.origin = "planned" {
        quit $extract("Not suggested by the run: " _ a.units _ " units of " _ a.partId _ " from " _ a.supplierId _ ", order by " _ $zdate(a.orderBy, 3) _ "." _ $select(note = "": "", 1: " " _ note), 1, 500)
    }
    if (a.kind = "chase") && (a.arriveBy '= "") {
        quit $extract("ETA " _ $select(a.previousDate = "": "none", 1: $zdate(a.previousDate, 3)) _ " -> " _ $zdate(a.arriveBy, 3) _ ". " _ note, 1, 500)
    }
    quit:a.origin'="adjusted" note
    set was = $listfromstring(a.suggested, "|"), changes = ""
    set:$list(was, 1)'=a.units changes = changes _ $listbuild("units " _ $list(was, 1) _ " -> " _ a.units)
    set:$list(was, 2)'=a.supplierId changes = changes _ $listbuild("supplier " _ $list(was, 2) _ " -> " _ a.supplierId)
    set:$list(was, 3)'=$zdate(a.orderBy, 3) changes = changes _ $listbuild("order by " _ $select($list(was, 3) = "": "none", 1: $list(was, 3)) _ " -> " _ $zdate(a.orderBy, 3))
    quit $extract("Adjusted: " _ $listtostring(changes, ", ") _ "." _ $select(note = "": "", 1: " " _ note), 1, 500)
}

/// The measured effect of the whole buy plan of a run, in one sentence.
ClassMethod PlanEffect(runId As %Integer) As %String
{
    set check = ##class(%DynamicObject).%FromJSON(##class(BasketOdds.Data.OddsRun).%OpenId(runId).buyCheck)
    // Whole baskets, and the loss as a difference: the same numbers, written the same way, as on the screens.
    quit "The whole buy plan of run " _ runId _ ", measured: " _ $fnumber(check.now.basketsOnTime, ",", 0) _ " baskets on time as things are, "
        _ $fnumber(check.withBuys.basketsOnTime, ",", 0) _ " with the purchases; with the cuts too, $" _ $fnumber(check.now.expiredValue - check.withBoth.expiredValue, ",", 0)
        _ " less stock lost to expiry."
}

/// uid of an open action (approved or ordered) on the same thing, or "".
ClassMethod OpenFor(kind As %String, ref As %String, oddsRun As %String) As %String
{
    set sql = "SELECT uid FROM BasketOdds_Data.Action WHERE kind = ? AND ref = ? AND status IN ('approved', 'ordered', 'done')"
    set:(kind'="humidity")&&(kind'="task") sql = "SELECT uid FROM BasketOdds_Data.Action WHERE kind = ? AND ref = ? AND status IN ('approved', 'ordered')"
    set:oddsRun'="" sql = sql _ " AND oddsRun = " _ +oddsRun
    set rs = ##class(BasketOdds.API.SQL).Run(sql, kind, ref)
    quit $select(rs.%Next(): rs.uid, 1: "")
}

ClassMethod NewUid(kind As %String) As %String
{
    quit "BO-" _ $zconvert(kind, "U") _ "-" _ $translate($justify($increment(^BasketOdds.ActionId), 5), " ", "0")
}

ClassMethod Move(action As BasketOdds.Data.Action, to As %String, note As %String, user As %String) As %Status
{
    set from = action.status
    set action.status = to, action.updatedAt = $zdatetime($horolog, 3)
    set sc = action.%Save()
    quit:$$$ISERR(sc) sc
    quit ..Event(action, from, to, note, user)
}

/// Moves to the final status and closes the SCO issue with the result.
ClassMethod Finish(action As BasketOdds.Data.Action, to As %String, note As %String) As %Status
{
    tstart
    set sc = ..Move(action, to, note, ..#SYSTEMUSER)
    set:$$$ISOK(sc) sc = ##class(BasketOdds.SCO.Issues).Close(action.issueUid, note, action.decidedBy)
    if $$$ISOK(sc) {
        tcommit
    } else {
        trollback 1
    }
    quit sc
}

ClassMethod Event(action As BasketOdds.Data.Action, from As %String, to As %String, note As %String, user As %String) As %Status
{
    set e = ##class(BasketOdds.Data.ActionEvent).%New()
    set e.actionUid = action.uid, e.eventAt = $zdatetime($horolog, 3), e.asOf = ##class(BasketOdds.Config).AsOf()
    set e.byUser = user, e.fromStatus = from, e.toStatus = to, e.note = $extract(note, 1, 500)
    quit e.%Save()
}

/// The SCO issue for an approved action. SCO keeps description to 128 and
/// issueData to 512 characters; the full record is the Action row.
ClassMethod Issue(a As BasketOdds.Data.Action) As %DynamicObject
{
    set asOf = ##class(BasketOdds.Config).AsOf(), ctx = "BasketOdds.SCO.AnalysisContext"
    // Names and readable days, as in the other Basket Odds issues; ids stay in issueData.
    set part = $classmethod(ctx, "Name", "Product", a.partId), sup = $classmethod(ctx, "Name", "Supplier", a.supplierId)
    if a.kind = "buy" {
        set text = "Buy " _ $fnumber(a.units, ",", 0) _ " " _ part _ " from " _ sup _ ": order by "
            _ $classmethod(ctx, "Day", $zdate(a.orderBy, 3)) _ ", arrive by " _ $classmethod(ctx, "Day", $zdate(a.arriveBy, 3))
        set due = a.orderBy
    } elseif a.kind = "reduce" {
        set text = "Reduce PO line of " _ part _ " with " _ sup _ " to " _ $fnumber(a.keepUnits, ",", 0)
            _ " units (cut " _ $fnumber(a.units, ",", 0) _ ", would expire)"
        set due = asOf
    } elseif a.kind = "expedite" {
        set text = "Ask " _ sup _ " to deliver " _ $fnumber(a.units, ",", 0) _ " " _ part _ " by " _ $classmethod(ctx, "Day", $zdate(a.arriveBy, 3))
        set due = a.arriveBy
    } else {
        set text = "Discard expired lot of " _ part _ " (" _ $fnumber(a.units, ",", 0) _ " units) and take it out of stock"
        set due = asOf
    }
    set data = {"action": (a.kind), "origin": (a.origin), "part": (a.partId), "supplier": (a.supplierId), "units": (a.units),
        "keep": (a.keepUnits), "orderBy": ($select(a.orderBy = "": "", 1: $zdate(a.orderBy, 3))),
        "arriveBy": ($select(a.arriveBy = "": "", 1: $zdate(a.arriveBy, 3))), "value": (+a.value),
        "approvedBy": (a.decidedBy), "ref": ($extract(a.ref, 1, 80)), "record": "BasketOdds_Data.Action"}.%ToJSON()
    quit {
        "uid": (a.uid),
        "description": ($extract(text, 1, 128)),
        "triggerType": "API",
        "triggerObjectId": "BasketOdds.Engine.Actions",
        "impactedObjectType": "Product",
        "impactedObjectId": (a.partId),
        "status": "open",
        "severity": ($select(a.kind = "expedite": 2, 1: 3)),
        "urgency": ($select(due - asOf <= 1: 1, due - asOf <= 7: 2, 1: 3)),
        "issueData": ($extract(data, 1, 512))
    }
}

ClassMethod LineQty(line As %String) As %Integer
{
    &sql(SELECT quantity INTO :q FROM SC_Data.PurchaseOrderLine WHERE uid = :line)
    quit $select(SQLCODE = 0: +q, 1: "")
}

/// Units of a purchase order line shipped by the supplier.
ClassMethod Shipped(line As %String) As %Integer
{
    &sql(SELECT ISNULL(SUM(quantityShipped), 0) INTO :q FROM SC_Data.SupplyShipmentLine WHERE purchaseOrderLineId = :line)
    quit +$get(q)
}

/// Units of a purchase order line in shipments that have arrived.
ClassMethod Received(line As %String) As %Integer
{
    &sql(SELECT ISNULL(SUM(l.quantityShipped), 0) INTO :q FROM SC_Data.SupplyShipmentLine l
         JOIN SC_Data.SupplyShipment s ON s.uid = l.supplyShipmentId
         WHERE l.purchaseOrderLineId = :line AND s.actualTimeOfArrival IS NOT NULL)
    quit +$get(q)
}

}
