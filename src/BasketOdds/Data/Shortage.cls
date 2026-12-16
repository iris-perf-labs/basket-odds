/// A part that store orders due on the next shipping day wait for, as measured by one run, with
/// what can be done about it: the delivery to call about first and the quickest purchase. Each one
/// is an SCO issue with the same uid (BasketOdds.Engine.Shortage).
Class BasketOdds.Data.Shortage Extends %Persistent
{

/// BO-WAIT-{part}-{shipping day}.
Property uid As %String(MAXLEN = 64) [ Required ];

Property oddsRun As %Integer [ Required ];

Property partId As %String(MAXLEN = 32) [ Required ];

Property shipDay As %Date;

/// Units missing, and the store orders and baskets that wait for them.
Property units As %Integer;

Property orders As %Integer;

Property baskets As %Integer;

/// Deliveries expected by the shipping day that carry the part, and the chance (0 to 1) that enough of it is here by then.
Property deliveries As %Integer;

Property chance As %Numeric(SCALE = 4);

/// The delivery to call about first: the longest past its committed day.
Property callShipment As %String(MAXLEN = 80);

Property callSupplier As %String(MAXLEN = 32);

Property callUnits As %Integer;

Property callDaysLate As %Integer;

Property callChance As %Numeric(SCALE = 4);

/// The supplier that delivers the part soonest in 9 of 10 past orders, when it would arrive and the cost of the missing units.
Property buySupplier As %String(MAXLEN = 32);

Property buyArrives As %Date;

Property buyCost As %Numeric(SCALE = 2);

/// SCO's scenario analysis run of this shortage (BasketOdds.SCO.WhatIf), "" when SCO did not start one.
Property whatIf As %String(MAXLEN = 64);

Index UidIndex On (uid, oddsRun) [ Unique ];

}
