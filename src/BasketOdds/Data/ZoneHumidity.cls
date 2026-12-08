/// Indoor conditions of a zone for one hour (BasketOdds.Humidity.Model): a sensor reading when
/// the zone has one for that hour (measured = 1), otherwise estimated from the outdoor weather
/// (src/python/basketodds/humidity.py).
Class BasketOdds.Data.ZoneHumidity Extends %Persistent
{

Property zoneCode As %String(MAXLEN = 16) [ Required ];

Property readingHour As %TimeStamp [ Required ];

Property temperature As %Numeric(SCALE = 1);

Property relativeHumidity As %Integer;

Property dewPoint As %Numeric(SCALE = 1);

Property outdoorHumidity As %Integer;

Property outdoorTemperature As %Numeric(SCALE = 1);

/// 1 when temperature and relativeHumidity are a sensor reading (BasketOdds.Data.ZoneReading).
Property measured As %Boolean [ InitialExpression = 0 ];

/// What the model estimated for this hour, kept also when a reading replaces it, so the
/// estimate can be compared with the sensor.
Property estimatedHumidity As %Integer;

Index ZoneHour On (zoneCode, readingHour) [ Unique ];

}
