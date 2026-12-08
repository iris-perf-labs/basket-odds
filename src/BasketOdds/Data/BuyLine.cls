/// Buy plan: one purchase to place so the accepted orders and the demand plan
/// ship on time, sized so it is used before it expires (see
/// src/python/basketodds/buyplan.py).
Class BasketOdds.Data.BuyLine Extends %Persistent
{

Property oddsRun As %Integer [ Required ];

Property partId As %String(MAXLEN = 32) [ Required ];

/// 1, 2, ... per part, in arrival order.
Property lineNo As %Integer [ Required ];

/// First due day this purchase is for.
Property needDay As %Date;

/// Day it has to be in the warehouse (the need day, or the earliest a
/// supplier can deliver with 90% chance if that is later).
Property arriveBy As %Date;

/// Last due day it serves before its shelf life drops under 21 days.
Property coversTo As %Date;

/// Units to buy: enough in 9 futures out of 10.
Property units As %Integer;

/// Units needed in the typical future (half the futures need more).
Property unitsTypical As %Integer;

/// Units due before the purchase can arrive: they ship late.
Property unitsLate As %Integer;

/// Most units of the part this supplier was sent in one week so far: the
/// capacity it has shown (SCO has no capacity field). Empty without a record.
Property capacityPerWeek As %Integer;

/// Units of the need no supplier in time has shown it can take: not bought.
Property unitsBeyondCapacity As %Integer [ InitialExpression = 0 ];

/// Empty when no supplier has delivered this part before.
Property supplierId As %String(MAXLEN = 32);

/// Last day to place the order (arriveBy minus the supplier's 90th
/// percentile lead time).
Property orderBy As %Date;

Property leadDaysP90 As %Integer;

/// Other suppliers still in time, as "SUP-0001 by 2026-12-16".
Property alternatives As %String(MAXLEN = 500);

Property unitCost As %Numeric(SCALE = 2);

Property value As %Numeric(SCALE = 2);

/// Checked in the full simulation: units of this purchase that expire unused
/// (average over the futures).
Property expiredUnits As %Numeric(SCALE = 1);

Index RunPartLine On (oddsRun, partId, lineNo) [ Unique ];

}
