/// Task 3: finds humidity spells in the next 7 days, zone by zone, and opens
/// one SCO issue per spell, written as a corrective-action record.
Class BasketOdds.Humidity.Assess
{

Parameter DAYS = 7;

Parameter OWNER = "Warehouse shift lead";

/// Runs the whole assessment. Safe to run again: spells and issues are
/// keyed by zone and first hour, so a re-run updates instead of duplicating.
/// A spell of an earlier run that the new weather no longer shows (the forecast
/// changed, or a sensor reading replaced the estimate) is removed and its SCO
/// issue closed as no longer valid.
ClassMethod Run(Output spells As %Integer) As %Status
{
    set sc = $$$OK
    set spells = 0
    try {
        do ##class(BasketOdds.Humidity.Rules).Reset()
        set asOf = ##class(BasketOdds.Config).AsOf()
        set from = $zdate(asOf, 3) _ " 00:00:00"
        set to = $zdate(asOf + ..#DAYS, 3) _ " 00:00:00"
        set kept = ""
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT code, name FROM BasketOdds_Data.Zone ORDER BY code")
        while rs.%Next() {
            set limits = ##class(BasketOdds.Humidity.Rules).ZoneLimits(rs.code)
            continue:limits=""
            kill found
            do ..FindSpells(rs.code, limits, from, to, .found)
            for i = 1:1:$get(found) {
                $$$ThrowOnError(..Record(rs.code, rs.name, limits, found(i), asOf, .uid))
                set spells = spells + 1, kept(uid) = ""
            }
        }
        set closed = 0
        set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM BasketOdds_Data.HumiditySpell WHERE startHour >= ?", from)
        while rs.%Next() {
            continue:$data(kept(rs.uid))
            $$$ThrowOnError(##class(BasketOdds.SCO.Issues).Close(rs.uid, "The new weather no longer shows this spell", $username, "noLongerValid"))
            $$$ThrowOnError(##class(BasketOdds.Data.HumiditySpell).UidIndexDelete(rs.uid))
            set closed = closed + 1
        }
        do ##class(BasketOdds.SCO.Choice).Sweep()
        write "Humidity: ", spells, " spell(s) in the next ", ..#DAYS, " days, one issue each",
            $select(closed: "; " _ closed _ " earlier spell(s) no longer seen, issues closed", 1: ""), !
        // The pipeline's message count for /health, read here where the message log is readable.
        do ##class(BasketOdds.API.Health).SavePipeline()
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// found(n) = $listbuild(start, end, hours, peak, peakHour, critical 0/1, measured hours)
ClassMethod FindSpells(zone As %String, limits As %List, from As %String, to As %String, ByRef found)
{
    set warn = $list(limits, 1)
    set critical = $list(limits, 2)
    set sql = "SELECT readingHour, relativeHumidity, measured FROM BasketOdds_Data.ZoneHumidity "
        _ "WHERE zoneCode = ? AND readingHour >= ? AND readingHour < ? ORDER BY readingHour"
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql, zone, from, to)
    set open = 0
    while rs.%Next() {
        set rh = rs.relativeHumidity
        if rh > warn {
            if 'open {
                set open = 1, start = rs.readingHour, peak = rh, peakHour = rs.readingHour, hours = 0, crit = 0, measured = 0
            }
            set hours = hours + 1, last = rs.readingHour, measured = measured + rs.measured
            if rh > peak {
                set peak = rh, peakHour = rs.readingHour
            }
            set:rh>critical crit = 1
        } elseif open {
            set open = 0
            set found($increment(found)) = $listbuild(start, last, hours, peak, peakHour, crit, measured)
        }
    }
    if open {
        set found($increment(found)) = $listbuild(start, last, hours, peak, peakHour, crit, measured)
    }
}

ClassMethod Record(zone As %String, zoneName As %String, limits As %List, spell As %List, asOf As %Date, Output uid As %String) As %Status
{
    set $listbuild(start, end, hours, peak, peakHour, crit, measured) = spell
    set $listbuild(warn, critical, category) = limits
    set uid = "HUM-" _ zone _ "-" _ $translate($extract(start, 1, 13), "- :", "")

    // Stock exposed: categories in the zone whose own watch limit the peak passes. A lot that
    // expires by the next working day goes to the write-off, not to this list: every count of
    // the spell (issue, options, screens) is of the lots that stay.
    set sql = "SELECT %EXACT(p.productCategory) AS category, COUNT(*) AS lots, SUM(i.quantity) AS units "
        _ "FROM BasketOdds_Data.LotSlot s "
        _ "JOIN SC_Data.ProductInventory i ON i.uid = s.lotUid "
        _ "JOIN SC_Data.Product p ON p.uid = i.productId "
        _ "JOIN BasketOdds_Data.HumidityLimit l ON l.category = p.productCategory "
        _ "WHERE s.zoneCode = ? AND i.quantity > 0 AND CAST(i.expirationDate AS DATE) > ? AND l.warnAbove < ? "
        _ "GROUP BY %EXACT(p.productCategory) ORDER BY 2 DESC"
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql, zone, ##class(BasketOdds.SCO.AnalysisContext).ShipDay(asOf), peak)
    set lots = 0, units = 0, cats = ""
    while rs.%Next() {
        set lots = lots + rs.lots, units = units + rs.units
        set cats = cats _ $listbuild(rs.category)
    }
    set categories = $listtostring(cats, ", ")

    // Corrective action. Under the action limit (a watch spell) nothing is
    // moved: the stock is checked and the zone watched, as the SCO issue
    // analysis recommends. Over it: if the core racks stay under the limit
    // during the spell, moving the stock there is the cheapest fix; otherwise
    // dry the zone.
    set coreMax = ..MaxHumidity("CORE", start, end)
    if 'crit {
        set action = "Check " _ lots _ " lots (" _ units _ " units) of " _ categories _ " in " _ zoneName
            _ ": humidity reaches " _ peak _ "%, over the " _ warn _ "% watch limit and under the " _ critical
            _ "% action limit. Nothing to move unless the forecast passes " _ critical _ "%."
    } elseif (zone '= "CORE") && (coreMax '= "") && (coreMax <= warn) {
        set action = "Move " _ lots _ " lots (" _ units _ " units) of " _ categories _ " from " _ zoneName
            _ " to the core racks " _ $select(##class(BasketOdds.Cube.Fn).Day(start) = asOf && ($extract(start, 12, 16) = "00:00"): "now, the spell is already under way", 1: "before " _ ..Plain(start)) _ ". The core stays at or below " _ coreMax _ "% in this period."
    } else {
        set action = "Run the dehumidifier in " _ zoneName _ " and keep the dock doors shut between trucks (the damp air comes in there) from "
            _ ..Plain(start) _ " until " _ ..Plain(end) _ "."
    }
    set verification = "After " _ ..Plain(end) _ ": open one case per exposed lot, check texture and packaging, and write the result on this issue."

    set obj = ##class(BasketOdds.Data.HumiditySpell).UidIndexOpen(uid)
    set:'$isobject(obj) obj = ##class(BasketOdds.Data.HumiditySpell).%New()
    set obj.uid = uid, obj.zoneCode = zone, obj.startHour = start, obj.endHour = end, obj.hours = hours
    set obj.peakHumidity = peak, obj.peakHour = peakHour, obj.riskLevel = $select(crit: "Critical", 1: "Watch")
    set obj.limitCategory = category, obj.warnAbove = warn, obj.criticalAbove = critical
    set obj.lots = lots, obj.units = units, obj.categories = categories
    set obj.action = action, obj.owner = ..#OWNER, obj.verification = verification, obj.assessedAsOf = asOf
    set obj.measuredHours = measured
    $$$ThrowOnError(obj.%Save())

    // SCO keeps issue text short (description 128, issueData 512 characters),
    // so the issue carries the numbers and the full corrective-action record
    // stays in BasketOdds_Data.HumiditySpell under the same uid.
    set ctx = "BasketOdds.SCO.AnalysisContext", expiring = $classmethod(ctx, "ZoneValue", zone, asOf, peak, $classmethod(ctx, "ShipDay", asOf))
    set data = {
        "zone": (zone),
        "peakRH": (peak),
        "peakHour": (peakHour),
        "watchAbove": (warn),
        "actAbove": (critical),
        "limitCategory": (category),
        "hoursAbove": (hours),
        "from": (start),
        "to": (end),
        "lots": (lots),
        "units": (units),
        "action": ($select('crit: "check lots", action [ "core racks": "move to core racks", 1: "dehumidify zone")),
        "owner": (..#OWNER),
        "record": "BasketOdds_Data.HumiditySpell",
        "estimated": (measured < hours),
        "measuredHours": (measured)
    }
    do data.%Set("estimated", measured < hours, "boolean")
    set data = data.%ToJSON()
    if $length(data) > 512 {
        quit $$$ERROR($$$GeneralError, "Issue data for " _ uid _ " is " _ $length(data) _ " characters, SCO keeps 512")
    }
    set issue = {
        "uid": (uid),
        "description": ($extract("Humidity " _ $select(crit: "critical", 1: "watch") _ ": " _ zoneName _ " " _ peak
            _ "% " _ ..Plain(peakHour) _ " (" _ category _ ": watch " _ warn _ "%, act " _ critical _ "%), " _ lots _ " lots"
            _ $select(expiring: ", " _ expiring _ " more to the write-off", 1: ""), 1, 128)),
        "triggerType": "externalEvent",
        "triggerObjectId": "BasketOdds.Humidity.Assess",
        "impactedObjectType": "Location",
        "impactedObjectId": "LOC-WARE-001",
        "status": "open",
        "severity": ($select(crit: 2, 1: 3)),
        "urgency": ($select(##class(BasketOdds.Cube.Fn).Day(start) - asOf <= 1: 1, crit: 2, 1: 3)),
        "processName": (##class(BasketOdds.SCO.AnalysisContext).#ITEM),
        "issueData": (data)
    }
    quit ##class(BasketOdds.SCO.Issues).Upsert(issue)
}

ClassMethod MaxHumidity(zone As %String, from As %String, to As %String) As %Integer
{
    &sql(SELECT MAX(relativeHumidity) INTO :peak FROM BasketOdds_Data.ZoneHumidity
         WHERE zoneCode = :zone AND readingHour >= :from AND readingHour <= :to)
    quit $select(SQLCODE = 0: peak, 1: "")
}

/// "Mon Dec 14, 08:00" from "2026-12-14 08:00:00".
ClassMethod Plain(timestamp As %String) As %String
{
    set day = ##class(BasketOdds.Cube.Fn).Day(timestamp)
    set text = $zdate(day, 2)
    quit $piece("Sun Mon Tue Wed Thu Fri Sat", " ", $zdate(day, 10) + 1) _ " "
        _ $piece(text, " ", 2) _ " " _ (+$piece(text, " ", 1)) _ ", " _ $extract(timestamp, 12, 16)
}

}
