/// Weather Data Integration, step 1: gets the hourly weather of an SCO location from
/// Open-Meteo (no key) through the HTTP outbound adapter and writes it as a CSV file into
/// the weather inbox, where BasketOdds.DI.BS.WeatherFileService picks it up.
///
/// The coordinates are read from SC_Data.Location (latitude and longitude, or the
/// "lat, lon" coordinates field), so a moved or second warehouse in SCO is followed.
/// In snapshot mode, or when the live call fails, the recorded answer in the repo is used
/// and the reason is in the Event Log.
Include Ensemble

Class BasketOdds.DI.BO.OpenMeteoOperation Extends Ens.BusinessOperation
{

Parameter ADAPTER = "EnsLib.HTTP.OutboundAdapter";

Property Adapter As EnsLib.HTTP.OutboundAdapter;

Parameter INVOCATION = "Queue";

Method OnInit() As %Status
{
    set ..Adapter.HTTPServer = "api.open-meteo.com"
    set ..Adapter.HTTPPort = 443
    set ..Adapter.SSLConfig = ##class(BasketOdds.Weather.Feed).#SSLCONFIG
    set ..Adapter.ResponseTimeout = 15
    quit $$$OK
}

Method Fetch(pRequest As BasketOdds.DI.Message.WeatherFetch, Output pResponse As BasketOdds.DI.Message.WeatherFetched) As %Status
{
    set sc = $$$OK
    try {
        set pResponse = ##class(BasketOdds.DI.Message.WeatherFetched).%New()
        set location = $select(pRequest.location '= "": pRequest.location, 1: ##class(BasketOdds.Weather.Feed).#LOCATION)
        $$$ThrowOnError(##class(BasketOdds.Weather.Feed).Coordinates(location, .lat, .lon))
        set pResponse.location = location, pResponse.latitude = lat, pResponse.longitude = lon
        set data = ""
        if pRequest.mode = "live" {
            set path = "/v1/forecast?latitude=" _ lat _ "&longitude=" _ lon
                _ "&hourly=temperature_2m,relative_humidity_2m,dew_point_2m,precipitation,wind_speed_10m"
                _ "&past_days=16&forecast_days=16&timezone=America%2FNew_York"
            set live = ..Adapter.GetURL(path, .http)
            if $$$ISOK(live) && $isobject(http) && (http.StatusCode = 200) {
                set data = ##class(%DynamicObject).%FromJSON(http.Data)
                set:'$isobject(data.hourly) data = ""
            }
            if data = "" {
                $$$LOGWARNING("Open-Meteo live call failed, using the recorded snapshot: " _ $select($$$ISERR(live): $system.Status.GetErrorText(live), $isobject(http): "HTTP " _ http.StatusCode, 1: "no answer"))
            }
        }
        if data = "" {
            set data = ##class(BasketOdds.Weather.Feed).ReadSnapshot()
            set pResponse.source = "open-meteo snapshot " _ data.recordedOn
        } else {
            set pResponse.source = "open-meteo live " _ $zdate($horolog, 3)
        }
        $$$ThrowOnError(##class(BasketOdds.Weather.Feed).WriteCsv(data, pResponse.source, location, .rows))
        set pResponse.rows = rows
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

XData MessageMap
{
<MapItems>
  <MapItem MessageType="BasketOdds.DI.Message.WeatherFetch">
    <Method>Fetch</Method>
  </MapItem>
</MapItems>
}

}
