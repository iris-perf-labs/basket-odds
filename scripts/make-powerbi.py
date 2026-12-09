"""Writes the Power BI project powerbi/BasketOdds.pbip (semantic model in TMDL,
report in PBIR) from the six read-only views in BasketOdds_BI.

The report is text, so it can be reviewed and diffed; Power BI Desktop opens
the .pbip, asks once for the viewer password, and can save a .pbix from it.

Usage: python scripts/make-powerbi.py
"""
import json
import pathlib
import shutil
import uuid

ROOT = pathlib.Path(__file__).resolve().parent.parent / "powerbi"
NAME = "BasketOdds"
SCHEMA = "https://developer.microsoft.com/json-schemas/fabric"
DRIVER = "InterSystems IRIS ODBC35"

# Columns of each view: name, TMDL type, format.
TABLES = {
    "Orders": [
        ("OrderId", "string", None), ("Customer", "string", None), ("CommittedShip", "dateTime", "yyyy-mm-dd"),
        ("Baskets", "int64", "#,0"), ("AlreadyLate", "boolean", None), ("ChanceOnTime", "double", "0%"),
        ("ChanceBand", "string", None), ("LikelyShip", "dateTime", "yyyy-mm-dd"), ("ShipBy90", "dateTime", "yyyy-mm-dd"),
        ("HeldBy", "string", None), ("HeldByShare", "double", "0%"),
    ],
    "PlanWeeks": [
        ("Basket", "string", None), ("WeekStart", "dateTime", "yyyy-mm-dd"), ("Planned", "int64", "#,0"),
        ("OnTime", "double", "#,0"), ("Late", "double", "#,0"), ("NoParts", "double", "#,0"), ("ShortPart", "string", None),
    ],
    "BuyPlan": [
        ("Part", "string", None), ("Supplier", "string", None), ("Purchase", "int64", "0"),
        ("OrderBy", "dateTime", "yyyy-mm-dd"), ("ArriveBy", "dateTime", "yyyy-mm-dd"), ("NeededFrom", "dateTime", "yyyy-mm-dd"),
        ("CoversTo", "dateTime", "yyyy-mm-dd"), ("Units", "int64", "#,0"), ("UnitsTypical", "int64", "#,0"),
        ("LeadDays90", "int64", "0"), ("UnitCost", "double", "$#,0.00"), ("OrderValue", "double", "$#,0"),
    ],
    "LineCuts": [
        ("Part", "string", None), ("Supplier", "string", None), ("OrderLine", "string", None),
        ("Ships", "dateTime", "yyyy-mm-dd"), ("OnLine", "int64", "#,0"), ("Cut", "int64", "#,0"),
        ("Keep", "int64", "#,0"), ("CutValue", "double", "$#,0"),
    ],
    "ShelfLoss": [
        ("Item", "string", None), ("UnitCost", "double", "$#,0.00"), ("ExpiredUnits", "int64", "#,0"),
        ("ExpiredValue", "double", "$#,0"), ("Under21Units", "int64", "#,0"), ("Under21Value", "double", "$#,0"),
        ("UsableUnits", "int64", "#,0"), ("ExpiresUnusedUnits", "double", "#,0"), ("ExpiresUnusedValue", "double", "$#,0"),
    ],
    "PromisedOrders": [
        ("OrderId", "string", None), ("Store", "string", None), ("Basket", "string", None), ("Baskets", "int64", "#,0"),
        ("CommittedShip", "dateTime", "yyyy-mm-dd"), ("Status", "string", None), ("ChanceAtPromise", "double", "0%"),
        ("Chance", "double", "0%"), ("ChanceShips", "double", "0%"), ("BlockingPart", "string", None),
        ("OrderValue", "double", "$#,0"), ("Purchases", "string", None), ("CheckedAsOf", "dateTime", "yyyy-mm-dd"),
        ("PromisedBy", "string", None), ("PromisedAt", "dateTime", "yyyy-mm-dd hh:nn"), ("Note", "string", None),
    ],
}

# Measures: table, name, DAX, format. Each matches a number of the API (BICheck
# checks the views; the README of powerbi/ lists which API field each equals).
MEASURES = [
    ("Orders", "Open orders", "COUNTROWS ( Orders )", "#,0"),
    ("Orders", "Orders expected on time", "SUM ( Orders[ChanceOnTime] )", "#,0.0"),
    ("Orders", "Orders already late", "CALCULATE ( COUNTROWS ( Orders ), Orders[AlreadyLate] = TRUE () )", "#,0"),
    ("Orders", "Baskets in open orders", "SUM ( Orders[Baskets] )", "#,0"),
    ("PlanWeeks", "Plan baskets", "SUM ( PlanWeeks[Planned] )", "#,0"),
    ("PlanWeeks", "Plan on time", "SUM ( PlanWeeks[OnTime] )", "#,0"),
    ("PlanWeeks", "Plan late", "SUM ( PlanWeeks[Late] )", "#,0"),
    ("PlanWeeks", "Plan with no parts", "SUM ( PlanWeeks[NoParts] )", "#,0"),
    ("PlanWeeks", "Plan on time share", "DIVIDE ( [Plan on time], [Plan baskets] )", "0.0%"),
    ("BuyPlan", "Purchases to place", "COUNTROWS ( BuyPlan )", "#,0"),
    ("BuyPlan", "Purchase value", "SUM ( BuyPlan[OrderValue] )", "$#,0"),
    ("LineCuts", "Lines to cut", "COUNTROWS ( LineCuts )", "#,0"),
    ("LineCuts", "Value cut", "SUM ( LineCuts[CutValue] )", "$#,0"),
    ("ShelfLoss", "Expired value", "SUM ( ShelfLoss[ExpiredValue] )", "$#,0"),
    ("ShelfLoss", "Under 21 days value", "SUM ( ShelfLoss[Under21Value] )", "$#,0"),
    ("ShelfLoss", "Expiring unused value", "SUM ( ShelfLoss[ExpiresUnusedValue] )", "$#,0"),
]


def guid(seed):
    return str(uuid.uuid5(uuid.NAMESPACE_URL, "basketodds/" + seed))


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\n")


def write_json(path, obj):
    write(path, json.dumps(obj, indent=2) + "\n")


def tmdl_name(name):
    return "'" + name + "'" if not name.isidentifier() else name


# ---------------------------------------------------------------------------
# Semantic model
# ---------------------------------------------------------------------------

def model(base):
    write_json(base / "definition.pbism", {
        "$schema": SCHEMA + "/item/semanticModel/definitionProperties/1.0.0/schema.json",
        "version": "4.2", "settings": {}})
    write_json(base / ".platform", {
        "$schema": SCHEMA + "/gitIntegration/platformProperties/2.0.0/schema.json",
        "metadata": {"type": "SemanticModel", "displayName": NAME},
        "config": {"version": "2.0", "logicalId": guid("model")}})
    d = base / "definition"
    write(d / "database.tmdl", "database\n\tcompatibilityLevel: 1601\n")
    refs = "".join("ref table " + t + "\n" for t in TABLES)
    write(d / "model.tmdl", "model Model\n\tculture: en-US\n\tdefaultPowerBIDataSourceVersion: powerBI_V3\n"
          "\tsourceQueryCulture: en-US\n\tdataAccessOptions\n\t\tlegacyRedirects\n\t\treturnErrorValuesAsNull\n\n" + refs)
    write(d / "expressions.tmdl",
          'expression IrisServer = "127.0.0.1" meta [IsParameterQuery=true, Type="Text", IsParameterQueryRequired=true]\n'
          "\tlineageTag: " + guid("p-server") + "\n\n"
          'expression IrisPort = "1972" meta [IsParameterQuery=true, Type="Text", IsParameterQueryRequired=true]\n'
          "\tlineageTag: " + guid("p-port") + "\n")
    for table, cols in TABLES.items():
        out = ["table " + table, "\tlineageTag: " + guid("t-" + table), ""]
        for t, name, dax, fmt in MEASURES:
            if t != table:
                continue
            out += ["\tmeasure " + tmdl_name(name) + " = " + dax, "\t\tformatString: " + fmt,
                    "\t\tlineageTag: " + guid("m-" + name), ""]
        for name, typ, fmt in cols:
            out += ["\tcolumn " + name, "\t\tdataType: " + typ]
            if fmt:
                out.append("\t\tformatString: " + fmt)
            out += ["\t\tlineageTag: " + guid("c-" + table + name),
                    "\t\tsummarizeBy: " + ("sum" if typ in ("int64", "double") and name not in ("Purchase", "LeadDays90", "UnitCost", "ChanceOnTime", "HeldByShare", "Chance") else "none"),
                    "\t\tsourceColumn: " + name, ""]
        out += ["\tpartition " + table + " = m", "\t\tmode: import", "\t\tsource =",
                "\t\t\t\tlet",
                '\t\t\t\t    Source = Odbc.Query("driver={' + DRIVER + '};server=" & IrisServer & ";port=" & IrisPort & ";database=SC",',
                '\t\t\t\t        "SELECT * FROM BasketOdds_BI.' + table + '")',
                "\t\t\t\tin",
                "\t\t\t\t    Source", ""]
        write(d / "tables" / (table + ".tmdl"), "\n".join(out))


# ---------------------------------------------------------------------------
# Report
# ---------------------------------------------------------------------------

def col(table, name):
    return {"Column": {"Expression": {"SourceRef": {"Entity": table}}, "Property": name}}


def meas(table, name):
    return {"Measure": {"Expression": {"SourceRef": {"Entity": table}}, "Property": name}}


def proj(field, table, name):
    return {"field": field, "queryRef": table + "." + name, "nativeQueryRef": name}


def literal(value):
    return {"expr": {"Literal": {"Value": value}}}


# Colours of the app (prototype v3, light mode), so the report reads like the screens
INK, INK2, BG, LINE = "#101418", "#4b5563", "#f4f5f7", "#e3e6ea"
BRAND, GOOD, WARN, CRIT, MUTED = "#1d5fd1", "#0aac23", "#fbb315", "#dc3c3d", "#5e5e5a"
GOOD_INK, WARN_INK, CRIT_INK = "#067a18", "#8a5a00", "#b02a2b"


def color(hex_):
    return {"solid": {"color": literal("'" + hex_ + "'")}}


def label(name):
    """CommittedShip -> Committed ship, so the table headers read as words."""
    out = ""
    for i, ch in enumerate(name):
        out += (" " + ch.lower()) if ch.isupper() and i and not name[i - 1].isupper() else ch
    return out.replace("Order id", "Order").replace("On line", "On the line").replace("Under21", "Under 21")


def proj(field, table, name, display=None):
    p = {"field": field, "queryRef": table + "." + name, "nativeQueryRef": name}
    if display or "Column" in field:
        p["displayName"] = display or label(name)
    return p


def visual(vid, x, y, w, h, vtype, roles, title, sort=None, objects=None):
    query = {"queryState": {role: {"projections": items} for role, items in roles.items()}}
    if sort:
        query["sortDefinition"] = {"sort": [sort], "isDefaultSort": False}
    v = {
        "$schema": SCHEMA + "/item/report/definition/visualContainer/2.0.0/schema.json",
        "name": vid,
        "position": {"x": x, "y": y, "z": 0, "width": w, "height": h},
        "visual": {
            "visualType": vtype,
            "query": query,
            "visualContainerObjects": {"title": [{"properties": {
                "show": literal("true" if title else "false"),
                "text": literal("'" + (title or "").replace("'", "''") + "'")}}]},
            "drillFilterOtherVisuals": True,
        },
    }
    if objects:
        v["visual"]["objects"] = objects
    return v


def header(title, line):
    """Page title and the decision the page helps with."""
    run = lambda text, size, ink, bold: {"value": text, "textStyle": {
        "fontFamily": "Segoe UI Semibold" if bold else "Segoe UI", "fontSize": size, "color": ink}}
    return {
        "$schema": SCHEMA + "/item/report/definition/visualContainer/2.0.0/schema.json",
        "name": "header",
        "position": {"x": 24, "y": 6, "z": 0, "width": 1232, "height": 78},
        "visual": {"visualType": "textbox", "objects": {"general": [{"properties": {"paragraphs": [
            {"textRuns": [run(title, "20pt", INK, True)]},
            {"textRuns": [run(line, "11pt", INK2, False)]}]}}]},
            "visualContainerObjects": {"background": [{"properties": {"show": literal("false")}}],
                                       "border": [{"properties": {"show": literal("false")}}],
                                       "padding": [{"properties": {"top": literal("0D"), "bottom": literal("0D"),
                                                                   "left": literal("0D"), "right": literal("0D")}}]}},
    }


CARD_Y, CARD_H, BODY_Y = 90, 96, 202


def cards(prefix, specs):
    """A row of cards across the page; specs are (table, measure, ink or None)."""
    gap, width = 16, 1232
    w = (width - gap * (len(specs) - 1)) / len(specs)
    out = []
    for i, (table, name, ink) in enumerate(specs):
        # Full value ($885,010), not a display unit the reader's locale picks for it
        props = {"labelDisplayUnits": literal("1D")}
        if ink:
            props["color"] = color(ink)
        out.append(visual(prefix + str(i + 1), round(24 + i * (w + gap)), CARD_Y, round(w), CARD_H, "card",
                          {"Values": [proj(meas(table, name), table, name)]}, None,
                          objects={"labels": [{"properties": props}]}))
    return out


def series_colors(table, pairs):
    return {"dataPoint": [{"properties": {"fill": color(c)}, "selector": {"metadata": table + "." + m}}
                          for m, c in pairs]}


def value_colors(table, column, pairs):
    return {"dataPoint": [{"properties": {"fill": color(c)}, "selector": {"data": [{"scopeId": {"Comparison": {
        "ComparisonKind": 0, "Left": col(table, column), "Right": {"Literal": {"Value": "'" + v + "'"}}}}}]}}
        for v, c in pairs]}


def page_this_week():
    v = [header("This week", "Which open orders will miss their ship date, and the part that holds each one.")]
    v += cards("c", [("Orders", "Open orders", None), ("Orders", "Orders expected on time", GOOD_INK),
                     ("Orders", "Orders already late", CRIT_INK), ("PlanWeeks", "Plan on time share", None),
                     ("ShelfLoss", "Expiring unused value", CRIT_INK)])
    v += [
        visual("bands", 24, BODY_Y, 400, 502, "clusteredBarChart", {
            "Category": [proj(col("Orders", "ChanceBand"), "Orders", "ChanceBand", "Chance to ship on time")],
            "Y": [proj(meas("Orders", "Baskets in open orders"), "Orders", "Baskets in open orders")]},
            "Baskets in open orders, by chance to ship on time",
            objects=value_colors("Orders", "ChanceBand", [("Safe", GOOD), ("At risk", WARN),
                                                          ("Unlikely", CRIT), ("Late", MUTED)])),
        visual("orders", 440, BODY_Y, 816, 502, "tableEx", {"Values": [
            proj(col("Orders", n), "Orders", n) for n in
            ("Customer", "CommittedShip", "Baskets", "ChanceOnTime", "LikelyShip", "HeldBy", "OrderId")]},
            "Orders least likely to ship on time",
            sort={"field": col("Orders", "ChanceOnTime"), "direction": "Ascending"}),
    ]
    return "this-week", "This week", v


def page_plan():
    v = [header("Demand plan", "Week by week, how many planned baskets ship on time, late, or not at all for lack of parts.")]
    v += cards("p", [("PlanWeeks", "Plan baskets", None), ("PlanWeeks", "Plan on time", GOOD_INK),
                     ("PlanWeeks", "Plan late", WARN_INK), ("PlanWeeks", "Plan with no parts", CRIT_INK)])
    v += [
        visual("weeks", 24, BODY_Y, 816, 502, "columnChart", {
            "Category": [proj(col("PlanWeeks", "WeekStart"), "PlanWeeks", "WeekStart", "Week")],
            "Y": [proj(meas("PlanWeeks", n), "PlanWeeks", n) for n in ("Plan on time", "Plan late", "Plan with no parts")]},
            "Planned baskets per week",
            objects=dict(series_colors("PlanWeeks", [("Plan on time", GOOD), ("Plan late", WARN), ("Plan with no parts", CRIT)]),
                         # one bar per week, not a day-by-day time axis with gaps between the weeks
                         categoryAxis=[{"properties": {"axisType": literal("'Categorical'")}}])),
        visual("basket", 856, BODY_Y, 400, 236, "slicer", {
            "Values": [proj(col("PlanWeeks", "Basket"), "PlanWeeks", "Basket")]}, "Basket"),
        visual("short", 856, BODY_Y + 252, 400, 250, "tableEx", {"Values": [
            proj(col("PlanWeeks", n), "PlanWeeks", n) for n in ("Basket", "WeekStart", "ShortPart")]},
            "Part that runs short"),
    ]
    return "demand-plan", "Demand plan", v


def page_buy():
    v = [header("Buy and cut", "Place these purchases by their order-by date, and cut these open lines before the stock expires.")]
    v += cards("b", [("BuyPlan", "Purchases to place", None), ("BuyPlan", "Purchase value", None),
                     ("LineCuts", "Lines to cut", None), ("LineCuts", "Value cut", GOOD_INK)])
    v += [
        visual("buy", 24, BODY_Y, 1232, 220, "tableEx", {"Values": [
            proj(col("BuyPlan", n), "BuyPlan", n) for n in
            ("Part", "Supplier", "OrderBy", "ArriveBy", "Units", "OrderValue", "CoversTo")]},
            "What to buy, from whom and by when",
            sort={"field": col("BuyPlan", "OrderBy"), "direction": "Ascending"}),
        visual("cuts", 24, BODY_Y + 236, 1232, 266, "tableEx", {"Values": [
            proj(col("LineCuts", n), "LineCuts", n) for n in
            ("Part", "Supplier", "Ships", "OnLine", "Cut", "Keep", "CutValue")]},
            "Open purchase lines to reduce: these units would expire before any basket uses them",
            sort={"field": col("LineCuts", "CutValue"), "direction": "Descending"}),
    ]
    return "buy-and-cut", "Buy and cut", v


def page_shelf():
    v = [header("Shelf life", "Where stock money expires before a basket uses it.")]
    v += cards("s", [("ShelfLoss", "Expired value", MUTED), ("ShelfLoss", "Under 21 days value", WARN_INK),
                     ("ShelfLoss", "Expiring unused value", CRIT_INK)])
    v += [
        visual("loss", 24, BODY_Y, 1232, 502, "clusteredBarChart", {
            "Category": [proj(col("ShelfLoss", "Item"), "ShelfLoss", "Item")],
            "Y": [proj(meas("ShelfLoss", n), "ShelfLoss", n) for n in
                  ("Expired value", "Under 21 days value", "Expiring unused value")]},
            "Value by item",
            sort={"field": meas("ShelfLoss", "Expiring unused value"), "direction": "Descending"},
            objects=series_colors("ShelfLoss", [("Expired value", MUTED), ("Under 21 days value", WARN),
                                                ("Expiring unused value", CRIT)])),
    ]
    return "shelf-life", "Shelf life", v


def theme():
    solid = lambda c: {"solid": {"color": c}}
    return {
        "name": "Basket Odds",
        "dataColors": [BRAND, GOOD, WARN, CRIT, MUTED, "#6aabf1", "#8a5a00", "#067a18"],
        "good": GOOD, "neutral": WARN, "bad": CRIT,
        "foreground": INK, "foregroundNeutralSecondary": INK2, "foregroundNeutralTertiary": "#7d8590",
        "background": "#ffffff", "backgroundLight": BG, "backgroundNeutral": LINE, "tableAccent": BRAND,
        "textClasses": {
            "callout": {"fontSize": 28, "fontFace": "Segoe UI Semibold", "color": INK},
            "title": {"fontSize": 11, "fontFace": "Segoe UI Semibold", "color": INK},
            "header": {"fontSize": 11, "fontFace": "Segoe UI Semibold", "color": INK},
            "label": {"fontSize": 10, "fontFace": "Segoe UI", "color": INK2},
        },
        "visualStyles": {
            "page": {"*": {"background": [{"color": solid(BG), "transparency": 0}],
                           "outspace": [{"color": solid(BG), "transparency": 0}]}},
            "*": {"*": {
                "background": [{"show": True, "color": solid("#ffffff"), "transparency": 0}],
                "border": [{"show": True, "color": solid(LINE), "radius": 10}],
                "dropShadow": [{"show": False}],
                "padding": [{"top": 10, "bottom": 10, "left": 14, "right": 14}],
                "title": [{"fontColor": solid(INK), "fontSize": 11, "fontFamily": "Segoe UI Semibold"}],
            }},
            "card": {"*": {"categoryLabels": [{"show": True, "fontSize": 10, "color": solid(INK2)}]}},
            "tableEx": {"*": {
                "grid": [{"gridVertical": False, "gridHorizontal": True, "gridHorizontalColor": solid("#ececec"),
                          "rowPadding": 4, "outlineColor": solid(LINE)}],
                "columnHeaders": [{"fontColor": solid(INK2), "backColor": solid("#ffffff"), "fontSize": 9,
                                   "fontFamily": "Segoe UI Semibold"}],
                "values": [{"fontColorPrimary": solid(INK), "backColorPrimary": solid("#ffffff"),
                            "fontColorSecondary": solid(INK), "backColorSecondary": solid("#f8f9fb"),
                            "fontSize": 9}],
            }},
            "slicer": {"*": {"items": [{"fontColor": solid(INK), "textSize": 10}],
                             "header": [{"show": False}]}},
        },
    }


def report(base):
    write_json(base / "definition.pbir", {
        "$schema": SCHEMA + "/item/report/definitionProperties/2.0.0/schema.json",
        "version": "4.0", "datasetReference": {"byPath": {"path": "../" + NAME + ".SemanticModel"}}})
    write_json(base / ".platform", {
        "$schema": SCHEMA + "/gitIntegration/platformProperties/2.0.0/schema.json",
        "metadata": {"type": "Report", "displayName": NAME},
        "config": {"version": "2.0", "logicalId": guid("report")}})
    d = base / "definition"
    write_json(d / "version.json", {"$schema": SCHEMA + "/item/report/definition/versionMetadata/1.0.0/schema.json",
                                    "version": "2.0.0"})
    write_json(base / "StaticResources" / "RegisteredResources" / "BasketOdds.json", theme())
    versions = {"visual": "2.0.0", "report": "3.0.0", "page": "2.0.0"}
    write_json(d / "report.json", {
        "$schema": SCHEMA + "/item/report/definition/report/3.0.0/schema.json",
        "themeCollection": {"customTheme": {"name": "BasketOdds.json", "reportVersionAtImport": versions,
                                            "type": "RegisteredResources"}},
        "resourcePackages": [{"name": "RegisteredResources", "type": "RegisteredResources",
                              "items": [{"name": "BasketOdds.json", "path": "BasketOdds.json", "type": "CustomTheme"}]}]})
    pages = [page_this_week(), page_plan(), page_buy(), page_shelf()]
    write_json(d / "pages" / "pages.json", {
        "$schema": SCHEMA + "/item/report/definition/pagesMetadata/1.0.0/schema.json",
        "pageOrder": [p[0] for p in pages], "activePageName": pages[0][0]})
    for pid, title, visuals in pages:
        write_json(d / "pages" / pid / "page.json", {
            "$schema": SCHEMA + "/item/report/definition/page/2.0.0/schema.json",
            "name": pid, "displayName": title, "displayOption": "FitToPage", "height": 720, "width": 1280})
        for v in visuals:
            write_json(d / "pages" / pid / "visuals" / v["name"] / "visual.json", v)


def main():
    for sub in (NAME + ".SemanticModel", NAME + ".Report"):
        shutil.rmtree(ROOT / sub, ignore_errors=True)
    write_json(ROOT / (NAME + ".pbip"), {
        "$schema": SCHEMA + "/pbip/pbipProperties/1.0.0/schema.json",
        "version": "1.0", "artifacts": [{"report": {"path": NAME + ".Report"}}],
        "settings": {"enableAutoRecovery": True}})
    write(ROOT / ".gitignore", "**/.pbi/localSettings.json\n**/.pbi/cache.abf\n")
    model(ROOT / (NAME + ".SemanticModel"))
    report(ROOT / (NAME + ".Report"))
    print("wrote", ROOT / (NAME + ".pbip"))


if __name__ == "__main__":
    main()
