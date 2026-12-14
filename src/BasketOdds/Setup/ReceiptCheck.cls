/// Check of receiving a delivery at the dock (BasketOdds.SCO.Receipt), inside a transaction that is
/// rolled back:
///   1. the delivery store orders wait for is received: SCO shows it delivered that day, one lot of
///      stock per line with its units, the issue of the shortage closed when it brings enough;
///   2. the app's numbers stay on the business date: every figure of the board is the same before
///      and after, only the delivery, its issue and History change; read as of the day it arrived,
///      the simulation's stock has exactly its units more;
///   3. refused: receiving it twice, logging a call about it, an expiry day before its arrival;
///   4. undone, its lots leave SCO's stock, it is on the road again and the issue opens again;
///      once stock of it was used, undoing is refused;
///   5. the whole dock ticked off receives every delivery listed, with the day of the label.
Class BasketOdds.Setup.ReceiptCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK, errors = "", path = ##class(BasketOdds.Humidity.Model).PythonPath(), asOf = ##class(BasketOdds.Config).AsOf()
    set day = ##class(BasketOdds.SCO.AnalysisContext).ShipDay(asOf), task = $zdate(day, 3) _ "|receive"
    tstart
    try {
        set (ship, issue, need) = "", run = ##class(BasketOdds.Engine.Odds).LatestRun()
        &sql(SELECT TOP 1 uid, callShipment, units INTO :issue, :ship, :need FROM BasketOdds_Data.Shortage WHERE oddsRun = :run AND callShipment IS NOT NULL ORDER BY orders DESC)
        // No order waits for a delivery in this data: any delivery on the road will do.
        if ship = "" { &sql(SELECT TOP 1 uid INTO :ship FROM SC_Data.SupplyShipment WHERE status = 'SHIPPED' ORDER BY uid) }
        if ship = "" $$$ThrowStatus($$$ERROR($$$GeneralError, "Receipt check: no delivery on the road"))
        &sql(SELECT COUNT(*), SUM(quantityShipped), MIN(productId) INTO :lines, :units, :part FROM SC_Data.SupplyShipmentLine WHERE supplyShipmentId = :ship)
        &sql(SELECT SUM(quantityShipped) INTO :ofPart FROM SC_Data.SupplyShipmentLine WHERE supplyShipmentId = :ship AND productId = :part)
        set ref = task _ ":" _ ship, before = ..Figures(ship), stock = ..OnHand(path, asOf, part), stockThen = ..OnHand(path, day, part), rows = ..Rows()

        // 1. Received.
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("task", ref, "approve", "", .got))
        set uid = got.uid
        &sql(SELECT status, CAST(actualTimeOfArrival AS DATE) INTO :status, :arrived FROM SC_Data.SupplyShipment WHERE uid = :ship)
        set:(status'="Delivered")||(arrived'=day) errors = errors _ $listbuild("received as " _ status _ " on " _ $zdate(arrived, 3))
        &sql(SELECT COUNT(*), SUM(quantity) INTO :lots, :in FROM SC_Data.ProductInventory WHERE uid IN (SELECT 'BO-RCV-' || uid FROM SC_Data.SupplyShipmentLine WHERE supplyShipmentId = :ship))
        set:(lots'=lines)||(in'=units) errors = errors _ $listbuild("stock got " _ lots _ " lots and " _ in _ " units for " _ lines _ " lines of " _ units)
        if issue '= "" {
            set enough = (##class(BasketOdds.Engine.Shortage).Received(##class(BasketOdds.Engine.Shortage).Open(issue)) >= need)
            set:(..Status(issue)="closed")'=enough errors = errors _ $listbuild("the shortage issue is " _ ..Status(issue) _ " after the receipt")
        }

        // 2. The day's figures stand, the next morning counts it.
        set diff = ..Diff(before, ..Figures(ship))
        set:diff'="" errors = errors _ $listbuild("the receipt changed " _ diff)
        set:..OnHand(path, asOf, part)'=stock errors = errors _ $listbuild("the simulation's stock moved on the business date")
        set more = ..OnHand(path, day, part) - stockThen
        set:more'=ofPart errors = errors _ $listbuild("the next run sees " _ more _ " units more, not " _ ofPart)

        // 3. Refused.
        set refused = ..Refused("task", ref, "", "", 409) + ..Refused("task", task, "", {"shipments": [(ship)]}, 409) + ..Refused("chase", ship, "check", "", 409)
        set other = ""
        &sql(SELECT TOP 1 s.uid, l.productId INTO :other, :item FROM SC_Data.SupplyShipment s JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId = s.uid WHERE s.status = 'SHIPPED' ORDER BY s.uid)
        set expires = {}
        if other '= "" {
            do expires.%Set(item, $zdate(day, 3))
            set refused = refused + ..Refused("task", task _ ":" _ other, "", {"expires": (expires)}, 400)
        }
        set:refused'=(3+(other'="")) errors = errors _ $listbuild(refused _ " of " _ (3 + (other '= "")) _ " wrong receipts refused")

        // 4. Undone; and not once its stock was used. Each request of the app reads the decision again, so does this.
        kill got
        tstart
        &sql(UPDATE SC_Data.ProductInventory SET quantity = quantity - 1 WHERE uid IN (SELECT 'BO-RCV-' || uid FROM SC_Data.SupplyShipmentLine WHERE supplyShipmentId = :ship))
        set stopped = 0
        try {
            do ##class(BasketOdds.Engine.Actions).Undo(uid, "check: stock used")
        } catch ex {
            set stopped = ex.%IsA("BasketOdds.API.Error") && (ex.HttpStatus = 409)
        }
        trollback 1
        set:'stopped errors = errors _ $listbuild("undone although its stock was used")
        do ##class(BasketOdds.Engine.Actions).Undo(uid, "check: not at the dock")
        set arrived = "x"
        &sql(SELECT status, actualTimeOfArrival INTO :status, :arrived FROM SC_Data.SupplyShipment WHERE uid = :ship)
        set:(status'="Shipped")||(arrived'="")||(..Rows()'=rows) errors = errors _ $listbuild("undone as " _ status _ " " _ arrived _ ", stock rows " _ ..Rows() _ " of " _ rows)
        set:(issue'="")&&(..Status(issue)="closed") errors = errors _ $listbuild("the shortage issue stayed closed after the undo")

        // 5. The whole dock, one label read.
        if other '= "" {
            do expires.%Set(item, $zdate(day + 99, 3))
            set ships = [(ship)]
            do:other'=ship ships.%Push(other)
            $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("task", task, "approve", "check", .dock, {"shipments": (ships), "expires": (expires)}))
            &sql(SELECT COUNT(*) INTO :n FROM SC_Data.SupplyShipment WHERE status = 'DELIVERED' AND CAST(actualTimeOfArrival AS DATE) > :asOf)
            &sql(SELECT COUNT(*) INTO :label FROM SC_Data.ProductInventory WHERE CAST(storageDate AS DATE) > :asOf AND productId = :item AND CAST(expirationDate AS DATE) = :day + 99)
            set:(n'=ships.%Size())||(label<1) errors = errors _ $listbuild("the whole dock received " _ n _ " of " _ ships.%Size() _ " deliveries, " _ label _ " lots with the day of the label")
        }
    } catch ex {
        set sc = ex.AsStatus()
        set:ex.%IsA("BasketOdds.API.Error") sc = $$$ERROR($$$GeneralError, ex.HttpStatus _ " " _ ex.Name)
    }
    trollback
    quit:$$$ISERR(sc) sc
    quit:errors'="" $$$ERROR($$$GeneralError, "Receipt check: " _ $listtostring(errors, "; "))
    write "Receipt check: ", units, " units received in SCO as ", lots, " lot(s)", $select(issue = "": "", 1: ", the shortage issue followed"),
        "; figures of ", $zdate(asOf, 3), " unchanged, the run of ", $zdate(day, 3), " counts them; ", refused, " wrong receipts refused; undone", !
    quit $$$OK
}

ClassMethod Refused(kind As %String, ref As %String, note As %String, change As %DynamicObject, status As %Integer) As %Boolean
{
    try {
        set sc = ##class(BasketOdds.Engine.Actions).Decide(kind, ref, "approve", note, .a, change), ok = 0
    } catch ex {
        set ok = ex.%IsA("BasketOdds.API.Error") && (ex.HttpStatus = status)
    }
    quit ok
}

ClassMethod Rows() As %Integer
{
    &sql(SELECT COUNT(*) INTO :n FROM SC_Data.ProductInventory)
    quit n
}

ClassMethod Status(issue As %String) As %String
{
    &sql(SELECT status INTO :s FROM SC_Data.Issue WHERE uid = :issue)
    quit $zconvert($get(s), "L")
}

/// The board without what a receipt is meant to change: the delivery itself, issues and decisions.
ClassMethod Figures(ship As %String) As %DynamicObject
{
    set board = ##class(%DynamicObject).%FromJSON(##class(BasketOdds.API.Board).Report())
    for key = "issues", "offers", "decided" { do board.%Remove(key) }
    set it = board.inbound.%GetIterator()
    while it.%GetNext(, .x) {
        if x.shipment = ship { for key = "received", "newLots", "status", "lastCall" { do x.%Remove(key) } }
    }
    quit board
}

/// Names of the parts of the board that differ.
ClassMethod Diff(a As %DynamicObject, b As %DynamicObject) As %String
{
    set out = "", it = a.%GetIterator()
    while it.%GetNext(.key, .value) {
        set x = ##class(%Stream.TmpCharacter).%New(), y = ##class(%Stream.TmpCharacter).%New(), other = b.%Get(key)
        if $isobject(value) { do value.%ToJSON(x) } else { do x.Write(value) }
        if $isobject(other) { do other.%ToJSON(y) } else { do y.Write(other) }
        do x.Rewind(), y.Rewind()
        if $SYSTEM.Encryption.SHA1HashStream(x) '= $SYSTEM.Encryption.SHA1HashStream(y) { set out = out _ $select(out = "": "", 1: ", ") _ key }
    }
    quit out
}

/// Units of a part in stock for the simulation of a day.
ClassMethod OnHand(pythonPath As %String, asOf As %Date, part As %String) As %Integer [ Language = python ]
{
    import sys
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    from basketodds.source import build_snapshot
    from basketodds.store import from_horolog

    def query(sql, *params):
        return list(iris.sql.exec(sql, *params))

    day = from_horolog(asOf)
    return sum(qty for p, expires, qty in build_snapshot(query, day, day + 60, with_plan=False)["lots"] if p == part)
}

}
