/// One hour of outdoor weather at a location, as loaded by the weather Data
/// Integration pipeline. Times are local to the location (America/New_York).
Class BasketOdds.Data.WeatherHour Extends %Persistent
{

Property locationUid As %String(MAXLEN = 64) [ Required ];

Property readingHour As %TimeStamp [ Required ];

/// Air temperature at 2 m, degrees Celsius.
Property temperature As %Numeric(SCALE = 1);

/// Relative humidity at 2 m, percent.
Property relativeHumidity As %Numeric(SCALE = 0);

/// Dew point at 2 m, degrees Celsius.
Property dewPoint As %Numeric(SCALE = 1);

/// Precipitation in the hour, mm.
Property precipitation As %Numeric(SCALE = 1);

/// Wind speed at 10 m, km/h.
Property windSpeed As %Numeric(SCALE = 1);

/// Where the reading came from: "open-meteo live" or "open-meteo snapshot 2026-12-07".
Property source As %String(MAXLEN = 200);

/// When the row was written (metadata only, never used in business rules).
Property loadedAt As %TimeStamp;

Index LocationHour On (locationUid, readingHour) [ Unique ];


}
