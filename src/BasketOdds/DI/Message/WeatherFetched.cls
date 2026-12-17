/// What the Open-Meteo operation wrote into the weather inbox.
Class BasketOdds.DI.Message.WeatherFetched Extends Ens.Response
{

Property location As %String(MAXLEN = 64);

Property latitude As %String(MAXLEN = 16);

Property longitude As %String(MAXLEN = 16);

/// Hours written to the CSV file.
Property rows As %Integer;

/// Where the hours came from: live or the recorded snapshot, with its date.
Property source As %String(MAXLEN = 128);

}
