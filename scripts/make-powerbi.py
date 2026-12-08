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
    "Goals": [
        ("GoalId", "string", None), ("Basket", "string", None), ("Baskets", "int64", "#,0"), ("Due", "dateTime", "yyyy-mm-dd"),
        ("Status", "string", None), ("Chance", "double", "0%"), ("CountOn", "int64", "#,0"),
        ("CheckedAsOf", "dateTime", "yyyy-mm-dd"), ("Note", "string", None),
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


def visual(vid, x, y, w, h, vtype, roles, title, sort=None):
    query = {"queryState": {role: {"projections": items} for role, items in roles.items()}}
    if sort:
        query["sortDefinition"] = {"sort": [sort], "isDefaultSort": False}
    return {
        "$schema": SCHEMA + "/item/report/definition/visualContainer/2.0.0/schema.json",
        "name": vid,
        "position": {"x": x, "y": y, "z": 0, "width": w, "height": h},
        "visual": {
            "visualType": vtype,
            "query": query,
            "visualContainerObjects": {"title": [{"properties": {
                "show": literal("true"), "text": literal("'" + title.replace("'", "''") + "'")}}]},
            "drillFilterOtherVisuals": True,
        },
    }


def card(vid, x, y, table, name, title=None):
    v = visual(vid, x, y, 240, 110, "card", {"Values": [proj(meas(table, name), table, name)]}, title or name)
    # Full value ($885,010), not a display unit the reader's locale picks for it
    v["visual"]["objects"] = {"labels": [{"properties": {"labelDisplayUnits": literal("1D")}}]}
    return v


def page_this_week():
    v = [
        card("c1", 20, 20, "Orders", "Open orders"),
        card("c2", 270, 20, "Orders", "Orders expected on time"),
        card("c3", 520, 20, "Orders", "Orders already late"),
        card("c4", 770, 20, "PlanWeeks", "Plan on time share", "Demand plan on time"),
        card("c5", 1020, 20, "ShelfLoss", "Expiring unused value", "Stock expiring unused"),
        visual("bands", 20, 150, 400, 550, "clusteredBarChart", {
            "Category": [proj(col("Orders", "ChanceBand"), "Orders", "ChanceBand")],
            "Y": [proj(meas("Orders", "Baskets in open orders"), "Orders", "Baskets in open orders")]},
            "Baskets in open orders by chance to ship on time"),
        visual("orders", 440, 150, 820, 550, "tableEx", {"Values": [
            proj(col("Orders", n), "Orders", n) for n in
            ("OrderId", "Customer", "CommittedShip", "Baskets", "ChanceOnTime", "LikelyShip", "HeldBy")]},
            "Orders least likely to ship on time, and the part that holds them",
            sort={"field": col("Orders", "ChanceOnTime"), "direction": "Ascending"}),
    ]
    return "this-week", "This week", v


def page_plan():
    v = [
        card("p1", 20, 20, "PlanWeeks", "Plan baskets"),
        card("p2", 270, 20, "PlanWeeks", "Plan on time"),
        card("p3", 520, 20, "PlanWeeks", "Plan late"),
        card("p4", 770, 20, "PlanWeeks", "Plan with no parts"),
        visual("weeks", 20, 150, 820, 550, "columnChart", {
            "Category": [proj(col("PlanWeeks", "WeekStart"), "PlanWeeks", "WeekStart")],
            "Y": [proj(meas("PlanWeeks", n), "PlanWeeks", n) for n in ("Plan on time", "Plan late", "Plan with no parts")]},
            "Demand plan by week: on time, late, no parts"),
        visual("basket", 860, 150, 400, 260, "slicer", {
            "Values": [proj(col("PlanWeeks", "Basket"), "PlanWeeks", "Basket")]}, "Basket"),
        visual("short", 860, 430, 400, 270, "tableEx", {"Values": [
            proj(col("PlanWeeks", n), "PlanWeeks", n) for n in ("Basket", "WeekStart", "ShortPart")]},
            "Part that runs short, by basket and week"),
    ]
    return "demand-plan", "Demand plan", v


def page_buy():
    v = [
        card("b1", 20, 20, "BuyPlan", "Purchases to place"),
        card("b2", 270, 20, "BuyPlan", "Purchase value"),
        card("b3", 520, 20, "LineCuts", "Lines to cut", "Open purchase lines to cut"),
        card("b4", 770, 20, "LineCuts", "Value cut", "Value of the cuts"),
        visual("buy", 20, 150, 1240, 250, "tableEx", {"Values": [
            proj(col("BuyPlan", n), "BuyPlan", n) for n in
            ("Part", "Supplier", "OrderBy", "ArriveBy", "Units", "OrderValue", "CoversTo")]},
            "What to buy, from whom and by when",
            sort={"field": col("BuyPlan", "OrderBy"), "direction": "Ascending"}),
        visual("cuts", 20, 420, 1240, 280, "tableEx", {"Values": [
            proj(col("LineCuts", n), "LineCuts", n) for n in
            ("Part", "Supplier", "Ships", "OnLine", "Cut", "Keep", "CutValue")]},
            "Open purchase lines to reduce: these units would expire before any basket uses them",
            sort={"field": col("LineCuts", "CutValue"), "direction": "Descending"}),
    ]
    return "buy-and-cut", "Buy and cut", v


def page_shelf():
    v = [
        card("s1", 20, 20, "ShelfLoss", "Expired value"),
        card("s2", 270, 20, "ShelfLoss", "Under 21 days value", "Under 21 days of shelf life"),
        card("s3", 520, 20, "ShelfLoss", "Expiring unused value", "Expiring unused by the horizon"),
        visual("loss", 20, 150, 1240, 550, "clusteredBarChart", {
            "Category": [proj(col("ShelfLoss", "Item"), "ShelfLoss", "Item")],
            "Y": [proj(meas("ShelfLoss", n), "ShelfLoss", n) for n in
                  ("Expired value", "Under 21 days value", "Expiring unused value")]},
            "Where the money expires, by item",
            sort={"field": meas("ShelfLoss", "Expiring unused value"), "direction": "Descending"}),
    ]
    return "shelf-life", "Shelf life", v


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
    write_json(d / "report.json", {"$schema": SCHEMA + "/item/report/definition/report/3.0.0/schema.json",
                                   "themeCollection": {}})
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
