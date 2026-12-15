/// Registers the Basket Odds KPIs in SCO and checks them against plain SQL.
/// Can run again: an existing KPI is updated, a missing one is created.
Class BasketOdds.Setup.KPIs
{

/// Task 1, supplier on-time delivery. Two KPIs on the same cube:
///   SupplierOnTimeRequested  delivered on or before the day the warehouse asked for
///   SupplierOnTimeCommitted  delivered on or before the day the supplier promised
/// Only shipments delivered as of the business date count (open ones are
/// neither on time nor late yet). Higher is better: watching below 90, warning below 80.
ClassMethod Definitions() As %DynamicArray
{
    set list = []
    for target = "Requested", "Committed" {
        set label = $select(target = "Requested": "requested", 1: "committed")
        do list.%Push({
            "name": ("SupplierOnTime" _ target),
            "label": ("Supplier on-time vs " _ label _ " date"),
            "description": ("Share of delivered supply shipments that arrived on or before the " _ label _ " day."),
            "type": "DeepSee",
            "baseObject": "SupplyShipment",
            "status": "active",
            "watchingThreshold": 90,
            "warningThreshold": 80,
            "issueKpi": false,
            "deepseeKpiSpec": {
                "namespace": "SC",
                "cube": "BOSupplierDelivery",
                "kpiMeasure": "%COUNT",
                "valueType": "percentage",
                "kpiConditions": [("[vs" _ target _ "].[H1].[status].&[OnTime]")],
                "baseConditions": ["[delivery].[H1].[status].&[Delivered]"],
                "kpiDimensions": [
                    {"name": "supplier", "label": "Supplier", "cubeDimension": "[supplier].[H1].[name]"}
                ]
            }
        })
    }
    // Task 1, the issue side: SCO itself opens one issue per delivery that is past the day the
    // supplier committed to and not here (its per-minute task, or POST /scbi/v1/kpiissues). Logging
    // the call or receiving it at the dock closes that issue with Sam's note (SCO/Issues.cls, LateKpi).
    // The description is copied into each issue and must stay under 128 characters.
    do list.%Push({
        "name": (..#LATEKPI),
        "label": "Deliveries past the committed day",
        "description": "Shipped, past the day the supplier committed to, not received: call the supplier.",
        "type": "DeepSee",
        "baseObject": "SupplyShipment",
        "status": "active",
        "watchingThreshold": 1,
        "warningThreshold": 10,
        "issueKpi": true,
        "defaultIssueSeverity": 2,
        "deepseeKpiSpec": {
            "namespace": "SC",
            "cube": "BOSupplierDelivery",
            "kpiMeasure": "%COUNT",
            "valueType": "raw",
            "kpiConditions": ["[vsCommitted].[H1].[status].&[Overdue]"],
            "baseConditions": [],
            "kpiDimensions": [
                {"name": "supplier", "label": "Supplier", "cubeDimension": "[supplier].[H1].[name]"}
            ]
        }
    })
    // Task 3. Lower is better: watch from 1 critical hour, warn from 6.
    do list.%Push({
        "name": "HumidityCriticalHours",
        "label": "Critical humidity hours, next 7 days",
        "description": "Zone-hours in the next 7 days above the act-now limit of the most sensitive stock in the zone.",
        "type": "DeepSee",
        "baseObject": "Location",
        "status": "active",
        "watchingThreshold": 1,
        "warningThreshold": 6,
        "issueKpi": false,
        "deepseeKpiSpec": {
            "namespace": "SC",
            "cube": "BOZoneHumidity",
            "kpiMeasure": "%COUNT",
            "valueType": "raw",
            "kpiConditions": ["[risk].[H1].[level].&[Critical]", "[window].[H1].[period].&[Next7Days]"],
            "baseConditions": [],
            "kpiDimensions": [
                {"name": "zone", "label": "Zone", "cubeDimension": "[zone].[H1].[code]"}
            ]
        }
    })
    // Shelf life. Lower is better: watch from 10% of the units, warn from 20%.
    do list.%Push({
        "name": "StockNotStoreReady",
        "label": "Stock that cannot ship to a store",
        "description": "Share of units on hand that are expired or have 21 days of shelf life or less: discard or use another way.",
        "type": "DeepSee",
        "baseObject": "ProductInventory",
        "status": "active",
        "watchingThreshold": 10,
        "warningThreshold": 20,
        "issueKpi": false,
        "deepseeKpiSpec": {
            "namespace": "SC",
            "cube": "BOShelfLife",
            "kpiMeasure": "units",
            "valueType": "percentage",
            "kpiConditions": ["[store].[H1].[ready].&[No]"],
            "baseConditions": ["[stock].[H1].[onHand].&[Yes]"],
            "kpiDimensions": [
                {"name": "item", "label": "Item", "cubeDimension": "[item].[H1].[id]"},
                {"name": "shelf", "label": "Shelf life", "cubeDimension": "[shelf].[H1].[status]"}
            ]
        }
    })
    // Task 4, store orders already past the committed ship day. Lower is better:
    // watch from 1 late order, warn from 25.
    do list.%Push({
        "name": "LateStoreOrders",
        "label": "Store orders already late",
        "description": "Open store orders whose committed ship day is before the business date. Same rule as the odds run.",
        "type": "DeepSee",
        "baseObject": "SalesOrder",
        "status": "active",
        "watchingThreshold": 1,
        "warningThreshold": 25,
        "issueKpi": false,
        "deepseeKpiSpec": {
            "namespace": "SC",
            "cube": "BOSalesOrders",
            "kpiMeasure": "%COUNT",
            "valueType": "raw",
            "kpiConditions": ["[timing].[H1].[status].&[Late]"],
            "baseConditions": [],
            "kpiDimensions": [
                {"name": "customer", "label": "Customer", "cubeDimension": "[customer].[H1].[name]"}
            ]
        }
    })
    quit list
}

/// The issue KPI of the late deliveries.
Parameter LATEKPI = "LateDeliveries";

/// Cubes behind the KPIs, built in this order.
Parameter CUBES = "BOSupplierDelivery,BOZoneHumidity,BOShelfLife,BOSalesOrders";

/// Builds the cube and creates or updates every KPI.
ClassMethod Register() As %Status
{
    do ##class(BasketOdds.Humidity.Rules).Reset()
    for i = 1:1:$length(..#CUBES, ",") {
        set cube = $piece(..#CUBES, ",", i)
        set sc = ##class(%DeepSee.Utils).%BuildCube(cube, 0, 0)
        quit:$$$ISERR(sc)
        write "Cube: ", cube, " built", !
    }
    quit:$$$ISERR(sc) sc
    // The SCO KPI API is written for REST calls and sets the HTTP status on
    // %response, so it needs one even when called from inside IRIS.
    new %response
    set iter = ..Definitions().%GetIterator()
    while iter.%GetNext(, .def) && $$$ISOK(sc) {
        set name = def.name
        set %response = ##class(%CSP.Response).%New()
        // GetKpiIdByName answers -1 when the KPI does not exist.
        if ##class(SC.Core.API.KPI.KpiApiImpl).GetKpiIdByName(name) > 0 {
            set reply = ##class(SC.Core.API.KPI.KpiApiImpl).UpdateKpiDefinition(name, def)
            set action = "updated"
        } else {
            set reply = ##class(SC.Core.API.KPI.KpiApiImpl).CreateKpiDefinition(def)
            set action = "created"
        }
        set status = +%response.Status
        if (status >= 400) || (##class(SC.Core.API.KPI.KpiApiImpl).GetKpiIdByName(name) < 1) {
            set sc = $$$ERROR($$$GeneralError, "KPI " _ name _ " not saved: " _ %response.Status _ " " _ $select($isobject($get(reply)): reply.%ToJSON(), 1: ""))
        } else {
            write "KPI: ", name, " ", action, !
        }
    }
    quit:$$$ISERR(sc) sc
    // SCO raises the issues of an issue KPI once a minute; asked here so they are there at once.
    set %response = ##class(%CSP.Response).%New()
    set reply = ##class(SC.Core.API.KPI.IssueApiImpl).UpdateKpiIssues({"kpi": (..#LATEKPI)})
    if (+%response.Status >= 300) || '$isobject(reply) {
        quit $$$ERROR($$$GeneralError, "SCO did not raise the issues of KPI " _ ..#LATEKPI _ ": " _ %response.Status)
    }
    write "KPI: ", ..#LATEKPI, " raised ", reply.newIssue, " SCO issues (", reply.existIssue, " already there)", !
    quit sc
}

/// Compares the cube with an independent SQL count, per supplier:
/// delivered shipments, on time vs requested, on time vs committed.
/// A wrong member key or a date rule that differs from the SQL shows up here.
ClassMethod Check() As %Status
{
    set asOf = ##class(BasketOdds.Config).AsOfText()
    set sql = "SELECT %EXACT(s.name), COUNT(*), "
        _ "SUM(CASE WHEN CAST(sh.actualTimeOfArrival AS DATE) <= CAST(sh.requestedTimeOfArrival AS DATE) THEN 1 ELSE 0 END), "
        _ "SUM(CASE WHEN CAST(sh.actualTimeOfArrival AS DATE) <= CAST(sh.committedTimeOfArrival AS DATE) THEN 1 ELSE 0 END) "
        _ "FROM SC_Data.SupplyShipment sh JOIN SC_Data.Supplier s ON s.uid = sh.supplierId "
        _ "WHERE sh.actualTimeOfArrival IS NOT NULL AND CAST(sh.actualTimeOfArrival AS DATE) <= ? "
        _ "GROUP BY %EXACT(s.name)"
    // Logical mode: a DATE is the $horolog day number, so pass that, not the text.
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql, ##class(BasketOdds.Config).AsOf())
    if rs.%SQLCODE < 0 {
        quit $$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message)
    }
    while rs.%Next() {
        set expected(rs.%GetData(1)) = $listbuild(+rs.%GetData(2), +rs.%GetData(3), +rs.%GetData(4))
    }

    set mdx = "SELECT {[Measures].[%COUNT], "
        _ "([Measures].[%COUNT], [vsRequested].[H1].[status].&[OnTime]), "
        _ "([Measures].[%COUNT], [vsCommitted].[H1].[status].&[OnTime])} ON 0, "
        _ "NON EMPTY [supplier].[H1].[name].Members ON 1 "
        _ "FROM [BOSupplierDelivery] WHERE [delivery].[H1].[status].&[Delivered]"
    set result = ##class(%DeepSee.ResultSet).%ExecuteDirect(mdx, , .sc)
    quit:$$$ISERR(sc) sc

    set errors = ""
    set totals = $listbuild(0, 0, 0)
    for row = 1:1:result.%GetRowCount() {
        set supplier = result.%GetOrdinalLabel(.label, 2, row)
        set supplier = $get(label(1))
        set got = $listbuild(+result.%GetOrdinalValue(1, row), +result.%GetOrdinalValue(2, row), +result.%GetOrdinalValue(3, row))
        set want = $get(expected(supplier))
        if got '= want {
            set errors = errors _ $listbuild(supplier _ " cube " _ $listtostring(got, "/") _ " sql " _ $listtostring(want, "/"))
        }
        kill expected(supplier)
        for i = 1:1:3 {
            set $list(totals, i) = $list(totals, i) + $list(got, i)
        }
    }
    set supplier = ""
    for {
        set supplier = $order(expected(supplier))
        quit:supplier=""
        set errors = errors _ $listbuild(supplier _ " missing from cube")
    }
    write "KPI check: delivered ", $list(totals, 1), ", on time vs requested ", $list(totals, 2),
        ", on time vs committed ", $list(totals, 3), " (as of ", asOf, ")", !
    set sc = ..CheckShelf(.errors)
    quit:$$$ISERR(sc) sc
    // The issue KPI: one SCO issue per delivery past the committed day and not here, no more, no less.
    set kpi = ..#LATEKPI, as = ##class(BasketOdds.Config).AsOf()
    &sql(SELECT COUNT(*) INTO :late FROM SC_Data.SupplyShipment WHERE CAST(committedTimeOfArrival AS DATE) < :as
         AND (actualTimeOfArrival IS NULL OR CAST(actualTimeOfArrival AS DATE) > :as))
    &sql(SELECT COUNT(*), COUNT(DISTINCT impactedObjectId) INTO :issues, :ships FROM SC_Data.Issue WHERE triggerType = 'KPI' AND triggerObjectId = :kpi)
    &sql(SELECT COUNT(*) INTO :strays FROM SC_Data.Issue i WHERE i.triggerObjectId = :kpi AND NOT EXISTS (SELECT 1 FROM SC_Data.SupplyShipment s
         WHERE s.uid = i.impactedObjectId AND CAST(s.committedTimeOfArrival AS DATE) < :as AND (s.actualTimeOfArrival IS NULL OR CAST(s.actualTimeOfArrival AS DATE) > :as)))
    set:(issues'=late)||(ships'=late)||strays errors = errors _ $listbuild("KPI " _ kpi _ ": " _ issues _ " SCO issues on " _ ships _ " deliveries, " _ late _ " late by SQL, " _ strays _ " on others")
    write "KPI check: ", kpi, " opened one SCO issue for each of the ", late, " deliveries past the committed day", !
    if errors '= "" {
        quit $$$ERROR($$$GeneralError, "Cube differs from SQL: " _ $listtostring(errors, "; "))
    }
    quit $$$OK
}

/// Shelf-life cube against SQL: units on hand per item and shelf-life status,
/// with the 21-day rule written out here in SQL, not through the cube function.
ClassMethod CheckShelf(ByRef errors As %List) As %Status
{
    set asOf = ##class(BasketOdds.Config).AsOf()
    set sql = "SELECT %EXACT(productId) AS item, CASE WHEN CAST(expirationDate AS DATE) < ? THEN 'Expired' "
        _ "WHEN CAST(expirationDate AS DATE) <= ? THEN '21 days or less' ELSE 'Store ready' END AS status, SUM(quantity) AS units "
        _ "FROM SC_Data.ProductInventory WHERE quantity > 0 AND expirationDate IS NOT NULL GROUP BY %EXACT(productId), "
        _ "CASE WHEN CAST(expirationDate AS DATE) < ? THEN 'Expired' WHEN CAST(expirationDate AS DATE) <= ? THEN '21 days or less' ELSE 'Store ready' END"
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql, asOf, asOf + 21, asOf, asOf + 21)
    if rs.%SQLCODE < 0 {
        quit $$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message)
    }
    set total = 0, notReady = 0
    while rs.%Next() {
        set want(rs.item, rs.status) = +rs.units, total = total + rs.units
        set:rs.status'="Store ready" notReady = notReady + rs.units
    }
    set mdx = "SELECT NON EMPTY [shelf].[H1].[status].Members ON 0, NON EMPTY [item].[H1].[id].Members ON 1 "
        _ "FROM [BOShelfLife] WHERE ([Measures].[units], [stock].[H1].[onHand].&[Yes])"
    set result = ##class(%DeepSee.ResultSet).%ExecuteDirect(mdx, , .sc)
    quit:$$$ISERR(sc) sc
    for col = 1:1:result.%GetColumnCount() {
        do result.%GetOrdinalLabel(.clabel, 1, col)
        for row = 1:1:result.%GetRowCount() {
            do result.%GetOrdinalLabel(.rlabel, 2, row)
            set got = +result.%GetOrdinalValue(col, row)
            set item = $get(rlabel(1)), status = $get(clabel(1))
            if got '= +$get(want(item, status)) {
                set errors = $get(errors) _ $listbuild("shelf " _ item _ " " _ status _ " cube " _ got _ " sql " _ +$get(want(item, status)))
            }
            kill want(item, status)
        }
    }
    set item = ""
    for {
        set item = $order(want(item))
        quit:item=""
        set errors = $get(errors) _ $listbuild("shelf " _ item _ " missing from cube")
    }
    write "KPI check: ", notReady, " of ", total, " units on hand cannot ship to a store (",
        $fnumber(notReady / $select(total: total, 1: 1) * 100, "", 1), "%)", !
    quit $$$OK
}

}
