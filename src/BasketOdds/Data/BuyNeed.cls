/// Buy plan, day by day: units of a part due that day, and how many units in
/// total (from today to that day) still have to arrive so everything due so
/// far ships on time, in the typical future and in 9 futures out of 10.
Class BasketOdds.Data.BuyNeed Extends %Persistent
{

Property oddsRun As %Integer [ Required ];

Property partId As %String(MAXLEN = 32) [ Required ];

Property dueDay As %Date [ Required ];

/// Units of the part due that day (accepted orders and demand plan).
Property demand As %Integer;

Property needTypical As %Integer;

Property needP90 As %Integer;

Index RunPartDay On (oddsRun, partId, dueDay) [ Unique ];

}
