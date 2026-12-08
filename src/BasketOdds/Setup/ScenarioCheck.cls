/// The storm week dataset: its files are what the README says, a wrong file is refused before
/// anything changes, and (roundTrip = 1, the %UnitTest) switching it on changes exactly the weather,
/// the sensors and the delayed shipments, and switching it off puts every value back.
Class BasketOdds.Setup.ScenarioCheck
{

ClassMethod Run(roundTrip As %Boolean = 0) As %Status
{
    set sc = $$$OK, errors = "", trip = ""
    try {
        set dir = ##class(%File).NormalizeDirectory(##class(BasketOdds.Setup.Scenario).Root() _ "storm-week")
        set before = ##class(BasketOdds.Setup.Scenario).Current()

        // The files as published, when the contest data is in use.
        if before = "" {
            $$$ThrowOnError(##class(BasketOdds.Setup.Scenario).Validate(dir, .weather, .readings, .shipments))
            set:weather'=168 errors = errors _ $listbuild("weather.csv has " _ weather _ " hours, 7 days are 168")
            set:readings'=501 errors = errors _ $listbuild("zone-readings.csv has " _ readings _ " readings, 3 zones x 168 hours less 3 offline are 501")
            set:##class(BasketOdds.Setup.Scenario).Count(.shipments)'=21 errors = errors _ $listbuild("supply-shipments.csv delays " _ ##class(BasketOdds.Setup.Scenario).Count(.shipments) _ " shipments, the README says 21")
        }

        // Negative test: a copy with an unknown zone, a second reading of the same hour and a
        // shipment whose ETA is not the one in SCO is refused with the three reasons, and nothing changes.
        set bad = ##class(%File).NormalizeDirectory(##class(%File).TempFilename() _ "-scenario")
        do ##class(%File).CreateDirectoryChain(bad)
        for f = "weather.csv", "zone-readings.csv", "supply-shipments.csv" {
            do ##class(%File).CopyFile(dir _ f, bad _ f)
        }
        set out = ##class(%Stream.FileCharacter).%New()
        do out.LinkToFile(bad _ "zone-readings.csv")
        do out.MoveToEnd()
        do out.WriteLine("ATTIC,RH-ATTIC-01,2026-12-12T10:00,12.0,70")
        do out.WriteLine("CORE,RH-CORE-01,2026-12-11T00:00,15.0,40")
        do out.%Save()
        kill out
        set out = ##class(%Stream.FileCharacter).%New()
        do out.LinkToFile(bad _ "supply-shipments.csv")
        do out.MoveToEnd()
        set first = ""
        &sql(SELECT TOP 1 uid INTO :first FROM SC_Data.SupplyShipment WHERE status = 'SHIPPED' ORDER BY uid)
        do out.WriteLine(first _ ",SUP-0001,Shipped,1999-01-01 09:00:00,1999-01-03 09:00:00,wrong ETA")
        do out.%Save()
        kill out
        &sql(SELECT COUNT(*) INTO :readingsBefore FROM BasketOdds_Data.ZoneReading)
        set refused = ##class(BasketOdds.Setup.Scenario).Validate(bad, .w2, .r2, .s2)
        set text = $system.Status.GetErrorText(refused)
        set:$$$ISOK(refused) errors = errors _ $listbuild("a broken scenario folder was accepted")
        set:text'["no zone ATTIC" errors = errors _ $listbuild("the unknown zone was not named")
        set:text'["second reading of CORE" errors = errors _ $listbuild("the repeated reading was not named")
        set:text'["the file expects SHIPPED with 1999-01-01" errors = errors _ $listbuild("the wrong ETA was not named")
        set:$$$ISOK(##class(BasketOdds.Setup.Scenario).Load("hurricane", 0)) errors = errors _ $listbuild("an unknown scenario name was accepted")
        &sql(SELECT COUNT(*) INTO :readingsAfter FROM BasketOdds_Data.ZoneReading)
        set:readingsAfter'=readingsBefore errors = errors _ $listbuild("a refused scenario changed the sensor readings")
        do ##class(%File).RemoveDirectoryTree(bad)

        if roundTrip && (before = "") {
            set trip = ..RoundTrip(dir, .errors)
        }
        write "Scenario check: storm week files as documented, broken files refused with their reasons",
            $select(trip'="": ", " _ trip, 1: ""), !
    } catch ex {
        set sc = ex.AsStatus()
        // Never leave the storm switched on after a failed check.
        if (..Current() '= "") && ($get(before) = "") {
            do ##class(BasketOdds.Setup.Scenario).Load("base", 0)
        }
    }
    if $$$ISOK(sc) && (errors '= "") {
        set sc = $$$ERROR($$$GeneralError, "Scenario differs: " _ $listtostring(errors, "; "))
    }
    quit sc
}

ClassMethod Current() As %String
{
    quit ##class(BasketOdds.Setup.Scenario).Current()
}

/// Switches the storm on and off again and compares every changed value with the files and with
/// what was there before.
ClassMethod RoundTrip(dir As %String, ByRef errors) As %String
{
    $$$ThrowOnError(##class(BasketOdds.Setup.Scenario).Validate(dir, , , .shipments))
    set probe = "2026-12-15 09:00:00"
    &sql(SELECT relativeHumidity, precipitation INTO :rhBase, :rainBase FROM BasketOdds_Data.WeatherHour
         WHERE locationUid = 'LOC-WARE-001' AND readingHour = :probe)
    &sql(SELECT COUNT(*) INTO :spellsBase FROM BasketOdds_Data.HumiditySpell)

    $$$ThrowOnError(##class(BasketOdds.Setup.Scenario).Load("storm-week", 0))
    &sql(SELECT COUNT(*) INTO :n FROM BasketOdds_Data.ZoneReading)
    set:n'=501 errors = errors _ $listbuild("storm on: " _ n _ " sensor readings, the file has 501")
    &sql(SELECT COUNT(*) INTO :m FROM BasketOdds_Data.ZoneHumidity WHERE measured = 1)
    set:m'=501 errors = errors _ $listbuild("storm on: " _ m _ " zone-hours use a reading, 501 expected")
    &sql(SELECT COUNT(*) INTO :bad FROM BasketOdds_Data.ZoneHumidity h JOIN BasketOdds_Data.ZoneReading r
         ON r.zoneCode = h.zoneCode AND r.readingHour = h.readingHour WHERE h.relativeHumidity <> r.relativeHumidity)
    set:bad errors = errors _ $listbuild("storm on: " _ bad _ " zone-hours differ from their reading")
    set moved = 0, uid = ""
    for {
        set uid = $order(shipments(uid), 1, pair)
        quit:uid=""
        &sql(SELECT estimatedTimeOfArrival INTO :eta FROM SC_Data.SupplyShipment WHERE uid = :uid)
        set:$extract(eta, 1, 19)=$list(pair, 2) moved = moved + 1
    }
    set:moved'=21 errors = errors _ $listbuild("storm on: " _ moved _ " of 21 shipments carry the storm ETA")
    &sql(SELECT relativeHumidity, precipitation INTO :rhStorm, :rainStorm FROM BasketOdds_Data.WeatherHour
         WHERE locationUid = 'LOC-WARE-001' AND readingHour = :probe)
    set:(+rhStorm'=98)||(+rainStorm'=4) errors = errors _ $listbuild("storm on: weather at " _ probe _ " is " _ rhStorm _ "% and " _ rainStorm _ " mm, the file says 98% and 4.0 mm")
    &sql(SELECT COUNT(*), SUM(measuredHours) INTO :spells, :measuredHours FROM BasketOdds_Data.HumiditySpell)
    set:'measuredHours errors = errors _ $listbuild("storm on: no humidity spell stands on sensor readings")
    set sensors = ##class(BasketOdds.Setup.Scenario).Sensors()
    set:sensors.%Size()'=3 errors = errors _ $listbuild("storm on: " _ sensors.%Size() _ " zones compared with a sensor, 3 expected")
    set again = ##class(BasketOdds.Setup.Scenario).Load("storm-week", 0)
    &sql(SELECT COUNT(*) INTO :n2 FROM BasketOdds_Data.ZoneReading)
    set:$$$ISERR(again)||(n2'=501) errors = errors _ $listbuild("switching the storm on twice changed something")

    $$$ThrowOnError(##class(BasketOdds.Setup.Scenario).Load("base", 0))
    set back = 0, uid = ""
    for {
        set uid = $order(shipments(uid), 1, pair)
        quit:uid=""
        &sql(SELECT estimatedTimeOfArrival INTO :eta FROM SC_Data.SupplyShipment WHERE uid = :uid)
        set:$extract(eta, 1, 19)=$list(pair, 1) back = back + 1
    }
    set:back'=21 errors = errors _ $listbuild("storm off: " _ back _ " of 21 ETAs are back")
    &sql(SELECT COUNT(*) INTO :n FROM BasketOdds_Data.ZoneReading)
    &sql(SELECT COUNT(*) INTO :m FROM BasketOdds_Data.ZoneHumidity WHERE measured = 1)
    set:n+m errors = errors _ $listbuild("storm off: " _ n _ " readings and " _ m _ " measured zone-hours left")
    &sql(SELECT relativeHumidity, precipitation INTO :rhBack, :rainBack FROM BasketOdds_Data.WeatherHour
         WHERE locationUid = 'LOC-WARE-001' AND readingHour = :probe)
    set:(rhBack'=rhBase)||(rainBack'=rainBase) errors = errors _ $listbuild("storm off: weather at " _ probe _ " is not the forecast again")
    &sql(SELECT COUNT(*) INTO :spellsBack FROM BasketOdds_Data.HumiditySpell)
    set:spellsBack'=spellsBase errors = errors _ $listbuild("storm off: " _ spellsBack _ " humidity spells, " _ spellsBase _ " before the storm")
    set:..Current()'="" errors = errors _ $listbuild("storm off: the scenario is still " _ ..Current())
    quit "storm on and off: 501 readings, 21 ETAs moved and put back, " _ spells _ " spells with the storm, " _ spellsBack _ " after"
}

}
