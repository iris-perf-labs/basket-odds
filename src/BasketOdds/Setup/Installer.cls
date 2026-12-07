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
        $$$ThrowOnError(..Humidity())
        $$$ThrowOnError(##class(BasketOdds.Setup.KPIs).Register())
        $$$ThrowOnError(##class(BasketOdds.Setup.KPIs).Check())
        $$$ThrowOnError(..WebApp())
        $$$ThrowOnError(##class(BasketOdds.Setup.LotsCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Humidity.Assess).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.HumidityCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Engine.Odds).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.OddsCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Engine.Backtest).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.BacktestCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Engine.Health).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.DataHealthCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.ActionsCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.GoalsCheck).Run())
        $$$ThrowOnError(..DailyTask())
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

/// Task 3 data path: registers the weather Data Integration pipeline on the
/// SCO production, drops the weather file in its inbox, waits for the
/// pipeline to load it, then estimates humidity per zone.
ClassMethod Humidity() As %Status
{
    $$$QuitOnError(##class(BasketOdds.Setup.Production).Install())
    set since = $zdatetime($horolog, 3)
    $$$QuitOnError(##class(BasketOdds.Weather.Feed).Fetch($get(^BasketOdds.Config("weatherMode"), "snapshot"), , .rows))
    $$$QuitOnError(##class(BasketOdds.Setup.Production).WaitForWeather(rows, since))
    $$$QuitOnError(##class(BasketOdds.Humidity.Model).Seed())
    quit ##class(BasketOdds.Humidity.Model).Run()
}

/// Schedules BasketOdds.Engine.Daily every day at 06:00 (created once).
ClassMethod DailyTask() As %Status
{
    set name = ##class(BasketOdds.Engine.Daily).#TaskName
    set id = ##class(%SYS.Task).FindId(name)
    set task = $select(id '= "": ##class(%SYS.Task).%OpenId(id), 1: ##class(%SYS.Task).%New())
    set task.Name = name, task.NameSpace = "SC", task.TaskClass = "BasketOdds.Engine.Daily"
    set task.Description = "Follow approved actions in SCO, run the odds and the buy plan, check data health and saved goals."
    set task.TimePeriod = 0, task.TimePeriodEvery = 1, task.DailyFrequency = 0, task.DailyStartTime = 6 * 3600
    set task.RunAsUser = "SuperUser"
    set sc = task.%Save()
    quit:$$$ISERR(sc) sc
    write "Daily task: ", name, " at 06:00 (id ", task.%Id(), ")", !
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
    // Approving actions needs this resource; the role groups it for planners.
    if '##class(Security.Resources).Exists("BasketOdds_Approve") {
        $$$ThrowOnError(##class(Security.Resources).Create("BasketOdds_Approve", "Approve Basket Odds actions", "", ""))
    }
    if '##class(Security.Roles).Exists("BasketOddsApprover") {
        $$$ThrowOnError(##class(Security.Roles).Create("BasketOddsApprover", "Approves Basket Odds actions", "BasketOdds_Approve" _ ":U"))
    }
    write "Web app: ", name, " (approving needs ", "BasketOdds_Approve", ")", !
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
    // LOAD DATA runs on the Java external server. If that server is still
    // starting, some tables load 0 rows with only a message, so start it first.
    $$$ThrowOnError(..JavaServer())
    set start = $zh
    do ##class(SC.Core.Util.DataLoader).LoadData(dataDir)
    set bomDir = dataDir _ "bom/"
    do ..PrepareBOM(dataDir _ "BOM.csv", bomDir _ "bom.csv")
    do ##class(SC.Core.Util.DataLoader).LoadBOM(bomDir)
    write !, "Dataset: loaded in ", $fnumber($zh - start, , 0), " s", !
    quit $$$OK
}

/// Starts the Java external server used by LOAD DATA, with a few tries,
/// and fails if it is still not running.
ClassMethod JavaServer() As %Status
{
    set name = "%Java Server"
    for try = 1:1:3 {
        quit:$system.external.isServerRunning(name)
        try {
            do $system.external.startServer(name)
        } catch ex {
            write "Java server: try ", try, " failed (", ex.DisplayString(), ")", !
        }
    }
    if '$system.external.isServerRunning(name) {
        quit $$$ERROR($$$GeneralError, "The Java external server did not start, so LOAD DATA cannot run")
    }
    write "Java server: running", !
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
