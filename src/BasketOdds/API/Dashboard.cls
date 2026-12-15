/// GET /dashboard: the Basket Odds dashboard of the SCO analytics (IRIS BI), live. It opens the
/// dashboard saved in the User Portal (Setup/Dashboard.cls), and for each widget runs the query of
/// its saved pivot, the one the SCO dashboard viewer runs, on the cubes as they are now. So the app
/// shows the same widgets with the same numbers as SCO, not a picture of them.
Class BasketOdds.API.Dashboard
{

ClassMethod Report() As %DynamicObject
{
    // The app is in English: IRIS BI would name the %COUNT column in the browser's language.
    do ##class(%MessageDictionary).SetSessionLanguage("en")
    set:$isobject($get(%response)) %response.Language = "en"
    set:$isobject($get(%session)) %session.Language = "en"
    set folder = ##class(BasketOdds.Setup.Dashboard).#FOLDER, name = ##class(BasketOdds.Setup.Dashboard).#DASHBOARD
    set full = folder _ "/" _ name _ ".dashboard"
    set dash = ##class(%DeepSee.UserLibrary.Utils).%OpenFolderItem(full, .sc)
    if '$isobject(dash) { throw ##class(BasketOdds.API.Error).New(503, "The SCO dashboard " _ full _ " is not built yet") }
    set out = {"dashboard": (full), "title": (dash.title), "asOf": (##class(BasketOdds.Config).AsOfText()),
        "openInSco": ("/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=" _ $zconvert(full, "O", "URL")), "widgets": []}
    for i = 1:1:dash.widgets.Count() {
        set w = dash.widgets.GetAt(i)
        set pivot = ##class(%DeepSee.UserLibrary.Utils).%OpenFolderItem(w.dataSource, .sc)
        continue:'$isobject(pivot)
        set mdx = $select(pivot.userMDX '= "": pivot.userMDX, 1: pivot.mdx)
        set one = {"title": (w.title), "chart": (w.subtype), "cube": (pivot.cubeName), "mdx": (mdx),
            "row": (w.homeRowL), "col": (w.homeColL), "width": (w.colSpanL), "height": (w.rowSpanL), "columns": [], "rows": []}
        // Not from the result cache: it keeps the captions in the language of the first caller.
        set result = ##class(%DeepSee.ResultSet).%New(), result.%UseCache = 0
        set sc = result.%PrepareMDX(mdx)
        set:$$$ISOK(sc) sc = result.%Execute()
        if $$$ISERR(sc) {
            do one.%Set("error", $system.Status.GetErrorText(sc))
        } else {
            for c = 1:1:result.%GetColumnCount() {
                kill lab
                do result.%GetOrdinalLabel(.lab, 1, c)
                do one.columns.%Push($get(lab(1)))
            }
            for r = 1:1:result.%GetRowCount() {
                kill lab
                do result.%GetOrdinalLabel(.lab, 2, r)
                set row = {"label": ($get(lab(1))), "cells": []}
                for c = 1:1:result.%GetColumnCount() {
                    set v = result.%GetOrdinalValue(c, r)
                    do row.cells.%Push($select(v = "": "", 1: +v), $select(v = "": "null", 1: "number"))
                }
                do one.rows.%Push(row)
            }
        }
        do out.widgets.%Push(one)
    }
    quit out
}

}
