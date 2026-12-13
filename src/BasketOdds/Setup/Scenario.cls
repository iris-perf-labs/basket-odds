/// Our own dataset as an input you switch on and off (contest bonus "build your own dataset").
/// data/scenarios/storm-week holds a winter storm at the warehouse: the weather in the same CSV
/// the Data Integration pipeline reads, one humidity sensor per zone, and the supply shipments the
/// storm delays, in the SCO data model columns. See data/scenarios/storm-week/README.md.
///
///   do ##class(BasketOdds.Setup.Scenario).Load("storm-week")   switch it on
///   do ##class(BasketOdds.Setup.Scenario).Load("base")         back to the contest data
///
/// Everything a scenario changes is written down first, so "base" puts back exactly what was there.
/// The files are checked before anything changes: a wrong file changes nothing.
Class BasketOdds.Setup.Scenario
{

Parameter NAMES = "storm-week";

Parameter WEATHERHEADER = "location,time,temperature,humidity,dewPoint,precipitation,wind,source";

Parameter READINGSHEADER = "zone,sensor,time,temperature,humidity";

Parameter SHIPMENTSHEADER = "ID,SupplierId,Status,ETA,StormETA,Reason";

ClassMethod Root() As %String
{
    quit $get(^BasketOdds.Config("scenarioDir"), "/home/irisowner/app/data/scenarios/")
}

/// Name of the scenario switched on, or "" for the contest data.
ClassMethod Current() As %String
{
    quit $get(^BasketOdds.Config("scenario"))
}

ClassMethod Load(name As %String, runOdds As %Boolean = 1) As %Status
{
    set sc = $$$OK
    try {
        if name = "base" {
            if ..Current() = "" {
                write "Scenario: the contest data is already in use", !
                quit
            }
            $$$ThrowOnError(..Restore())
        } else {
            if (","_..#NAMES_",") '[ (","_name_",") {
                $$$ThrowStatus($$$ERROR($$$GeneralError, "No scenario " _ name _ "; there is " _ ..#NAMES _ " and base"))
            }
            if ..Current() = name {
                write "Scenario: ", name, " is already in use", !
                quit
            }
            if ..Current() '= "" {
                $$$ThrowOnError(..Restore())
            }
            set dir = ##class(%File).NormalizeDirectory(..Root() _ name)
            $$$ThrowOnError(..Validate(dir, .weather, .readings, .shipments))
            $$$ThrowOnError(..Apply(name, dir, weather, .readings, .shipments))
        }
        $$$ThrowOnError(..Recompute(runOdds))
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Reads the three files and refuses them, with the reasons, before anything changes.
/// readings(n) = $listbuild(zone, sensor, hour, temperature, rh); shipments(uid) = $listbuild(eta, stormEta)
ClassMethod Validate(dir As %String, Output weather As %Integer, Output readings, Output shipments) As %Status
{
    kill readings, shipments
    set weather = 0, errors = ""
    set n = ..Lines(dir _ "weather.csv", ..#WEATHERHEADER, .errors, .lines)
    for i = 1:1:n {
        set row = lines(i)
        if ($length(row, ",") '= 8) || ($piece(row, ",") '= "LOC-WARE-001") || '..IsHour($piece(row, ",", 2)) {
            set errors = errors _ $listbuild("weather.csv line " _ (i + 1) _ " is not a warehouse hour")
            continue
        }
        set weather = weather + 1
    }
    set n = ..Lines(dir _ "zone-readings.csv", ..#READINGSHEADER, .errors, .lines)
    for i = 1:1:n {
        set $listbuild(zone, sensor, time, temp, rh) = $listfromstring(lines(i), ",")
        set hour = $translate(time, "T", " ") _ ":00"
        &sql(SELECT COUNT(*) INTO :known FROM BasketOdds_Data.Zone WHERE code = :zone)
        if 'known {
            set errors = errors _ $listbuild("zone-readings.csv line " _ (i + 1) _ ": no zone " _ zone)
        } elseif '..IsHour(time) || '$isvalidnum(rh, 0, 0, 100) || '$isvalidnum(temp) {
            set errors = errors _ $listbuild("zone-readings.csv line " _ (i + 1) _ " is not zone, sensor, hour, degrees, whole percent")
        } elseif $data(seen(zone, hour)) {
            set errors = errors _ $listbuild("zone-readings.csv line " _ (i + 1) _ ": second reading of " _ zone _ " at " _ hour)
        } else {
            set seen(zone, hour) = "", readings($increment(readings)) = $listbuild(zone, sensor, hour, temp, rh)
        }
    }
    set n = ..Lines(dir _ "supply-shipments.csv", ..#SHIPMENTSHEADER, .errors, .lines)
    for i = 1:1:n {
        set $listbuild(uid, supplier, status, eta, stormEta) = $listfromstring(lines(i), ",")
        set now = "", nowStatus = ""
        &sql(SELECT estimatedTimeOfArrival, status INTO :now, :nowStatus FROM SC_Data.SupplyShipment WHERE uid = :uid)
        if SQLCODE '= 0 {
            set errors = errors _ $listbuild("supply-shipments.csv line " _ (i + 1) _ ": no supply shipment " _ uid)
        } elseif ($zconvert(nowStatus, "U") '= "SHIPPED") || ($extract(now, 1, 19) '= eta) {
            set errors = errors _ $listbuild("supply-shipments.csv line " _ (i + 1) _ ": " _ uid _ " is " _ nowStatus _ " with ETA " _ $extract(now, 1, 19) _ " in SCO, the file expects SHIPPED with " _ eta)
        } elseif (stormEta '? 4N1"-"2N1"-"2N1" "2N1":"2N1":"2N) || ($zdateh($extract(stormEta, 1, 10), 3, , , , , , , "") = "") || (stormEta ']] eta) {
            set errors = errors _ $listbuild("supply-shipments.csv line " _ (i + 1) _ ": the storm ETA must be a later time")
        } else {
            set shipments(uid) = $listbuild(eta, stormEta)
        }
    }
    set:weather=0 errors = errors _ $listbuild("weather.csv has no hours")
    set:$get(readings)=0 errors = errors _ $listbuild("zone-readings.csv has no readings")
    quit:errors="" $$$OK
    set shown = $list(errors, 1, $select($listlength(errors) > 5: 5, 1: $listlength(errors)))
    quit $$$ERROR($$$GeneralError, "Scenario files refused, nothing changed (" _ $listlength(errors) _ " problem(s)): " _ $listtostring(shown, "; "))
}

/// lines(n) = data line n; returns the count. A missing file or another header is an error.
ClassMethod Lines(file As %String, header As %String, ByRef errors, Output lines) As %Integer
{
    kill lines
    set lines = 0
    if '##class(%File).Exists(file) {
        set errors = errors _ $listbuild("missing " _ file)
        quit 0
    }
    set stream = ##class(%Stream.FileCharacter).%New()
    do stream.LinkToFile(file)
    if $zstrip(stream.ReadLine(), ">", $char(13)) '= header {
        set errors = errors _ $listbuild(##class(%File).GetFilename(file) _ " must start with " _ header)
        quit 0
    }
    while 'stream.AtEnd {
        set row = $zstrip(stream.ReadLine(), ">", $char(13))
        continue:row=""
        set lines($increment(lines)) = row
    }
    quit lines
}

ClassMethod IsHour(time As %String) As %Boolean
{
    quit (time ? 4N1"-"2N1"-"2N1"T"2N1":00") && ($zdateh($extract(time, 1, 10), 3, , , , , , , "") '= "")
}

ClassMethod Apply(name As %String, dir As %String, hours As %Integer, ByRef readings, ByRef shipments) As %Status
{
    // Supply shipments: the ETA in SCO before the storm is kept, then pushed.
    set uid = "", SQLCODE = 0
    for {
        set uid = $order(shipments(uid), 1, pair)
        quit:uid=""
        set $listbuild(eta, stormEta) = pair
        set ^BasketOdds.Scenario("eta", uid) = eta
        &sql(UPDATE SC_Data.SupplyShipment SET estimatedTimeOfArrival = :stormEta WHERE uid = :uid)
        if SQLCODE < 0 { quit }
    }
    quit:SQLCODE<0 $$$ERROR($$$SQLError, SQLCODE, $get(%msg))

    // Sensor readings.
    &sql(DELETE FROM BasketOdds_Data.ZoneReading)
    for i = 1:1:readings {
        set $listbuild(zone, sensor, hour, temp, rh) = readings(i)
        &sql(INSERT INTO BasketOdds_Data.ZoneReading (zoneCode, sensorId, readingHour, temperature, relativeHumidity, source)
             VALUES (:zone, :sensor, :hour, :temp, :rh, :name))
        quit:SQLCODE<0
    }
    quit:SQLCODE<0 $$$ERROR($$$SQLError, SQLCODE, $get(%msg))
    set ^BasketOdds.Config("scenario") = name

    // Weather: through the same Data Integration pipeline as the forecast.
    set since = $zdatetime($horolog, 3)
    set inbox = ##class(BasketOdds.Weather.Feed).Inbox()
    set file = "weather-" _ name _ "-" _ $translate($zdatetime($horolog, 8), ": ", "")
    if '##class(%File).CopyFile(dir _ "weather.csv", inbox _ file _ ".tmp") || '##class(%File).Rename(inbox _ file _ ".tmp", inbox _ file _ ".csv") {
        quit $$$ERROR($$$GeneralError, "Could not drop the scenario weather in " _ inbox)
    }
    $$$QuitOnError(##class(BasketOdds.Setup.Production).WaitForWeather(hours, since))
    write "Scenario: ", name, " on: ", hours, " weather hours, ", readings, " sensor readings, ",
        $select($data(shipments): ..Count(.shipments), 1: 0), " supply shipments delayed", !
    quit $$$OK
}

/// 1 when the scenario moved this shipment's ETA. Called from SQL by the engine
/// (source.py), which then trusts that ETA instead of the usual travel time.
ClassMethod MovedEta(uid As %String) As %Integer [ SqlName = Scenario_MovedEta, SqlProc ]
{
    quit $select(uid = "": 0, 1: ''$data(^BasketOdds.Scenario("eta", uid)))
}

/// Puts back what the scenario changed: the SCO ETAs, no sensor readings, the forecast.
ClassMethod Restore() As %Status
{
    set uid = "", n = 0, SQLCODE = 0
    for {
        set uid = $order(^BasketOdds.Scenario("eta", uid), 1, eta)
        quit:uid=""
        &sql(UPDATE SC_Data.SupplyShipment SET estimatedTimeOfArrival = :eta WHERE uid = :uid)
        quit:SQLCODE<0
        kill ^BasketOdds.Scenario("eta", uid)
        set n = n + 1
    }
    quit:SQLCODE<0 $$$ERROR($$$SQLError, SQLCODE, $get(%msg))
    &sql(DELETE FROM BasketOdds_Data.ZoneReading)
    set was = ..Current()
    kill ^BasketOdds.Config("scenario")
    set since = $zdatetime($horolog, 3)
    $$$QuitOnError(##class(BasketOdds.Weather.Feed).Fetch($get(^BasketOdds.Config("weatherMode"), "snapshot"), , .rows))
    $$$QuitOnError(##class(BasketOdds.Setup.Production).WaitForWeather(rows, since))
    write "Scenario: ", was, " off: ", n, " ETAs put back, sensor readings removed, forecast reloaded", !
    quit $$$OK
}

/// Humidity per zone, spells and their SCO issues, the humidity cube, and (unless told not to) the odds,
/// the data health and the promised orders.
ClassMethod Recompute(runOdds As %Boolean) As %Status
{
    $$$QuitOnError(##class(BasketOdds.Humidity.Model).Run())
    $$$QuitOnError(##class(BasketOdds.Humidity.Assess).Run())
    // Only the humidity cube reads what a scenario changes; the others stand on deliveries,
    // lots and store orders, which it leaves alone.
    $$$QuitOnError(##class(%DeepSee.Utils).%BuildCube("BOZoneHumidity", 0, 0))
    if runOdds {
        $$$QuitOnError(##class(BasketOdds.Engine.Odds).Run())
        $$$QuitOnError(##class(BasketOdds.Engine.Health).Run())
        $$$QuitOnError(##class(BasketOdds.Engine.Promises).CheckAll())
    }
    quit $$$OK
}

ClassMethod Count(ByRef array) As %Integer
{
    set n = 0, k = ""
    for {
        set k = $order(array(k))
        quit:k=""
        set n = n + 1
    }
    quit n
}

/// How far the estimate is from the sensors, per zone: what GET /status shows under sensors.
ClassMethod Sensors() As %DynamicArray
{
    set out = []
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT zoneCode, COUNT(*) AS n, AVG(relativeHumidity - estimatedHumidity) AS bias, "
        _ "AVG(ABS(relativeHumidity - estimatedHumidity)) AS mae, MAX(relativeHumidity) AS peak "
        _ "FROM BasketOdds_Data.ZoneHumidity WHERE measured = 1 GROUP BY zoneCode ORDER BY zoneCode")
    while rs.%Next() {
        do out.%Push(..SensorRow(rs.zoneCode, rs.n, rs.bias, rs.mae, rs.peak))
    }
    quit out
}

/// One zone of GET /status sensors. Also gives the explain check the shape of
/// a row when no scenario with sensors is on.
ClassMethod SensorRow(zone As %String, n As %Integer, bias As %Numeric, mae As %Numeric, peak As %Numeric) As %DynamicObject
{
    quit {"zone": (zone), "readings": (+n), "bias": ($fnumber(bias, "", 1) + 0),
        "meanAbsError": ($fnumber(mae, "", 1) + 0), "peakMeasured": (+peak)}
}

}
