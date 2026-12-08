/// Audit trail of the actions: one row per change, never changed afterwards.
Class BasketOdds.Data.ActionEvent Extends %Persistent
{

Property actionUid As %String(MAXLEN = 40) [ Required ];

Property eventAt As %TimeStamp [ Required ];

/// Business date when it happened.
Property asOf As %Date;

/// Who did it; "BasketOdds" when the app saw it in SCO.
Property byUser As %String(MAXLEN = 64) [ Required ];

Property fromStatus As %String(MAXLEN = 12);

Property toStatus As %String(MAXLEN = 12) [ Required ];

Property note As %String(MAXLEN = 500);

Index ActionAt On (actionUid, eventAt);

/// An audit row is written once: saving an existing row is refused.
Method %OnBeforeSave(insert As %Boolean) As %Status [ Private, ServerOnly = 1 ]
{
    quit:insert $$$OK
    quit $$$ERROR($$$GeneralError, "Audit rows cannot be changed")
}

/// Same through SQL.
Trigger NoUpdate [ Event = UPDATE, Foreach = row/object ]
{
    set %ok = 0, %msg = "Audit rows cannot be changed"
}

/// Nor deleted, through SQL or objects.
Trigger NoDelete [ Event = DELETE, Foreach = row/object ]
{
    set %ok = 0, %msg = "Audit rows cannot be deleted"
}

}
