/// One data-health rule on an SCO table, as of one run: how many rows break
/// it and what Basket Odds does with them.
Class BasketOdds.Data.HealthRule Extends %Persistent
{

Property ranAt As %TimeStamp [ Required ];

Property asOf As %Date;

/// SCO table, as SC_Data.ProductInventory.
Property tableName As %String(MAXLEN = 64) [ Required ];

Property ruleKey As %String(MAXLEN = 80) [ Required ];

Property rule As %String(MAXLEN = 300);

/// Rows in the whole table (the base of the table score).
Property tableRows As %Integer;

/// Rows the rule looks at.
Property total As %Integer;

/// Rows that break it.
Property bad As %Integer;

/// What the app does with those rows.
Property handling As %String(MAXLEN = 500);

Index RunRule On (ranAt, ruleKey) [ Unique ];

}
