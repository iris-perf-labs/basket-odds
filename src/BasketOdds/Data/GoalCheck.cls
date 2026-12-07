/// One daily check of a saved goal, kept as history: how its chance moved.
Class BasketOdds.Data.GoalCheck Extends %Persistent
{

Property goalUid As %String(MAXLEN = 40) [ Required ];

Property checkedAsOf As %Date [ Required ];

Property checkedAt As %TimeStamp;

Property chance As %Numeric(SCALE = 3);

Property verdict As %String(MAXLEN = 8);

Property mostWith90 As %Integer;

Property earliestDayFor90 As %Date;

Property bottleneck As %String(MAXLEN = 32);

/// First thing to do, as text (order more of the bottleneck from whom, by when).
Property todo As %String(MAXLEN = 500);

Index GoalDay On (goalUid, checkedAsOf);

}
