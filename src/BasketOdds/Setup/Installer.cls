/// Sets up a fresh SCO instance for Basket Odds. Runs at image build time
/// (see iris.script) and can be run again: every step checks before it acts.
Class BasketOdds.Setup.Installer
{

/// Row counts of the contest dataset at the pinned commit.
/// The install fails if the loaded data does not match.
Parameter EXPECTED = "SupplyShipment:1777,SupplyShipmentLine:2786,PurchaseOrder:1510,PurchaseOrderLine:2974,SalesOrder:3620,SalesOrderLine:7161,SalesShipment:4204,ProductInventory:120,BOM:39,Supplier:6,Product:24,Customer:10,Location:17";

ClassMethod Run(dataDir As %String) As %Status
{
    set sc = $$$OK
    try {
        $$$ThrowOnError(..Security())
        $$$ThrowOnError(..LoadDataset(dataDir))
        $$$ThrowOnError(..CheckDataset())
        $$$ThrowOnError(##class(BasketOdds.Setup.KPIs).Register())
        $$$ThrowOnError(##class(BasketOdds.Setup.KPIs).Check())
        $$$ThrowOnError(..WebApp())
        $$$ThrowOnError(##class(BasketOdds.Setup.LotsCheck).Run())
        write "CHECK: OK", !
    } catch ex {
        set sc = ex.AsStatus()
        write "CHECK: FAILED ", $SYSTEM.Status.GetErrorText(sc), !
    }
    quit sc
}

/// Fixes two things that break a fresh SCO Community container:
/// expired default passwords (every REST call answers 401) and analytics
/// turned off for /csp/sc (IRIS BI pages answer 403).
ClassMethod Security() As %Status
{
    new $namespace
    set $namespace = "%SYS"
    for user = "SuperUser", "CSPSystem" {
        $$$ThrowOnError(##class(Security.Users).UnExpireUserPasswords(user))
    }
    set props("DeepSeeEnabled") = 1
    $$$ThrowOnError(##class(Security.Applications).Modify("/csp/sc", .props))
    write "Security: passwords unexpired, analytics enabled on /csp/sc", !
    quit $$$OK
}

/// Creates or updates the web application of our REST API. Password login
/// (HTTP Basic), never unauthenticated access with %All.
ClassMethod WebApp() As %Status
{
    new $namespace
    set $namespace = "%SYS"
    set name = "/api/basketodds/v1"
    set props("NameSpace") = "SC"
    set props("DispatchClass") = "BasketOdds.API.REST"
    set props("Enabled") = 1
    set props("AutheEnabled") = 32
    set props("Description") = "Basket Odds REST API"
    if ##class(Security.Applications).Exists(name) {
        $$$ThrowOnError(##class(Security.Applications).Modify(name, .props))
    } else {
        $$$ThrowOnError(##class(Security.Applications).Create(name, .props))
    }
    write "Web app: ", name, !
    quit $$$OK
}

/// Loads the 17 contest CSVs with the SCO data loader. The loader skips
/// BOM.csv, so the BOM is rewritten with the headers LoadBOM expects and
/// loaded on its own.
ClassMethod LoadDataset(dataDir As %String) As %Status
{
    if ..Count("SupplyShipment") > 0 {
        write "Dataset: already loaded, skipping", !
        quit $$$OK
    }
    set start = $zh
    do ##class(SC.Core.Util.DataLoader).LoadData(dataDir)
    set bomDir = dataDir _ "bom/"
    do ..PrepareBOM(dataDir _ "BOM.csv", bomDir _ "bom.csv")
    do ##class(SC.Core.Util.DataLoader).LoadBOM(bomDir)
    write !, "Dataset: loaded in ", $fnumber($zh - start, , 0), " s", !
    quit $$$OK
}

/// Rewrites BOM.csv with the column names LoadBOM expects
/// and Is Alternate as 1/0 instead of YES/NO.
ClassMethod PrepareBOM(source As %String, target As %String) [ Language = python ]
{
    import csv, os
    os.makedirs(os.path.dirname(target), exist_ok=True)
    with open(source, newline="") as src, open(target, "w", newline="") as dst:
        rows = csv.reader(src)
        next(rows)
        out = csv.writer(dst)
        out.writerow(["bomid", "ProductId", "ItemId", "ParentItemId", "Quantity",
                      "UnitofMeasure", "IsAlternate", "SubstituteFor"])
        for row in rows:
            row[6] = "1" if row[6].strip().upper() == "YES" else "0"
            out.writerow(row)
}

/// Compares the loaded row counts with EXPECTED and fails on any difference.
ClassMethod CheckDataset() As %Status
{
    set errors = ""
    set report = ""
    for i = 1:1:$length(..#EXPECTED, ",") {
        set pair = $piece(..#EXPECTED, ",", i)
        set table = $piece(pair, ":", 1)
        set expected = $piece(pair, ":", 2)
        set actual = ..Count(table)
        set report = report _ $listbuild(table _ "=" _ actual)
        if actual '= expected {
            set errors = errors _ $listbuild(table _ " expected " _ expected _ " got " _ actual)
        }
    }
    write "Dataset: ", $listtostring(report, ", "), !
    if errors '= "" {
        quit $$$ERROR($$$GeneralError, "Dataset counts differ: " _ $listtostring(errors, "; "))
    }
    quit $$$OK
}

ClassMethod Count(table As %String) As %Integer
{
    set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) FROM SC_Data." _ table)
    if rs.%SQLCODE < 0 {
        $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message))
    }
    do rs.%Next()
    quit +rs.%GetData(1)
}

}
