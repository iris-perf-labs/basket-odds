/// Sets up a fresh SCO instance for Basket Odds. Runs at image build time
/// (see iris.script) and can be run again: every step checks before it acts.
Class BasketOdds.Setup.Installer
{

/// Row counts of the contest dataset at the pinned commit.
/// The install fails if the loaded data does not match.
Parameter EXPECTED = "SupplyShipment:1777,SupplyShipmentLine:2786,PurchaseOrder:1510,PurchaseOrderLine:2974,SalesOrder:3620,SalesOrderLine:7161,SalesShipment:4204,ProductInventory:120,BOM:39,Supplier:6,Product:24,Customer:10,Location:17";

ClassMethod Run(dataDir As %String, fromPackage As %Boolean = 0) As %Status
{
    set sc = $$$OK
    try {
        $$$ThrowOnError(..Security())
        $$$ThrowOnError(..LoadDataset(dataDir))
        $$$ThrowOnError(..CheckDataset())
        $$$ThrowOnError(..Humidity())
        // SCO's Scenario Analysis template of the shortages, before the first run raises them.
        $$$ThrowOnError(##class(BasketOdds.SCO.WhatIf).Install())
        $$$ThrowOnError(##class(BasketOdds.Setup.KPIs).Register())
        $$$ThrowOnError(##class(BasketOdds.Setup.KPIs).Check())
        $$$ThrowOnError(..WebApp())
        $$$ThrowOnError(..PagesApp(dataDir))
        $$$ThrowOnError(..Users('fromPackage, ##class(%File).ParentDirectoryName(##class(%File).NormalizeDirectory(dataDir))))
        $$$ThrowOnError(##class(BasketOdds.Setup.LotsCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Humidity.Assess).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.HumidityCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.TravelCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Engine.Odds).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.OddsCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.WhatIfCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Engine.Backtest).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.BacktestCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Engine.Health).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.DataHealthCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.ActionsCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.PurchaseCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.UndoCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.ChaseCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.TaskCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.ReceiptCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.AuditCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.StockCheck).Run())
        // Before the explain check, which reads GET /dashboard.
        $$$ThrowOnError(##class(BasketOdds.Setup.Dashboard).Create())
        $$$ThrowOnError(##class(BasketOdds.Setup.ExplainCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.DocsCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.ScenarioCheck).Run(0))
        $$$ThrowOnError(##class(BasketOdds.Setup.PromisesCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.BICheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.AnalysisCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.ChoiceCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.AgreeCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.NumbersCheck).Run())
        $$$ThrowOnError(##class(BasketOdds.Setup.Dashboard).Check())
        $$$ThrowOnError(..DailyTask())
        write "CHECK: OK", !
    } catch ex {
        set sc = ex.AsStatus()
        write "CHECK: FAILED ", $SYSTEM.Status.GetErrorText(sc), !
    }
    quit sc
}

/// Install from the IPM package (module.xml), in the SC namespace of an SCO instance that
/// already runs. root is the folder of the package. Paths that the Docker image fixes at
/// /home/irisowner/app are pointed at root, the contest dataset is fetched and checked
/// against data/SHA256SUMS, then the same steps as the image build run. The instance keeps
/// its own passwords: only the Basket Odds roles are added, and the sam and viewer demo
/// users only when BO_DEMO_PASSWORD is set in the environment of the instance.
ClassMethod Package(root As %String) As %Status
{
    set sc = $$$OK, level = $tlevel
    try {
        if $namespace '= "SC" $$$ThrowStatus($$$ERROR($$$GeneralError, "Install Basket Odds in the SC namespace, not " _ $namespace))
        set root = ##class(%File).NormalizeDirectory(root)
        if '##class(%File).CreateDirectoryChain(root _ "inbox/weather/archive") $$$ThrowStatus($$$ERROR($$$GeneralError, "Cannot create " _ root _ "inbox/weather/archive"))
        set url = "https://raw.githubusercontent.com/isc-chlangle/sc-developer-contest-setup/90f15b90705043aab2cd79092db925acc3604a62/dataset"
        set rc = $zf(-100, "/SHELL", "sh", root _ "scripts/fetch-dataset.sh", url, root _ "data")
        if rc '= 0 $$$ThrowStatus($$$ERROR($$$GeneralError, "Dataset download or checksum failed (exit " _ rc _ "), see scripts/fetch-dataset.sh"))
        write "Dataset: files present and checked", !
        set ^BasketOdds.Config("pythonPath") = root _ "src/python"
        set ^BasketOdds.Config("weatherInbox") = root _ "inbox/weather/"
        set ^BasketOdds.Config("weatherSnapshot") = root _ "data/weather/open-meteo-harrisburg.json"
        set ^BasketOdds.Config("scenarioDir") = root _ "data/scenarios/"
        $$$ThrowOnError(..Run(root _ "data/", 1))
    } catch ex {
        set sc = ex.AsStatus()
        write "CHECK: FAILED ", $SYSTEM.Status.GetErrorText(sc), !
    }
    // IPM runs this inside its own transaction, and LOAD DATA commits as it loads, which ends
    // it. Open the level again so IPM can close it; what was loaded is already committed.
    while $tlevel < level { tstart }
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
    set task.Description = "Follow approved actions in SCO, run the odds and the buy plan, check data health and promised orders."
    set task.TimePeriod = 0, task.TimePeriodEvery = 1, task.DailyFrequency = 0, task.DailyStartTime = 6 * 3600
    set task.RunAsUser = "SuperUser"
    set sc = task.%Save()
    quit:$$$ISERR(sc) sc
    write "Daily task: ", name, " at 06:00 (id ", task.%Id(), ")", !
    quit $$$OK
}

/// Creates or updates the web application of our REST API. Password login
/// (HTTP Basic), never unauthenticated access with %All.
/// /basketodds: plain files (the app and the API documentation page), served without a password because
/// they hold no data. Every number they show comes from the API, which asks for one.
ClassMethod PagesApp(dataDir As %String) As %Status
{
    set dir = ##class(%File).NormalizeDirectory(##class(%File).ParentDirectoryName(##class(%File).NormalizeDirectory(dataDir)) _ "src/web")
    if '##class(%File).Exists(dir _ "api-docs/index.html") || '##class(%File).Exists(dir _ "app/index.html") {
        quit $$$ERROR($$$GeneralError, "Pages not found in " _ dir)
    }
    new $namespace
    set $namespace = "%SYS"
    set name = "/basketodds"
    set props("NameSpace") = "SC"
    set props("Enabled") = 1
    set props("AutheEnabled") = 64
    set props("Path") = dir
    set props("ServeFiles") = 1
    set props("DispatchClass") = ""
    set props("MatchRoles") = ""
    set props("Description") = "Basket Odds pages: files only, no data; the API behind them asks for a password"
    if ##class(Security.Applications).Exists(name) {
        $$$ThrowOnError(##class(Security.Applications).Modify(name, .props))
    } else {
        $$$ThrowOnError(##class(Security.Applications).Create(name, .props))
    }
    write "Pages: ", name, "/app/index.html (the app) and ", name, "/api-docs/index.html (API documentation)", !
    quit $$$OK
}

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
    // Writing to the app tables is a right of the API, not of the user: the
    // BasketOddsWriter role is granted only while a request runs in this web
    // application. A reader connected by ODBC (the Power BI path) can select
    // but cannot write, so it cannot change an action or forge an audit row.
    if '##class(Security.Roles).Exists("BasketOddsWriter") {
        $$$ThrowOnError(##class(Security.Roles).Create("BasketOddsWriter", "Writes the Basket Odds tables, only inside the REST API", ""))
    }
    set props("MatchRoles") = ":BasketOddsWriter"
    // Approving and undoing open and close SCO issues through the SCO Data
    // API, which reads the data model with the role its own REST app grants
    // (SC_SC_Dictionary_All). Without it a planner gets a 500 on undo.
    if ##class(Security.Roles).Exists("SC_SC_Dictionary_All") {
        set props("MatchRoles") = props("MatchRoles") _ ":SC_SC_Dictionary_All"
    }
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

/// The demo users' password when .env sets none. It is public on purpose: the sign-in page offers it,
/// so a judge signs in with one click. It is safe because docker-compose.yml publishes the ports on
/// 127.0.0.1 only: nobody else reaches the app. A password set in .env is never offered, unless
/// BO_DEMO_PUBLIC=1 says the instance is an online demo (sam approves, the day starts over every night).
/// The demo users never reach the Management Portal.
Parameter DEMOPASSWORD = "holiday-demo";

/// BO_DEMO_PUBLIC=1: an online demo. A hosted deployment may hand a variable over masked (asterisks),
/// so any value other than empty or 0 counts as on.
ClassMethod DemoPublic() As %Boolean
{
    set value = $zstrip($system.Util.GetEnviron("BO_DEMO_PUBLIC"), "<>W")
    quit (value '= "") && (value '= "0")
}

/// Demo users and passwords. No factory password survives the build: SuperUser, _SYSTEM and
/// Admin get BO_ADMIN_PASSWORD, or a random one written to admin-password.txt in the app folder
/// (read it with docker exec); the demo users sam (planner, approves) and viewer (reads only)
/// get BO_DEMO_PASSWORD, or DEMOPASSWORD. Both come from .env through the build, never from git.
/// Init method for a hosted deployment (InterSystems Developer Cloud): SC:##class(BasketOdds.Setup.Installer).CloudStart()
/// It runs after every start, because the image is built without the passwords. They come from the
/// deployment's variables BO_ADMIN_PASSWORD and BO_DEMO_PASSWORD; without a demo password the demo
/// users are switched off, so the public demo password of a local install never works online.
ClassMethod CloudStart() As %Status
{
    if ..Env("BO_DEMO_PASSWORD") = "" {
        new $namespace
        set $namespace = "%SYS"
        for name = "sam", "viewer" {
            continue:'##class(Security.Users).Exists(name)
            kill props
            set props("Enabled") = 0
            $$$ThrowOnError(##class(Security.Users).Modify(name, .props))
        }
        quit $$$ERROR($$$GeneralError, "BO_DEMO_PASSWORD is not set: the demo users are switched off")
    }
    quit ..Users(1, "/home/irisowner/app/")
}

/// A variable of the environment, empty when it only holds the mask a hosted build passes
/// in place of a secret (asterisks).
ClassMethod Env(name As %String) As %String
{
    set value = $system.Util.GetEnviron(name)
    quit $select($translate(value, "*") = "": "", 1: value)
}

/// With the default demo password, or BO_DEMO_PUBLIC=1, the sign-in page gets demo.json, which
/// offers the demo users with their password; a password of your own is never written there.
/// From the IPM package (replaceDefaults = 0) the instance keeps its passwords; demo users
/// are created only when BO_DEMO_PASSWORD is set.
ClassMethod Users(replaceDefaults As %Boolean = 1, root As %String = "") As %Status
{
    set admin = ..Env("BO_ADMIN_PASSWORD")
    set demo = ..Env("BO_DEMO_PASSWORD"), adminFile = ""
    if replaceDefaults && (demo = "") set demo = ..#DEMOPASSWORD
    if replaceDefaults && (admin = "") {
        set admin = $translate($system.Encryption.Base64Encode($system.Encryption.GenCryptRand(12)), "+/=", "kpq")
        if root '= "" {
            set adminFile = ##class(%File).NormalizeDirectory(root) _ "admin-password.txt"
            set f = ##class(%Stream.FileCharacter).%New()
            $$$ThrowOnError(f.LinkToFile(adminFile))
            do f.WriteLine(admin)
            $$$ThrowOnError(f.%Save())
        }
    }
    if 'replaceDefaults {
        set admin = ""
        if demo = "" write "Users: no BO_DEMO_PASSWORD, demo users not created; sign in with your own account", !
        if (demo '= "") && (($length(demo) < 8) || ($zconvert(demo, "L") [ "change-me")) {
            quit $$$ERROR($$$GeneralError, "BO_DEMO_PASSWORD must have 8 characters or more and not be the one in .env.example")
        }
    } elseif ($length(admin) < 8) || ($length(demo) < 8) {
        quit $$$ERROR($$$GeneralError, "Set BO_ADMIN_PASSWORD and BO_DEMO_PASSWORD (8 characters or more) in .env, see .env.example")
    }
    if replaceDefaults && ((admin = demo) || ($zconvert(admin, "L") [ "change-me") || ($zconvert(demo, "L") [ "change-me")) {
        quit $$$ERROR($$$GeneralError, "Use two different passwords of your own, not the ones in .env.example")
    }

    new $namespace
    set $namespace = "%SYS"
    // Reading needs the data database and SQL read on SC_Data; the app writes only to its own
    // schema (promised orders, actions, runs). Approving adds the BasketOdds_Approve resource.
    // The Basket Odds dashboard lives in the User Portal of /csp/sc: that web app asks for
    // %Ens_Portal and the portal for %DeepSee_Portal, both use only, no edit.
    set resources = "%DB_SC:RW,%DeepSee_Portal:U,%Ens_Portal:U"
    if '##class(Security.Roles).Exists("BasketOddsViewer") {
        $$$ThrowOnError(##class(Security.Roles).Create("BasketOddsViewer", "Reads Basket Odds and writes only to its own tables", resources))
    } else {
        kill props
        set props("Resources") = resources
        $$$ThrowOnError(##class(Security.Roles).Modify("BasketOddsViewer", .props))
    }
    for user = "SuperUser", "_SYSTEM", "Admin" {
        quit:(admin = "")
        continue:'##class(Security.Users).Exists(user)
        kill props
        set props("Password") = admin, props("ChangePassword") = 0
        $$$ThrowOnError(##class(Security.Users).Modify(user, .props))
    }
    for user = $lb("sam", "BasketOddsViewer,BasketOddsApprover", "Sam, planner (approves)"), $lb("viewer", "BasketOddsViewer", "Reads only") {
        quit:(demo = "")
        set name = $list(user, 1)
        if ##class(Security.Users).Exists(name) {
            kill props
            set props("Password") = demo, props("Roles") = $list(user, 2), props("Enabled") = 1
            $$$ThrowOnError(##class(Security.Users).Modify(name, .props))
        } else {
            $$$ThrowOnError(##class(Security.Users).Create(name, $list(user, 2), demo, $list(user, 3)))
        }
    }

    set $namespace = "SC"
    // Installs before this version gave the reader role INSERT and UPDATE: take them back.
    do ##class(%SQL.Statement).%ExecDirect(, "REVOKE INSERT, UPDATE ON SCHEMA BasketOdds_Data FROM BasketOddsViewer")
    for sql = "GRANT SELECT ON SCHEMA SC_Data TO BasketOddsViewer", "GRANT SELECT ON SCHEMA BasketOdds_Data TO BasketOddsViewer",
              "GRANT SELECT ON SCHEMA BasketOdds_BI TO BasketOddsViewer", "GRANT SELECT, INSERT, UPDATE ON SCHEMA BasketOdds_Data TO BasketOddsWriter",
              // SCO's KPI definitions and issue analyses: the app shows SCO's own KPI values and recommendations.
              "GRANT SELECT ON SC_Core_Analytics_KPI.KpiDefinition TO BasketOddsViewer", "GRANT SELECT ON SC_Core_Data_Internal.IssueAnalysis TO BasketOddsViewer",
              // SCO looks up the waiting task when a planner chooses an option of an issue analysis.
              "GRANT SELECT ON EnsLib_Workflow.TaskResponse TO BasketOddsApprover",
              "GRANT EXECUTE ON BasketOdds_Setup.Scenario_MovedEta TO BasketOddsViewer" {
        set rs = ##class(%SQL.Statement).%ExecDirect(, sql)
        if rs.%SQLCODE < 0 quit
    }
    if rs.%SQLCODE < 0 quit $$$ERROR($$$GeneralError, "Grant failed: " _ rs.%Message)
    write "Users: roles ready", $select(demo '= "": "; sam (approves), viewer (reads only)", 1: ""), $select(admin '= "": "; default passwords replaced", 1: ""), !
    if adminFile '= "" write "Users: no BO_ADMIN_PASSWORD, a random one is in ", adminFile, " (docker exec basket-odds cat ", adminFile, ")", !
    // The sign-in page offers the demo users only when their password is meant to be public: the
    // default one, or BO_DEMO_PUBLIC=1 (an online demo). A password chosen in .env stays private.
    set hintFile = $select(root '= "": ##class(%File).NormalizeDirectory(root) _ "src/web/app/demo.json", 1: "")
    // Without public demo users the file says so ({"users": []}), so the page reads it without an error.
    if hintFile '= "" {
        set f = ##class(%Stream.FileCharacter).%New()
        do:##class(%File).Exists(hintFile) ##class(%File).Delete(hintFile)
        $$$ThrowOnError(f.LinkToFile(hintFile))
        do f.Write({"users": []}.%ToJSON())
        $$$ThrowOnError(f.%Save())
    }
    if (demo '= "") && (hintFile '= "") && ((demo = ..#DEMOPASSWORD) || ..DemoPublic()) {
        set hint = {"users": [{"user": "sam", "role": "plans and approves"}, {"user": "viewer", "role": "reads only"}], "password": (demo)}
        set f = ##class(%Stream.FileCharacter).%New()
        do:##class(%File).Exists(hintFile) ##class(%File).Delete(hintFile)
        $$$ThrowOnError(f.LinkToFile(hintFile))
        do f.Write(hint.%ToJSON())
        $$$ThrowOnError(f.%Save())
        write "Users: the sign-in page offers sam and viewer (src/web/app/demo.json)", !
    }
    // An online demo starts its day over every night (Config.SetDemoReset), so each visitor finds
    // the same clean day. Here the namespace is %SYS, hence the reference to SC.
    if ..DemoPublic() {
        set ^|"SC"|BasketOdds.Config("demoReset") = 1
        write "Users: online demo, the demo day starts over every night", !
    }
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
