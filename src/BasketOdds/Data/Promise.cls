/// A promised store order: "N baskets of product X to store C by day D", checked
/// by the simulation before it is promised (BasketOdds.Engine.Promises). Once
/// promised it is a real SCO sales order (SC_Data.SalesOrder, same uid,
/// dataSource BasketOdds), so every later run and every later promise counts
/// the parts it takes. Below 90% chance of its parts being ready it raises an
/// SCO issue that says what to do, and closes it when it is back on track.
Class BasketOdds.Data.Promise Extends %Persistent
{

/// Same uid as the SCO sales order.
Property uid As %String(MAXLEN = 40) [ Required ];

Property customerId As %String(MAXLEN = 64) [ Required ];

Property productId As %String(MAXLEN = 32) [ Required ];

Property baskets As %Integer [ Required ];

/// Committed ship day of the sales order.
Property due As %Date [ Required ];

Property note As %String(MAXLEN = 500);

/// onTrack (parts ready in 90% of futures or more), atRisk (less), shipped
/// (SCO shows it shipped or closed), pastDue, cancelled.
Property status As %String(MAXLEN = 12, VALUELIST = ",onTrack,atRisk,shipped,pastDue,cancelled");

Property createdBy As %String(MAXLEN = 64);

Property createdAt As %TimeStamp;

/// The check that allowed the promise: chance with what is on hand and on the
/// way, and with the purchases approved with it.
Property chanceAtPromise As %Numeric(SCALE = 3);

/// Purchases approved together with the promise (BasketOdds.Data.Action uids, comma separated).
Property purchases As %String(MAXLEN = 400);

/// Unit price used for the order value (newest sales order line of the product).
Property unitPrice As %Numeric(SCALE = 2);

/// Last check: business date, odds run, chance the parts are ready by the day
/// and chance it also ships that day.
Property checkedAsOf As %Date;

Property oddsRun As %Integer;

Property chance As %Numeric(SCALE = 3);

Property chanceShips As %Numeric(SCALE = 3);

Property blockingPart As %String(MAXLEN = 32);

/// SCO issue while the order is at risk (same uid as the order).
Property issueUid As %String(MAXLEN = 40);

Index UidIndex On uid [ Unique ];

/// Field-level audit (BasketOdds.Data.FieldChange), for app and SQL changes alike.
Trigger FieldLog [ Event = INSERT/UPDATE, Foreach = row/object, Time = AFTER ]
{
    do ##class(BasketOdds.Data.FieldChange).Log("Promise", {uid}, "baskets", {baskets*O}, {baskets*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Promise", {uid}, "due", {due*O}, {due*N}, %oper, 1)
    do ##class(BasketOdds.Data.FieldChange).Log("Promise", {uid}, "note", {note*O}, {note*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Promise", {uid}, "status", {status*O}, {status*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Promise", {uid}, "purchases", {purchases*O}, {purchases*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Promise", {uid}, "checkedAsOf", {checkedAsOf*O}, {checkedAsOf*N}, %oper, 1)
    do ##class(BasketOdds.Data.FieldChange).Log("Promise", {uid}, "chance", {chance*O}, {chance*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Promise", {uid}, "issueUid", {issueUid*O}, {issueUid*N}, %oper)
}

}
