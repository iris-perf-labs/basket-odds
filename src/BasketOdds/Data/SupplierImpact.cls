/// Baskets and accepted orders that end up late because a delivery from this
/// supplier came after the day they were due (average over the futures).
Class BasketOdds.Data.SupplierImpact Extends %Persistent
{

Property oddsRun As %Integer [ Required ];

Property supplierId As %String(MAXLEN = 32) [ Required ];

Property lateBaskets As %Numeric(SCALE = 1);

Property lateOrders As %Numeric(SCALE = 1);

Index RunSupplier On (oddsRun, supplierId) [ Unique ];

}
