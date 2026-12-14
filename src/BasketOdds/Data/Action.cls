/// A decision taken on a Basket Odds suggestion, followed until SCO shows it
/// done. Every change of status is also written to ActionEvent.
///
///   buy       approved -> ordered (an SCO purchase order line matches it)
///             -> arrived (that line is received in full)
///   reduce    approved -> done (the SCO line has no more than keepUnits left)
///   expedite  approved -> done (the delivery arrived)
///   discard   approved -> done (the lot is gone from the SCO stock)
///   humidity  done when someone closes the SCO issue with the check result
///   chase     done when it is saved: a call to a supplier about a delivery,
///             with what they said and, if they gave one, the new ETA written
///             to the SCO delivery (the committed day stays, for the KPI);
///             undo -> cancelled puts the old ETA back
///   task      done when it is saved: a line of the day's list ticked off
///             (deliveries received, orders picked, calls made, short-dated
///             lots to the kit bench), with who and when; undo -> cancelled
///   any       rejected (not approved, with the reason) or cancelled
///   undo      approved -> cancelled, rejected -> withdrawn (the suggestion is
///             open again); always a new audit row, nothing is deleted
Class BasketOdds.Data.Action Extends %Persistent
{

Property uid As %String(MAXLEN = 40) [ Required ];

Property kind As %String(MAXLEN = 12, VALUELIST = ",buy,reduce,expedite,discard,humidity,chase,task") [ Required ];

Property status As %String(MAXLEN = 12, VALUELIST = ",approved,rejected,ordered,arrived,done,cancelled,withdrawn") [ Required ];

/// What it acts on: purchase order line uid (reduce), delivery ref (expedite),
/// lot uid (discard), spell uid (humidity), part|purchase number (buy),
/// supply shipment uid (chase), day|task (task: "2026-12-14|pick").
Property ref As %String(MAXLEN = 80);

/// Odds run whose suggestion was approved.
Property oddsRun As %Integer;

Property supplierId As %String(MAXLEN = 32);

Property partId As %String(MAXLEN = 32);

Property units As %Integer;

/// reduce: units the purchase order line keeps.
Property keepUnits As %Integer;

/// buy: last day to order; arriveBy: day it has to be in the warehouse.
Property orderBy As %Date;

Property arriveBy As %Date;

/// chase: the delivery's ETA in SCO before the call, so an undo can put it back.
Property previousDate As %Date;

Property value As %Numeric(SCALE = 2);

/// buy: suggested (as the run proposed it), adjusted (quantity, supplier or
/// order day changed by the planner) or planned (not suggested by the run).
Property origin As %String(MAXLEN = 12, VALUELIST = ",suggested,adjusted,planned");

/// adjusted: the suggestion as the run proposed it, "units|supplier|orderBy".
Property suggested As %String(MAXLEN = 120);

/// The measured effect shown when it was approved.
Property effect As %String(MAXLEN = 500);

Property note As %String(MAXLEN = 500);

Property decidedBy As %String(MAXLEN = 64);

/// Real clock of the decision, and the business date it was taken on.
Property decidedAt As %TimeStamp;

Property decidedAsOf As %Date;

/// buy: the SCO purchase order line it became.
Property poLineRef As %String(MAXLEN = 80);

/// SCO issue that carries it (same uid).
Property issueUid As %String(MAXLEN = 40);

/// SCO issue whose option made this decision (BasketOdds.SCO.Choice), so an undo opens that issue again.
Property choiceIssue As %String(MAXLEN = 80);

Property updatedAt As %TimeStamp;

Index UidIndex On uid [ Unique ];

Index KindRef On (kind, ref);

/// Field-level audit (BasketOdds.Data.FieldChange), for app and SQL changes alike.
Trigger FieldLog [ Event = INSERT/UPDATE, Foreach = row/object, Time = AFTER ]
{
    do ##class(BasketOdds.Data.FieldChange).Log("Action", {uid}, "status", {status*O}, {status*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Action", {uid}, "units", {units*O}, {units*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Action", {uid}, "keepUnits", {keepUnits*O}, {keepUnits*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Action", {uid}, "supplierId", {supplierId*O}, {supplierId*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Action", {uid}, "orderBy", {orderBy*O}, {orderBy*N}, %oper, 1)
    do ##class(BasketOdds.Data.FieldChange).Log("Action", {uid}, "arriveBy", {arriveBy*O}, {arriveBy*N}, %oper, 1)
    do ##class(BasketOdds.Data.FieldChange).Log("Action", {uid}, "value", {value*O}, {value*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Action", {uid}, "effect", {effect*O}, {effect*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Action", {uid}, "note", {note*O}, {note*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Action", {uid}, "poLineRef", {poLineRef*O}, {poLineRef*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Action", {uid}, "issueUid", {issueUid*O}, {issueUid*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Action", {uid}, "origin", {origin*O}, {origin*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Action", {uid}, "suggested", {suggested*O}, {suggested*N}, %oper)
}

}
