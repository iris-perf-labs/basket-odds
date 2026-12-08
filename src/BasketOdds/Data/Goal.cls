/// A saved goal: "N baskets of product X by day D". Checked every day by
/// BasketOdds.Engine.Goals; below 90% chance it raises an SCO issue that says
/// what to do, and closes it when the goal is back on track.
Class BasketOdds.Data.Goal Extends %Persistent
{

Property uid As %String(MAXLEN = 40) [ Required ];

Property productId As %String(MAXLEN = 32) [ Required ];

Property baskets As %Integer [ Required ];

Property due As %Date [ Required ];

Property note As %String(MAXLEN = 500);

/// onTrack (90% or more), atRisk (less), pastDue, cancelled.
Property status As %String(MAXLEN = 12, VALUELIST = ",onTrack,atRisk,pastDue,cancelled");

Property createdBy As %String(MAXLEN = 64);

Property createdAt As %TimeStamp;

/// Last check: business date, chance, and the most baskets with 90% chance.
Property checkedAsOf As %Date;

Property chance As %Numeric(SCALE = 3);

Property mostWith90 As %Integer;

/// SCO issue while the goal is at risk (same uid as the goal).
Property issueUid As %String(MAXLEN = 40);

Index UidIndex On uid [ Unique ];

/// Field-level audit (BasketOdds.Data.FieldChange), for app and SQL changes alike.
Trigger FieldLog [ Event = INSERT/UPDATE, Foreach = row/object, Time = AFTER ]
{
    do ##class(BasketOdds.Data.FieldChange).Log("Goal", {uid}, "baskets", {baskets*O}, {baskets*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Goal", {uid}, "due", {due*O}, {due*N}, %oper, 1)
    do ##class(BasketOdds.Data.FieldChange).Log("Goal", {uid}, "note", {note*O}, {note*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Goal", {uid}, "status", {status*O}, {status*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Goal", {uid}, "checkedAsOf", {checkedAsOf*O}, {checkedAsOf*N}, %oper, 1)
    do ##class(BasketOdds.Data.FieldChange).Log("Goal", {uid}, "chance", {chance*O}, {chance*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Goal", {uid}, "mostWith90", {mostWith90*O}, {mostWith90*N}, %oper)
    do ##class(BasketOdds.Data.FieldChange).Log("Goal", {uid}, "issueUid", {issueUid*O}, {issueUid*N}, %oper)
}

}
