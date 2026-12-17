/// Weather Data Integration, step 0: asks the Open-Meteo operation for the hourly
/// weather of one SCO location. Sent by BasketOdds.DI.BS.WeatherFetchService.
Class BasketOdds.DI.Message.WeatherFetch Extends Ens.Request
{

/// SC_Data.Location uid; its coordinates are read from SCO.
Property location As %String(MAXLEN = 64);

/// live: the Open-Meteo forecast API; snapshot: the recorded answer kept in the repo.
Property mode As %String(MAXLEN = 16) [ InitialExpression = "snapshot" ];

}
