/// A storage zone of the warehouse. Our own data: the contest dataset has one
/// warehouse location and no zones or sensors.
Class BasketOdds.Data.Zone Extends %Persistent
{

Property code As %String(MAXLEN = 16) [ Required ];

Property name As %String(MAXLEN = 100);

/// Share of the outdoor temperature gap that reaches the zone in calm, dry
/// weather (0 = sealed, 1 = outdoors). Wind and rain raise it.
Property leak As %Numeric(SCALE = 2);

/// Heating setpoint of the zone, degrees Celsius.
Property setpoint As %Numeric(SCALE = 1);

Property description As %String(MAXLEN = 500);

Index CodeIndex On code [ Unique ];

}
