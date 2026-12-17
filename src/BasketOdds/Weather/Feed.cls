/// Weather for the warehouse, as a CSV file in the weather inbox, where the weather
/// Data Integration pipeline picks it up. The fetch itself runs in the SCO production:
/// BasketOdds.DI.BS.WeatherFetchService hands it to BasketOdds.DI.BO.OpenMeteoOperation
/// (HTTP outbound adapter), so every call is in the message trace.
///
/// Two sources, same file format:
///   snapshot  a recorded Open-Meteo answer kept in the repo (default): the app
///             works offline and the story is the same whenever it runs
///   live      the Open-Meteo forecast API (no key), at the coordinates SCO holds for
///             the location; if it fails or times out, the snapshot is used and the
///             reason is in the Event Log
Class BasketOdds.Weather.Feed
{

Parameter LOCATION = "LOC-WARE-001";

Parameter SNAPSHOT = "/home/irisowner/app/data/weather/open-meteo-harrisburg.json";

Parameter SSLCONFIG = "BasketOdds";

ClassMethod Inbox() As %String
{
    quit $get(^BasketOdds.Config("weatherInbox"), "/home/irisowner/app/inbox/weather/")
}

/// Asks the production for one CSV in the inbox. Returns the source actually used in source.
ClassMethod Fetch(mode As %String = "snapshot", Output source As %String, Output rows As %Integer) As %Status
{
    set sc = $$$OK
    try {
        set request = ##class(BasketOdds.DI.Message.WeatherFetch).%New()
        set request.location = ..#LOCATION, request.mode = mode
        $$$ThrowOnError(##class(Ens.Director).CreateBusinessService("BasketOdds.DI.BS.WeatherFetchService", .service))
        $$$ThrowOnError(service.ProcessInput(request, .answer))
        set source = answer.source, rows = answer.rows
        write "Weather: ", rows, " hours written to the inbox for ", answer.location, " (", answer.latitude, ", ", answer.longitude, ", from SCO), ", source, !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Latitude and longitude of an SCO location: its latitude and longitude fields, or
/// the "lat, lon" coordinates field when those are empty.
ClassMethod Coordinates(location As %String, Output lat As %String, Output lon As %String) As %Status
{
    set (lat, lon) = ""
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT latitude, longitude, coordinates FROM SC_Data.Location WHERE uid = ?", location)
    quit:rs.%SQLCODE<0 $$$ERROR($$$GeneralError, "SC_Data.Location: " _ rs.%Message)
    quit:'rs.%Next() $$$ERROR($$$GeneralError, "Location " _ location _ " is not in SCO")
    set lat = rs.latitude, lon = rs.longitude
    if (lat = "") || (lon = "") {
        set lat = $zstrip($piece(rs.coordinates, ",", 1), "<>W"), lon = $zstrip($piece(rs.coordinates, ",", 2), "<>W")
    }
    if (lat = "") || (lon = "") || '$isvalidnum(lat) || '$isvalidnum(lon) || (lat < -90) || (lat > 90) || (lon < -180) || (lon > 180) {
        quit $$$ERROR($$$GeneralError, "Location " _ location _ " has no coordinates in SCO")
    }
    set lat = +lat, lon = +lon
    quit $$$OK
}

ClassMethod ReadSnapshot() As %DynamicObject
{
    set file = ##class(%Stream.FileCharacter).%New()
    $$$ThrowOnError(file.LinkToFile($get(^BasketOdds.Config("weatherSnapshot"), ..#SNAPSHOT)))
    quit ##class(%DynamicObject).%FromJSON(file)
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
ClassMethod WriteCsv(data As %DynamicObject, source As %String, location As %String, Output rows As %Integer) As %Status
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
        do file.WriteLine(location _ "," _ h.time.%Get(i) _ "," _ h."temperature_2m".%Get(i)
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
