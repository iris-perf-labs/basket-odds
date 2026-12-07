/// Estimated indoor conditions of a zone for one hour (BasketOdds.Humidity.Model).
/// Estimated from the outdoor weather, not measured: see src/python/basketodds/humidity.py.
Class BasketOdds.Data.ZoneHumidity Extends %Persistent
{

Property zoneCode As %String(MAXLEN = 16) [ Required ];

Property readingHour As %TimeStamp [ Required ];

Property temperature As %Numeric(SCALE = 1);

Property relativeHumidity As %Integer;

Property dewPoint As %Numeric(SCALE = 1);

Property outdoorHumidity As %Integer;

Property outdoorTemperature As %Numeric(SCALE = 1);

Index ZoneHour On (zoneCode, readingHour) [ Unique ];

}
