/// One daily check of a promised order, kept as history: how its chance moved.
Class BasketOdds.Data.PromiseCheck Extends %Persistent
{

Property promiseUid As %String(MAXLEN = 40) [ Required ];

Property checkedAsOf As %Date [ Required ];

Property checkedAt As %TimeStamp;

Property oddsRun As %Integer;

/// Chance the parts are ready by the committed day.
Property chance As %Numeric(SCALE = 3);

/// Chance it also ships that day (adds the warehouse handling delays).
Property chanceShips As %Numeric(SCALE = 3);

Property blockingPart As %String(MAXLEN = 32);

Property status As %String(MAXLEN = 12);

/// First thing to do, as text.
Property todo As %String(MAXLEN = 500);

Index PromiseDay On (promiseUid, checkedAsOf);

}
