/// Indoor humidity per warehouse zone, estimated hour by hour from the outdoor
/// weather loaded by the Data Integration pipeline.
Class BasketOdds.Humidity.Model
{

/// Folder with the plain Python engine (src/python), shared with pytest.
ClassMethod PythonPath() As %String
{
    quit $get(^BasketOdds.Config("pythonPath"), "/home/irisowner/app/src/python")
}

/// Default zones, humidity limits and slotting. Existing rows are kept, so a
/// lot moved by an approved action stays where Sam put it.
ClassMethod Seed() As %Status
{
    set sc = $$$OK
    try {
        set zones = $listbuild(
            $listbuild("DOCK", "Loading dock and staging", 0.55, 15, "Next to the dock doors. Opens for every truck."),
            $listbuild("PERIM", "Perimeter racks", 0.30, 15, "Racks along the outer walls and near the doors, the drafty part of the building."),
            $listbuild("CORE", "Core racks", 0.08, 15, "Interior racks, away from doors and outer walls."))
        set ptr = 0
        while $listnext(zones, ptr, z) {
            set $listbuild(code, name, leak, setpoint, description) = z
            &sql(INSERT OR UPDATE INTO BasketOdds_Data.Zone (code, name, leak, setpoint, description)
                 VALUES (:code, :name, :leak, :setpoint, :description))
            if SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$SQLError, SQLCODE, %msg)) }
        }

        set limits = $listbuild(
            $listbuild("Cookies", 55, 65, "https://www.munters.com/en-ch/industries/food-and-agriculture/confectionery", "Production ideal is 30-40 percent; packed cookies tolerate more, so we watch at 55 and act at 65."),
            $listbuild("Snacks", 55, 65, "", "Popcorn, pretzels and granola bars take up moisture like cookies. Our assumption, same limits as cookies."),
            $listbuild("Candy", 60, 65, "https://www.gcca.org/system/files/Candy_4_0.pdf", "Hard candy should never sit above 60-65 percent."),
            $listbuild("Chocolate", 65, 70, "https://www.callebaut.com/en/confectionery-shelf-life-good-storage-practices", "Callebaut: at most 70 percent."),
            $listbuild("Nuts", 65, 70, "https://postharvest.ucdavis.edu/node/7656", "55-70 percent depending on the nut."),
            $listbuild("Beverage", 60, 70, "", "Cocoa mix cakes when damp. Our assumption."),
            $listbuild("Packaging", 75, 85, "", "Cardboard and ribbon. Our assumption."))
        set ptr = 0
        while $listnext(limits, ptr, l) {
            set $listbuild(category, warn, critical, source, note) = l
            &sql(SELECT COUNT(*) INTO :n FROM BasketOdds_Data.HumidityLimit WHERE category = :category)
            continue:n>0
            &sql(INSERT INTO BasketOdds_Data.HumidityLimit (category, warnAbove, criticalAbove, source, note)
                 VALUES (:category, :warn, :critical, :source, :note))
            if SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$SQLError, SQLCODE, %msg)) }
        }

        set asOf = ##class(BasketOdds.Config).AsOf()
        // Default slotting by category. The contest story says damp air gets into
        // the "draftier parts" of the building, where the soft goods sit.
        &sql(INSERT INTO BasketOdds_Data.LotSlot (lotUid, zoneCode, reason)
             SELECT i.uid,
                    CASE p.productCategory WHEN 'Cookies' THEN 'PERIM' WHEN 'Snacks' THEN 'PERIM' WHEN 'Candy' THEN 'PERIM'
                                    WHEN 'Packaging' THEN 'DOCK' ELSE 'CORE' END,
                    'default for ' || p.productCategory
             FROM SC_Data.ProductInventory i JOIN SC_Data.Product p ON p.uid = i.productId
             WHERE i.uid NOT IN (SELECT lotUid FROM BasketOdds_Data.LotSlot)
             AND (i.storageDate IS NULL OR CAST(i.storageDate AS DATE) <= :asOf))
        if SQLCODE < 0 { $$$ThrowStatus($$$ERROR($$$SQLError, SQLCODE, %msg)) }
        write "Humidity: zones, limits and slotting ready", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Recomputes BasketOdds.Data.ZoneHumidity for every weather hour.
ClassMethod Run() As %Status
{
    set sc = $$$OK
    try {
        set rows = ..Compute(..PythonPath())
        write "Humidity: ", rows, " zone-hours estimated", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Returns the number of zone-hours written.
ClassMethod Compute(pythonPath As %String) As %Integer [ Language = python ]
{
    import sys
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    from basketodds.humidity import zone_conditions

    zones = [(r[0], float(r[1]), float(r[2]))
             for r in iris.sql.exec("SELECT code, leak, setpoint FROM BasketOdds_Data.Zone")]
    weather = iris.sql.exec(
        "SELECT readingHour, temperature, dewPoint, windSpeed, precipitation, relativeHumidity "
        "FROM BasketOdds_Data.WeatherHour WHERE locationUid = 'LOC-WARE-001' ORDER BY readingHour")
    readings = {}
    for zone, hour, temp, rh in iris.sql.exec(
            "SELECT zoneCode, readingHour, temperature, relativeHumidity FROM BasketOdds_Data.ZoneReading"):
        readings[(zone, str(hour)[:19])] = (temp, rh)
    upsert = iris.sql.prepare(
        "INSERT OR UPDATE INTO BasketOdds_Data.ZoneHumidity "
        "(zoneCode, readingHour, temperature, relativeHumidity, dewPoint, outdoorHumidity, outdoorTemperature, "
        "measured, estimatedHumidity) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)")
    n = 0
    for hour, temp, dew, wind, rain, rh in weather:
        if temp is None or dew is None:
            continue
        outdoor = {"temperature": float(temp), "dewPoint": float(dew),
                   "windSpeed": float(wind or 0), "precipitation": float(rain or 0)}
        for code, leak, setpoint in zones:
            c = zone_conditions(outdoor, leak, setpoint)
            # A sensor reading of the zone for that hour wins over the estimate; the estimate is
            # kept next to it so the two can be compared.
            got = readings.get((code, str(hour)[:19]))
            if got is not None and got[1] is not None:
                t_in, rh_in, measured = float(got[0]), int(got[1]), 1
            else:
                t_in, rh_in, measured = c["temperature"], c["relativeHumidity"], 0
            upsert.execute(code, hour, t_in, rh_in, c["dewPoint"],
                           None if rh is None else int(float(rh)), float(temp), measured, c["relativeHumidity"])
            n += 1
    return n
}

}
