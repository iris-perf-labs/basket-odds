/// Receives a supply shipment in SCO when it is marked as here at the dock, through the SCO Data
/// API (SC.Core.API.Data), the same path the SCO UI and REST clients use: the shipment becomes
/// Delivered with its day of arrival, and each of its lines becomes a lot of SCO stock. Undo
/// deletes those lots and puts the shipment back on the road, unless stock has left them since.
///
/// The numbers of the app stand on the business date (BasketOdds.Config.AsOf): what is received
/// after it is in SCO at once, frees the store orders that wait for it and closes their SCO issue,
/// and joins the simulation's stock in the next morning's run.
Class BasketOdds.SCO.Receipt
{

/// A received lot's uid is this and the uid of its supply shipment line (also in board.py).
Parameter LOT = "BO-RCV-";

/// What marks the shipment as received here, with the uid of the decision.
Parameter NOTE = "Received in Basket Odds, ";

/// Receives one shipment on a day, as part of the decision byUid. expires(part) = day read from the
/// label; without it a lot gets the life of the freshest lot of the part in stock, as the simulation
/// assumes. Returns the lots as JSON. Call it inside a transaction.
ClassMethod Receive(ship As %String, day As %Date, byUid As %String, expires As %DynamicObject = "") As %DynamicArray
{
    // Two people receiving the same delivery at once: the second waits for the first. Kept to the end of the transaction.
    lock +^BasketOdds.Receiving(ship):10
    if '$test { throw ##class(BasketOdds.API.Error).New(409, "Someone else is receiving this delivery right now") }
    lock -^BasketOdds.Receiving(ship)
    set (status, arrived, site) = ""
    &sql(SELECT %EXACT(status), actualTimeOfArrival, destinationLocationId INTO :status, :arrived, :site FROM SC_Data.SupplyShipment WHERE uid = :ship)
    if SQLCODE '= 0 { throw ##class(BasketOdds.API.Error).New(404, "No SCO delivery " _ ship) }
    if arrived '= "" { throw ##class(BasketOdds.API.Error).New(409, "SCO already shows this delivery as received on " _ $extract(arrived, 1, 10)) }
    set at = $zdate(day, 3) _ "T" _ $ztime($piece($horolog, ",", 2), 1) _ "Z", lots = []
    do ..Api("SupplyShipmentApiImpl", "UpdateSupplyShipment", ship, {"status": "Delivered", "actualTimeOfArrival": (at), "statusMessage": (..#NOTE _ byUid)})
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, lineNumber, productId, quantityShipped, unitOfMeasure FROM SC_Data.SupplyShipmentLine WHERE supplyShipmentId = ? ORDER BY lineNumber", ship)
    if rs.%SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message)) }
    while rs.%Next() {
        continue:(rs.quantityShipped<=0)
        set label = $select($isobject(expires): expires.%Get(rs.productId), 1: "")
        if label '= "" {
            set exp = $zdateh(label, 3, , , , , , , "")
            if (label '? 4N1"-"2N1"-"2N) || (exp = "") || (exp <= day) || (exp > (day + 3660)) {
                throw ##class(BasketOdds.API.Error).New(400, "expires for " _ rs.productId _ " must be a day after " _ $zdate(day, 3) _ ", as YYYY-MM-DD")
            }
        } else {
            set life = ..Life(rs.productId)
            if life = "" { throw ##class(BasketOdds.API.Error).New(400, "expires is needed for " _ rs.productId _ ": no lot in stock tells how long it lasts") }
            set exp = day + life
        }
        set uid = ..#LOT _ rs.uid
        do ..Api("ProductInventoryApiImpl", "CreateProductInventory", {"uid": (uid), "lotNumber": ("RCV-" _ $extract(ship, 1, 8) _ "-" _ rs.lineNumber),
            "productId": (rs.productId), "quantity": (+rs.quantityShipped), "quantityUom": (rs.unitOfMeasure), "siteLocationId": (site),
            "storageDate": (at), "expirationDate": ($zdate(exp, 3) _ "T00:00:00Z")})
        do lots.%Push({"lot": (uid), "item": (rs.productId), "units": (+rs.quantityShipped), "expires": ($zdate(exp, 3)), "fromLabel": (label '= "")})
    }
    quit lots
}

/// Takes back every shipment received by a decision. Call it inside a transaction.
ClassMethod Undo(byUid As %String) As %Integer
{
    set n = 0
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.SupplyShipment WHERE statusMessage = ?", ..#NOTE _ byUid)
    if rs.%SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message)) }
    while rs.%Next() {
        set ship = rs.uid
        set lines = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, quantityShipped FROM SC_Data.SupplyShipmentLine WHERE supplyShipmentId = ? AND quantityShipped > 0", ship)
        while lines.%Next() {
            set lot = ..#LOT _ lines.uid, (qty, held) = ""
            &sql(SELECT quantity, quantityReserved INTO :qty, :held FROM SC_Data.ProductInventory WHERE uid = :lot)
            if (SQLCODE '= 0) || (+qty '= +lines.quantityShipped) || (+held > 0) {
                throw ##class(BasketOdds.API.Error).New(409, byUid _ " cannot be undone: stock of this delivery was already used in SCO")
            }
            do ..Api("ProductInventoryApiImpl", "DeleteProductInventory", lot)
        }
        set body = {"status": "Shipped", "statusMessage": ""}
        do body.%Set("actualTimeOfArrival", "", "null")
        do ..Api("SupplyShipmentApiImpl", "UpdateSupplyShipment", ship, body)
        set n = n + 1
    }
    quit n
}

/// Days a new lot of a part lasts: as the freshest lot in stock on the business date, or "".
ClassMethod Life(part As %String) As %Integer
{
    set asOf = ##class(BasketOdds.Config).AsOf(), last = ""
    &sql(SELECT MAX(CAST(expirationDate AS DATE)) INTO :last FROM SC_Data.ProductInventory
         WHERE productId = :part AND (storageDate IS NULL OR CAST(storageDate AS DATE) <= :asOf))
    quit $select((last = "") || (last <= asOf): "", 1: last - asOf)
}

/// One call to the SCO Data API; an answer other than 2xx throws.
ClassMethod Api(class As %String, method As %String, args...)
{
    // The API answers through %response, so it needs one inside IRIS too.
    new %response
    set %response = ##class(%CSP.Response).%New()
    // SCO writes notes of its own ("No milestone found ...") to the current device, which here would
    // land in the middle of the app's JSON answer: they go to the null device.
    set io = $io, null = ##class(%Library.Device).GetNullDevice(), failed = ""
    open null:"W":0
    use:$test null
    try { set reply = $classmethod("SC.Core.API.Data." _ class, method, args...) } catch ex { set failed = ex }
    use io
    throw:$isobject(failed) failed
    set status = +%response.Status
    if (status < 200) || (status >= 300) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "SCO " _ method _ " answered " _ %response.Status _ " " _ $select($isobject($get(reply)): $extract(reply.%ToJSON(), 1, 300), 1: $get(reply))))
    }
}

}
