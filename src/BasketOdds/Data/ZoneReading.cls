/// A humidity sensor reading of a warehouse zone, one per zone and hour. The contest dataset
/// has no sensors; these come from our own "storm week" dataset (data/scenarios/storm-week).
/// When a zone-hour has a reading, BasketOdds.Humidity.Model uses it instead of the estimate.
Class BasketOdds.Data.ZoneReading Extends %Persistent
{

Property zoneCode As %String(MAXLEN = 16) [ Required ];

Property sensorId As %String(MAXLEN = 32);

Property readingHour As %TimeStamp [ Required ];

Property temperature As %Numeric(SCALE = 1);

Property relativeHumidity As %Integer;

/// Dataset the reading came from.
Property source As %String(MAXLEN = 64);

Index ZoneHour On (zoneCode, readingHour) [ Unique ];

}
