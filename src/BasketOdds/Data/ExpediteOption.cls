/// "Ask the supplier to deliver no later than planned": one delivery, and what
/// that does to the odds, measured with the same futures as the base run.
Class BasketOdds.Data.ExpediteOption Extends %Persistent
{

Property oddsRun As %Integer [ Required ];

/// transit (shipped, the planned day is its ETA) or po (not shipped yet, the
/// planned day is the requested ship date).
Property deliveryKind As %String(MAXLEN = 8);

/// Supply shipment uid or purchase order line uid.
Property deliveryRef As %String(MAXLEN = 80);

Property supplierId As %String(MAXLEN = 32);

Property partId As %String(MAXLEN = 32);

Property units As %Integer;

Property plannedDay As %Date;

Property lateBasketsCaused As %Numeric(SCALE = 1);

Property ordersBefore As %Numeric(SCALE = 1);

Property ordersAfter As %Numeric(SCALE = 1);

Property basketsBefore As %Numeric(SCALE = 1);

Property basketsAfter As %Numeric(SCALE = 1);

Property gainOrders As %Numeric(SCALE = 1);

Property gainBaskets As %Numeric(SCALE = 1);

Property rank As %Integer;

}
