/// Loss to shelf life for one part, per odds run (src/python/basketodds/shelf.py):
/// expired now, under the 21-day store rule now, and what expires unused by the
/// horizon in the simulation. Values use the average unit cost paid on
/// purchase orders.
Class BasketOdds.Data.ShelfLoss Extends %Persistent
{

Property oddsRun As %Integer [ Required ];

Property partId As %String(MAXLEN = 32) [ Required ];

Property unitCost As %Numeric(SCALE = 2);

Property expiredLots As %Integer;

Property expiredUnits As %Integer;

Property expiredValue As %Numeric(SCALE = 2);

Property under21Lots As %Integer;

Property under21Units As %Integer;

Property under21Value As %Numeric(SCALE = 2);

Property usableUnits As %Integer;

/// Average over the futures: units that expire unused by the horizon.
Property projectedExpiredUnits As %Numeric(SCALE = 1);

Property projectedExpiredValue As %Numeric(SCALE = 2);

/// For information, not loss: units still in date on the horizon but with
/// less than 21 days left (the horizon cuts the season; they can still ship).
Property strandedUnits As %Numeric(SCALE = 1);

Index RunPart On (oddsRun, partId) [ Unique ];

}
