/// Weather Data Integration, step 1: polls the weather inbox for CSV files
/// (written by BasketOdds.Weather.Feed) and sends one request per row to the
/// weather process. Processed files move to the archive folder.
Class BasketOdds.DI.BS.WeatherFileService Extends Ens.BusinessService
{

Parameter ADAPTER = "EnsLib.File.InboundAdapter";

Parameter TARGET = "BasketOdds.DI.BP.WeatherProcess";

/// The columns the pipeline needs; a file without any of them is rejected.
Parameter COLUMNS = "location,time,temperature,humidity,dewPoint,precipitation,wind,source";

Method OnInit() As %Status
{
    set inbox = ##class(BasketOdds.Weather.Feed).Inbox()
    set ..Adapter.FilePath = inbox
    set ..Adapter.FileSpec = "*.csv"
    set ..Adapter.ArchivePath = inbox _ "archive/"
    quit $$$OK
}

Method OnProcessInput(pInput As %Stream.Object, Output pOutput As %RegisteredObject) As %Status
{
    set tSC = $$$OK
    try {
        kill header
        while 'pInput.AtEnd {
            set line = $zstrip(pInput.ReadLine(), "<>WC")
            continue:line=""
            if '$data(header) {
                for i = 1:1:$length(line, ",") {
                    set name = $zstrip($piece(line, ",", i), "<>W")
                    set:name'="" header(name) = i
                }
                for i = 1:1:$length(..#COLUMNS, ",") {
                    set name = $piece(..#COLUMNS, ",", i)
                    if '$data(header(name)) {
                        $$$ThrowStatus($$$ERROR($$$GeneralError, "Weather file without column " _ name _ ": " _ pInput.Filename))
                    }
                }
                continue
            }
            set request = ##class(BasketOdds.DI.Message.WeatherRequest).%New()
            for i = 1:1:$length(..#COLUMNS, ",") {
                set name = $piece(..#COLUMNS, ",", i)
                set $property(request, name) = $zstrip($piece(line, ",", header(name)), "<>W")
            }
            // Async: the process runs with a pool, so hours are saved in parallel.
            // Each one is keyed by location and hour, and failures go to the Event Log.
            $$$ThrowOnError(..SendRequestAsync(..#TARGET, request))
        }
    } catch ex {
        set tSC = ex.AsStatus()
    }
    quit tSC
}

}
