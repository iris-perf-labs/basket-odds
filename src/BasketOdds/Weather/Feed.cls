/// Gets hourly weather for the warehouse and drops it as a CSV file in the
/// weather inbox, where the weather Data Integration pipeline picks it up.
///
/// Two sources, same file format:
///   snapshot  a recorded Open-Meteo answer kept in the repo (default): the app
///             works offline and the story is the same whenever it runs
///   live      the Open-Meteo forecast API (no key); if it fails or times out,
///             the snapshot is used and the reason is logged
Class BasketOdds.Weather.Feed
{

Parameter LOCATION = "LOC-WARE-001";

Parameter LATITUDE = "40.26407";

Parameter LONGITUDE = "-76.79541";

Parameter SNAPSHOT = "/home/irisowner/app/data/weather/open-meteo-harrisburg.json";

Parameter SSLCONFIG = "BasketOdds";

ClassMethod Inbox() As %String
{
    quit $get(^BasketOdds.Config("weatherInbox"), "/home/irisowner/app/inbox/weather/")
}

/// Writes one CSV into the inbox. Returns the source actually used in source.
ClassMethod Fetch(mode As %String = "snapshot", Output source As %String, Output rows As %Integer) As %Status
{
    set sc = $$$OK
    try {
        set data = ""
        if mode = "live" {
            set sc = ..FetchLive(.data)
            if $$$ISERR(sc) {
                write "Weather: live fetch failed, using the recorded snapshot (", $SYSTEM.Status.GetErrorText(sc), ")", !
                set data = ""
            }
            set sc = $$$OK
        }
        if data = "" {
            set data = ..ReadSnapshot()
            set source = "open-meteo snapshot " _ data.recordedOn
        } else {
            set source = "open-meteo live " _ $zdate($horolog, 3)
        }
        $$$ThrowOnError(..WriteCsv(data, source, .rows))
        write "Weather: ", rows, " hours written to the inbox (", source, ")", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

ClassMethod ReadSnapshot() As %DynamicObject
{
    set file = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(file.LinkToFile($get(^BasketOdds.Config("weatherSnapshot"), ..#SNAPSHOT)))
    quit ##class(%DynamicObject).%FromJSON(file)
}

/// Open-Meteo forecast for the warehouse, 16 days back and 16 ahead.
ClassMethod FetchLive(Output data As %DynamicObject) As %Status
{
    set sc = $$$OK
    try {
        $$$ThrowOnError(..EnsureSSL())
        set http = ##class(%Net.HttpRequest).%New()
        set http.Server = "api.open-meteo.com"
        set http.Https = 1
        set http.SSLConfiguration = ..#SSLCONFIG
        set http.Timeout = 15
        set path = "/v1/forecast?latitude=" _ ..#LATITUDE _ "&longitude=" _ ..#LONGITUDE
            _ "&hourly=temperature_2m,relative_humidity_2m,dew_point_2m,precipitation,wind_speed_10m"
            _ "&past_days=16&forecast_days=16&timezone=America%2FNew_York"
        $$$ThrowOnError(http.Get(path))
        if http.HttpResponse.StatusCode '= 200 {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Open-Meteo answered HTTP " _ http.HttpResponse.StatusCode))
        }
        set data = ##class(%DynamicObject).%FromJSON(http.HttpResponse.Data)
        if '$isobject(data.hourly) {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Open-Meteo answer without hourly data"))
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Creates a client TLS configuration for outgoing HTTPS calls if missing.
ClassMethod EnsureSSL() As %Status
{
    new $namespace
    set $namespace = "%SYS"
    quit:##class(Security.SSLConfigs).Exists(..#SSLCONFIG) $$$OK
    set props("Description") = "Basket Odds outgoing HTTPS (Open-Meteo)"
    set props("Type") = 0
    quit ##class(Security.SSLConfigs).Create(..#SSLCONFIG, .props)
}

/// One row per hour. The file is written under a temporary name and renamed
/// at the end, so the pipeline never reads half a file.
ClassMethod WriteCsv(data As %DynamicObject, source As %String, Output rows As %Integer) As %Status
{
    set inbox = ..Inbox()
    if '##class(%File).DirectoryExists(inbox _ "archive") {
        do ##class(%File).CreateDirectoryChain(inbox _ "archive")
    }
    set name = "weather-" _ $translate($zdatetime($horolog, 8), ": ", "") _ "-" _ $random(100000)
    set tmp = inbox _ name _ ".tmp"
    set file = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(file.LinkToFile(tmp))
    do file.WriteLine("location,time,temperature,humidity,dewPoint,precipitation,wind,source")
    set h = data.hourly
    set rows = h.time.%Size()
    for i = 0:1:rows - 1 {
        do file.WriteLine(..#LOCATION _ "," _ h.time.%Get(i) _ "," _ h."temperature_2m".%Get(i)
            _ "," _ h."relative_humidity_2m".%Get(i) _ "," _ h."dew_point_2m".%Get(i)
            _ "," _ h.precipitation.%Get(i) _ "," _ h."wind_speed_10m".%Get(i) _ "," _ source)
    }
    $$$ThrowOnError(file.%Save())
    kill file
    if '##class(%File).Rename(tmp, inbox _ name _ ".csv") {
        quit $$$ERROR($$$GeneralError, "Could not rename " _ tmp)
    }
    quit $$$OK
}

}
