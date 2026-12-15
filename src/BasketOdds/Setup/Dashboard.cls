/// The "Basket Odds" dashboard in the SCO analytics (IRIS BI) User Portal, folder
/// "Basket Odds". Built from saved pivots over the Basket Odds cubes and the
/// built-in SalesOrderLineCube. Can run again: every item is deleted and saved anew.
Class BasketOdds.Setup.Dashboard
{

Parameter FOLDER = "Basket Odds";

Parameter DASHBOARD = "Basket Odds";

/// One entry per pivot: name, cube, chart type, MDX.
/// Grid: 12 columns, each widget placed at row, column, width, height.
ClassMethod Pivots() As %DynamicArray
{
    quit [
        {"name": "Late store orders by customer", "cube": "BOSalesOrders", "chart": "barChart", "at": [1, 1, 6, 4],
         "mdx": "SELECT {[Measures].[%COUNT], [Measures].[baskets]} ON 0, NON EMPTY ORDER([customer].[H1].[name].Members, [Measures].[%COUNT], BDESC) ON 1 FROM [BOSalesOrders] WHERE [timing].[H1].[status].&[Late]"},
        {"name": "Open store orders by ship timing", "cube": "BOSalesOrders", "chart": "pivot", "at": [1, 7, 6, 4],
         "mdx": "SELECT {[Measures].[%COUNT], [Measures].[baskets], [Measures].[value]} ON 0, NON EMPTY [timing].[H1].[status].Members ON 1 FROM [BOSalesOrders] WHERE [open].[H1].[isOpen].&[Yes]"},
        {"name": "Supplier on-time delivery", "cube": "BOSupplierDelivery", "chart": "barChart", "at": [5, 1, 6, 4],
         "mdx": "WITH MEMBER [Measures].[On time vs requested] AS '([Measures].[%COUNT], [vsRequested].[H1].[status].&[OnTime]) / [Measures].[%COUNT]', FORMAT_STRING='#.#%' MEMBER [Measures].[On time vs committed] AS '([Measures].[%COUNT], [vsCommitted].[H1].[status].&[OnTime]) / [Measures].[%COUNT]', FORMAT_STRING='#.#%' SELECT {[Measures].[On time vs requested], [Measures].[On time vs committed]} ON 0, NON EMPTY [supplier].[H1].[name].Members ON 1 FROM [BOSupplierDelivery] WHERE [delivery].[H1].[status].&[Delivered]"},
        {"name": "Stock on hand by shelf life", "cube": "BOShelfLife", "chart": "pieChart", "at": [5, 7, 6, 4],
         "colors": "#2e7d32,#f9a825,#c62828",
         "mdx": "SELECT [Measures].[units] ON 0, NON EMPTY {[shelf].[H1].[status].&[Store ready], [shelf].[H1].[status].&[21 days or less], [shelf].[H1].[status].&[Expired]} ON 1 FROM [BOShelfLife] WHERE [stock].[H1].[onHand].&[Yes]"},
        {"name": "Revenue by product", "cube": "SalesOrderLineCube", "chart": "barChart", "at": [9, 1, 6, 4],
         "mdx": "SELECT [Measures].[lineValue] ON 0, NON EMPTY ORDER([productFamily].[H1].[productName].Members, [Measures].[lineValue], BDESC) ON 1 FROM [SalesOrderLineCube]"},
        {"name": "Humidity hours by zone, next 7 days", "cube": "BOZoneHumidity", "chart": "barChartStacked", "at": [9, 7, 6, 4],
         "colors": "#c62828,#f9a825,#2e7d32",
         "mdx": "SELECT NON EMPTY {[risk].[H1].[level].&[Critical], [risk].[H1].[level].&[Watch], [risk].[H1].[level].&[OK]} ON 0, NON EMPTY [zone].[H1].[code].Members ON 1 FROM [BOZoneHumidity] WHERE ([Measures].[%COUNT], [window].[H1].[period].&[Next7Days])"}
    ]
}

/// Saves the pivots and the dashboard.
ClassMethod Create() As %Status
{
    set sc = $$$OK
    try {
        set widgets = ##class(%ListOfObjects).%New()
        set iter = ..Pivots().%GetIterator()
        while iter.%GetNext(, .def) {
            set full = ..#FOLDER _ "/" _ def.name
            do ##class(%DeepSee.UserLibrary.Utils).%DeleteFolderItem(full _ ".pivot")
            set pivot = ##class(%DeepSee.Dashboard.Pivot).%New()
            set pivot.fullName = full
            set pivot.title = def.name
            set pivot.cubeName = def.cube
            // In manual mode the dashboard viewer runs userMDX; mdx alone renders "All / Count".
            set pivot.manualMode = 1
            set pivot.mdx = def.mdx
            set pivot.userMDX = def.mdx
            set pivot.public = 1
            $$$ThrowOnError(pivot.%Save())

            set widget = ##class(%DeepSee.Dashboard.Widget).%New()
            set widget.name = "w" _ (widgets.Count() + 1)
            set widget.title = def.name
            set widget.type = "pivot"
            set widget.subtype = def.chart
            set widget.dataSource = full _ ".pivot"
            set widget.homeRowL = def.at.%Get(0) - 1, widget.homeColL = def.at.%Get(1) - 1
            set widget.colSpanL = def.at.%Get(2), widget.rowSpanL = def.at.%Get(3)
            set widget.showToolbar = 1
            // Fixed colors where a color means something: red is what to act on, green is fine.
            // The viewer looks the override up by subtypeClass (the chart class), so both are set;
            // a stacked bar is a barChart with chartStacked.
            if def.chart '= "pivot" {
                set widget.subtypeClass = $case(def.chart, "barChartStacked": "barChart", "columnChartStacked": "columnChart", : def.chart)
            }
            if def.colors '= "" {
                do widget.overrides.SetAt("{legendVisible:'false',seriesColorsOverride:'" _ def.colors _ "'," _ $select(def.chart [ "Stacked": "chartStacked:true,", 1: "") _ "_type:'" _ widget.subtypeClass _ "'}", widget.subtypeClass)
            }
            do widgets.Insert(widget)
        }
        set full = ..#FOLDER _ "/" _ ..#DASHBOARD
        do ##class(%DeepSee.UserLibrary.Utils).%DeleteFolderItem(full _ ".dashboard")
        set dash = ##class(%DeepSee.Dashboard.Definition).%New()
        set dash.fullName = full
        set dash.title = "Basket Odds: holiday rush at a glance"
        set dash.description = "Late store orders, supplier on-time delivery, shelf life, revenue by product and zone humidity, as of the business date."
        set dash.public = 1, dash.snapGrid = 1, dash.gridCols = 12, dash.gridRows = 12
        // The default "none" is fetched as an image path and answers 404 in the viewer.
        set dash.backgroundImage = ""
        for i = 1:1:widgets.Count() {
            do dash.widgets.Insert(widgets.GetAt(i))
        }
        $$$ThrowOnError(dash.%Save())
        write "Dashboard: ", full, " saved with ", widgets.Count(), " widgets", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Every widget points to a saved pivot, every pivot query runs and returns rows,
/// and the late and open order counts match plain SQL and the odds run.
ClassMethod Check() As %Status
{
    set sc = $$$OK
    try {
        set errors = ..Problems()
        // The app shows the same dashboard live (GET /dashboard): every widget, its rows, no error,
        // and the open and late counts of the widget "Open store orders by ship timing".
        set live = ##class(BasketOdds.API.Dashboard).Report(), n = 0, it = live.widgets.%GetIterator()
        while it.%GetNext(, .w) {
            set n = n + 1
            set:(w.error'="")||'w.rows.%Size() errors = errors _ $listbuild("GET /dashboard: " _ w.title _ " " _ $select(w.error'="": w.error, 1: "has no rows"))
        }
        set dash = ##class(%DeepSee.UserLibrary.Utils).%OpenFolderItem(..#FOLDER _ "/" _ ..#DASHBOARD _ ".dashboard", .sc)
        set:'$isobject(dash)||(n'=dash.widgets.Count()) errors = errors _ $listbuild("GET /dashboard shows " _ n _ " widgets")
        // Negative test: a widget pointing to a missing pivot and a wrong late
        // count must both be reported, or the check above proves nothing.
        set bad = ..Problems("Missing pivot", 1)
        if ($listlength(bad) < 2) || ($listtostring(bad) '[ "Missing pivot") {
            set errors = errors _ $listbuild("negative test not caught: " _ $listtostring(bad, "; "))
        }
        if errors '= "" {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Dashboard check: " _ $listtostring(errors, "; ")))
        }
        write "Dashboard check: negative test caught ", $listlength(bad), " problems", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// List of problems found. missing adds a widget whose pivot does not exist;
/// skew shifts the expected late count, both only for the negative test.
ClassMethod Problems(missing As %String = "", skew As %Integer = 0) As %List
{
    set errors = ""
    set dash = ##class(%DeepSee.UserLibrary.Utils).%OpenFolderItem(..#FOLDER _ "/" _ ..#DASHBOARD _ ".dashboard", .sc)
    quit:'$isobject(dash) $listbuild("dashboard not found")
    set sources = ""
    for i = 1:1:dash.widgets.Count() {
        set sources = sources _ $listbuild(dash.widgets.GetAt(i).dataSource)
    }
    set:missing'="" sources = sources _ $listbuild(..#FOLDER _ "/" _ missing _ ".pivot")
    set rows = 0
    for i = 1:1:$listlength(sources) {
        set source = $list(sources, i)
        set pivot = ##class(%DeepSee.UserLibrary.Utils).%OpenFolderItem(source, .sc)
        if '$isobject(pivot) {
            set errors = errors _ $listbuild(source _ " not found")
            continue
        }
        // Run the query the viewer runs: userMDX in manual mode.
        if 'pivot.manualMode || (pivot.userMDX = "") {
            set errors = errors _ $listbuild(source _ ": no manual query for the viewer")
            continue
        }
        set result = ##class(%DeepSee.ResultSet).%ExecuteDirect(pivot.userMDX, , .sc)
        if $$$ISERR(sc) {
            set errors = errors _ $listbuild(source _ ": " _ $system.Status.GetErrorText(sc))
            continue
        }
        if result.%GetRowCount() < 1 {
            set errors = errors _ $listbuild(source _ " has no rows")
        }
        set rows = rows + result.%GetRowCount()
    }

    // Late and open orders, from the cube and from SQL with the rule written out.
    set asOf = ##class(BasketOdds.Config).AsOf()
    set sql = "SELECT COUNT(*) AS orders, SUM(CASE WHEN CAST(committedShipDate AS DATE) < ? THEN 1 ELSE 0 END) AS late "
        _ "FROM SC_Data.SalesOrder o WHERE o.orderStatus IN ('OPEN', 'PARTIALSHIP') AND EXISTS (SELECT 1 FROM SC_Data.SalesOrderLine l "
        _ "WHERE l.salesOrderId = o.uid AND l.quantity > ISNULL((SELECT SUM(s.quantityShipped) FROM SC_Data.SalesShipmentLine s "
        _ "WHERE s.salesOrderLineId = l.uid), 0))"
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql, asOf)
    do rs.%Next()
    set sqlOpen = +rs.orders, sqlLate = +rs.late + skew
    set result = ##class(%DeepSee.ResultSet).%ExecuteDirect("SELECT {([Measures].[%COUNT], [open].[H1].[isOpen].&[Yes]), ([Measures].[%COUNT], [timing].[H1].[status].&[Late])} ON 0 FROM [BOSalesOrders]", , .sc)
    set cubeOpen = +result.%GetOrdinalValue(1, 1), cubeLate = +result.%GetOrdinalValue(2, 1)
    set:cubeOpen'=sqlOpen errors = errors _ $listbuild("open orders cube " _ cubeOpen _ " sql " _ sqlOpen)
    set:cubeLate'=sqlLate errors = errors _ $listbuild("late orders cube " _ cubeLate _ " sql " _ sqlLate)
    set runId = ##class(BasketOdds.Engine.Odds).LatestRun()
    if runId '= "" {
        set run = ##class(BasketOdds.Data.OddsRun).%OpenId(runId)
        set:cubeOpen'=run.openOrders errors = errors _ $listbuild("open orders cube " _ cubeOpen _ " run " _ run.openOrders)
        set:cubeLate'=(run.alreadyLate + skew) errors = errors _ $listbuild("late orders cube " _ cubeLate _ " run " _ (run.alreadyLate + skew))
    }
    if 'skew && (missing = "") {
        write "Dashboard check: ", $listlength(sources), " widgets, ", rows, " rows, ", cubeOpen, " open orders, ", cubeLate, " late (SQL and run agree)", !
    }
    quit errors
}

}
