/// A purchase order line not shipped yet whose units, in the simulation,
/// mostly expire unused by the horizon: a candidate to reduce or cancel.
Class BasketOdds.Data.PurchaseCut Extends %Persistent
{

Property oddsRun As %Integer [ Required ];

/// Purchase order line uid.
Property orderLineRef As %String(MAXLEN = 80) [ Required ];

Property supplierId As %String(MAXLEN = 32);

Property partId As %String(MAXLEN = 32);

Property units As %Integer;

/// Requested ship date of the purchase order.
Property plannedDay As %Date;

/// Average over the futures: units of this line that expire unused.
Property expiredUnits As %Numeric(SCALE = 1);

Property expiredValue As %Numeric(SCALE = 2);

Index RunLine On (oddsRun, orderLineRef) [ Unique ];

}
