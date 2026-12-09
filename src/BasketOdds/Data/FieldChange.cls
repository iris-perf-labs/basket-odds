/// Field-level audit trail: one row per field that changed on an action or a
/// promised order, with the value before and after, who and when. Written by the SQL
/// triggers of BasketOdds.Data.Action and BasketOdds.Data.Promise, so a change
/// made through SQL is recorded the same way as one made by the app. Rows are
/// never changed afterwards.
Class BasketOdds.Data.FieldChange Extends %Persistent
{

/// Action or Promise.
Property record As %String(MAXLEN = 12) [ Required ];

Property recordUid As %String(MAXLEN = 40) [ Required ];

Property field As %String(MAXLEN = 32) [ Required ];

Property oldValue As %String(MAXLEN = 500);

Property newValue As %String(MAXLEN = 500);

/// INSERT (the record was created with this value) or UPDATE.
Property operation As %String(MAXLEN = 6);

Property changedAt As %TimeStamp [ Required ];

/// Business date when it changed.
Property asOf As %Date;

Property byUser As %String(MAXLEN = 64) [ Required ];

Index RecordAt On (recordUid, changedAt);

/// Called by the triggers. Dates come as $horolog days and are kept as
/// YYYY-MM-DD so the history reads the same everywhere.
ClassMethod Log(record As %String, uid As %String, field As %String, old As %String, new As %String, operation As %String, isDate As %Boolean = 0)
{
    quit:old=new
    // The trigger runs inside the caller's statement: keep its SQLCODE and %ROWID.
    new SQLCODE, %ROWID, %ROWCOUNT
    if isDate {
        set:old'="" old = $zdate(old, 3)
        set:new'="" new = $zdate(new, 3)
    }
    set at = $zdatetime($horolog, 3), asOf = ##class(BasketOdds.Config).AsOf(), user = $username
    set old = $extract(old, 1, 500), new = $extract(new, 1, 500), op = $zconvert(operation, "U")
    &sql(INSERT INTO BasketOdds_Data.FieldChange (record, recordUid, field, oldValue, newValue, operation, changedAt, asOf, byUser)
         VALUES (:record, :uid, :field, :old, :new, :op, :at, :asOf, :user))
    // No audit row, no change: the trigger fails the statement that caused it.
    if SQLCODE < 0 {
        set %ok = 0, %msg = "Field audit not written for " _ record _ " " _ uid _ "." _ field _ ": SQLCODE " _ SQLCODE
    }
}

/// A row is written once: saving an existing row is refused.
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
