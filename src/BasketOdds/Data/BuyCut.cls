/// Buy plan: a purchase order line not shipped yet that is bigger than what
/// can be used before it expires. cutUnits is what expires unused in 9 futures
/// out of 10, after every part was netted against the demand: reducing the
/// line by that much does not take a basket off the plan.
Class BasketOdds.Data.BuyCut Extends %Persistent
{

Property oddsRun As %Integer [ Required ];

/// Purchase order line uid.
Property orderLineRef As %String(MAXLEN = 80) [ Required ];

Property supplierId As %String(MAXLEN = 32);

Property partId As %String(MAXLEN = 32);

Property units As %Integer;

/// Requested ship date of the purchase order.
Property plannedDay As %Date;

Property cutUnits As %Integer;

Property keepUnits As %Integer;

/// Average over the futures: units of the line that expire unused.
Property expiredMean As %Numeric(SCALE = 1);

/// cutUnits at the average unit cost.
Property value As %Numeric(SCALE = 2);

Index RunLine On (oddsRun, orderLineRef) [ Unique ];

}
