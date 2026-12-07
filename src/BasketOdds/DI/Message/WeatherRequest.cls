/// One CSV row of the weather feed, as read by the weather Data Integration
/// pipeline. Property names are the CSV header names.
Class BasketOdds.DI.Message.WeatherRequest Extends Ens.Request
{

Property location As %String(MAXLEN = 64);

Property time As %String(MAXLEN = 32);

Property temperature As %String(MAXLEN = 16);

Property humidity As %String(MAXLEN = 16);

Property dewPoint As %String(MAXLEN = 16);

Property precipitation As %String(MAXLEN = 16);

Property wind As %String(MAXLEN = 16);

Property source As %String(MAXLEN = 200);


}
