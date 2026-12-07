/// Weather Data Integration, step 2: maps a CSV row onto a WeatherHour.
/// Open-Meteo writes times as 2026-12-14T08:00; IRIS wants 2026-12-14 08:00:00.
Class BasketOdds.DI.DTL.WeatherTransformation Extends Ens.DataTransformDTL [ DependsOn = (BasketOdds.DI.Message.WeatherRequest, BasketOdds.Data.WeatherHour) ]
{

Parameter IGNOREMISSINGSOURCE = 1;

Parameter REPORTERRORS = 1;

Parameter TREATEMPTYREPEATINGFIELDASNULL = 0;

XData DTL [ XMLNamespace = "http://www.intersystems.com/dtl" ]
{
<transform sourceClass='BasketOdds.DI.Message.WeatherRequest' targetClass='BasketOdds.Data.WeatherHour' create='existing' language='objectscript' >
<assign value='source.location' property='target.locationUid' action='set' />
<assign value='$translate(source.time,"T"," ")_$select($length(source.time)=16:":00",1:"")' property='target.readingHour' action='set' />
<assign value='source.temperature' property='target.temperature' action='set' />
<assign value='source.humidity' property='target.relativeHumidity' action='set' />
<assign value='source.dewPoint' property='target.dewPoint' action='set' />
<assign value='source.precipitation' property='target.precipitation' action='set' />
<assign value='source.wind' property='target.windSpeed' action='set' />
<assign value='source.source' property='target.source' action='set' />
<assign value='$zdatetime($horolog,3)' property='target.loadedAt' action='set' />
</transform>
}

}
