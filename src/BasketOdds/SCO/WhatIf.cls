Include Ensemble

/// SCO's own Scenario Analysis (scsam) for the store orders that wait for a part: the three options of
/// the shortage issue (wait, call the supplier, buy a backup) as transformation rules, each run on a
/// snapshot of SCO's data, checked by a validation rule and measured by impact rules. The real tables
/// are never touched: the call moves the delivery's ETA and the backup is a purchase order, both only
/// inside the option's snapshot.
///
/// It answers a different question from the odds, and the app shows it apart from them: if every
/// date in SCO holds, how many units of the part are at the dock by the shipping day? SCO counts the
/// trucks by their ETA; the odds count how often trucks like these really arrived by then.
///
/// One run per shortage issue and data day (Start, from Engine.Shortage.Raise). When Sam chooses an
/// option, Resolve closes the run with that option's snapshot: SCO keeps it, drops the others and calls
/// the template's call action (WhatIfAction), which places nothing, since the app has already done what
/// the option says.
Class BasketOdds.SCO.WhatIf
{

Parameter TEMPLATE = "BasketOddsShortage";

/// Marks the backup purchase that exists only in a snapshot.
Parameter PREFIX = "BO-WHATIF-";

/// Option names of the shortage issue (AnalysisContext.Scenarios) by transformation rule.
ClassMethod Options() As %DynamicObject
{
    quit {"BOWait": "Do nothing", "BOCallSupplier": "Call the supplier first", "BOBuyBackup": "Buy a backup"}
}

ClassMethod Template() As %DynamicObject
{
    set c = "##class(" _ $classname() _ ").", act = "BasketOdds.SCO.WhatIfAction"
    quit {
        "name": (..#TEMPLATE),
        "transformation": {"name": "BasketOddsShortageOptions", "rules": [
            {"name": "BOWait", "description": "Do nothing: wait for the deliveries on the road", "type": "ObjectScript",
                "expression": (c _ "Wait()"), "parameters": [], "callAction": (act)},
            {"name": "BOCallSupplier", "description": "Call the supplier first: its delivery at the dock on the shipping day", "type": "ObjectScript",
                "expression": (c _ "Call()"), "parameters": ["callShipment", "shipDay"], "callAction": (act)},
            {"name": "BOBuyBackup", "description": "Buy a backup: order the missing units from the fastest supplier", "type": "ObjectScript",
                "expression": (c _ "Buy()"), "parameters": ["buySupplier", "partId", "units", "buyArrives", "buyCost"], "callAction": (act)}]},
        "validation": {"name": "BasketOddsShortageChecks", "rules": [
            {"name": "BOPossible", "description": "The delivery to call is still on the road in SCO; the supplier to buy from is in SCO", "type": "ObjectScript",
                "expression": (c _ "Possible()"), "parameters": ["callShipment", "buySupplier"]}]},
        "impact": {"name": "BasketOddsShortageImpacts", "rules": [
            {"name": "UnitsByShipDay", "description": "Units of the part SCO expects at the dock by the shipping day if every date holds", "type": "ObjectScript",
                "expression": (c _ "Units()"), "parameters": ["partId", "shipDay"]},
            {"name": "UnitsShort", "description": "Units the waiting store orders still miss on the shipping day if every date holds", "type": "ObjectScript",
                "expression": (c _ "Short()"), "parameters": ["partId", "shipDay", "units"]},
            {"name": "PurchaseCost", "description": "US$ of new purchases the option needs", "type": "ObjectScript",
                "expression": (c _ "Cost()"), "parameters": []},
            {"name": "Steps", "description": "What Sam has to do: 0 nothing, 1 a call or a purchase", "type": "ObjectScript",
                "expression": (c _ "Steps()"), "parameters": []}]},
        "recommendation": "BasketOdds.SCO.WhatIfRule",
        "transformationValidationRulesMapping": [
            {"transformationRuleName": "BOWait", "validationRuleNames": ["BOPossible"]},
            {"transformationRuleName": "BOCallSupplier", "validationRuleNames": ["BOPossible"]},
            {"transformationRuleName": "BOBuyBackup", "validationRuleNames": ["BOPossible"]}]
    }
}

/// Creates the template, or brings it in line with Template(), and schedules SCO's own clean-up of the snapshots of runs nobody resolved. Idempotent.
ClassMethod Install() As %Status
{
    set sc = $$$OK
    try {
        set api = "SC.Core.Analytics.SAM.API.TemplateApiImpl", t = ..Template()
        set have = $classmethod(api, "GetTemplateByName", ..#TEMPLATE, .code)
        if (code \ 100) = 2 {
            // Rules, components and template are stored apart: each rule first (created when new), then
            // each component with its rule names, then the template with its component names.
            set capi = "SC.Core.Analytics.SAM.API.TemplateComponentApiImpl", rapi = "SC.Core.Analytics.SAM.API.RuleApiImpl"
            for part = "transformation", "validation", "impact" {
                set comp = t.%Get(part), kind = $zconvert($extract(part), "U") _ $extract(part, 2, *), names = []
                set it = comp.rules.%GetIterator()
                while it.%GetNext(, .r) {
                    do names.%Push(r.name)
                    do $classmethod(rapi, "GetRuleByName", kind _ "Rule", r.name, .code)
                    set out = $select((code \ 100) = 2: $classmethod(rapi, "SyncRule", kind _ "Rule", r.name, r, .code), 1: $classmethod(rapi, "CreateRule", kind _ "Rule", r, .code))
                    if (code \ 100) '= 2 { $$$ThrowStatus($$$ERROR($$$GeneralError, "SCO refused rule " _ r.name _ " (" _ code _ "): " _ $select($isobject(out): out.%ToJSON(), 1: out))) }
                }
                set out = $classmethod(capi, "SyncTemplateComponent", kind, comp.name, {"name": (comp.name), "rules": (names)}, .code)
                if (code \ 100) '= 2 { $$$ThrowStatus($$$ERROR($$$GeneralError, "SCO refused the " _ part _ " " _ comp.name _ " (" _ code _ "): " _ $select($isobject(out): out.%ToJSON(), 1: out))) }
            }
            set put = {}.%FromJSON(t.%ToJSON())
            for part = "transformation", "validation", "impact" { do put.%Set(part, {"name": (t.%Get(part).name)}) }
            set out = $classmethod(api, "SyncTemplate", ..#TEMPLATE, put, .code)
            if (code \ 100) '= 2 { $$$ThrowStatus($$$ERROR($$$GeneralError, "SCO refused the template (" _ code _ "): " _ $select($isobject(out): out.%ToJSON(), 1: out))) }
        } else {
            set out = $classmethod(api, "CreateTemplate", t, .code)
            if (code \ 100) '= 2 { $$$ThrowStatus($$$ERROR($$$GeneralError, "SCO refused the template (" _ code _ "): " _ $select($isobject(out): out.%ToJSON(), 1: out))) }
        }
        $$$ThrowOnError(..ScheduleCleanup())
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// SCO's task that deletes old snapshots is not scheduled in the image: run it every night.
ClassMethod ScheduleCleanup() As %Status
{
    set name = "Basket Odds: SCO snapshot clean-up", id = ""
    &sql(SELECT ID INTO :id FROM %SYS.Task WHERE Name = :name)
    quit:id'="" $$$OK
    set t = ##class(%SYS.Task).%New()
    set t.Name = name, t.NameSpace = $namespace, t.TaskClass = "SC.Core.Tasks.DeleteOldSnapshots"
    set t.Description = "Deletes the Scenario Analysis snapshots of runs nobody resolved"
    set t.TimePeriod = 0, t.TimePeriodEvery = 1, t.DailyFrequency = 0, t.DailyStartTime = (3 * 3600) + (15 * 60)
    set t.RunAsUser = "SuperUser"
    quit t.%Save()
}

/// Starts SCO's run for a shortage and keeps its id on the shortage. Earlier runs of the same issue
/// (another data day, or a re-run) are resolved first with no option kept, so their snapshots go.
/// Returns the run id or "".
ClassMethod Start(s As BasketOdds.Data.Shortage) As %String
{
    set uid = s.uid, old = ""
    &sql(DECLARE olds CURSOR FOR SELECT DISTINCT whatIf INTO :old FROM BasketOdds_Data.Shortage WHERE uid = :uid AND whatIf IS NOT NULL)
    &sql(OPEN olds)
    for { &sql(FETCH olds) quit:SQLCODE  do ..Resolve(old, "") }
    &sql(CLOSE olds)
    set ctx = [], v = {"partId": (s.partId), "shipDay": ($zdate(s.shipDay, 3)), "units": (s.units),
        "callShipment": ($select(s.callShipment = "": "-", 1: s.callShipment)),
        "buySupplier": ($select(s.buySupplier = "": "-", 1: s.buySupplier)),
        "buyArrives": ($select(s.buyArrives = "": "-", 1: $zdate(s.buyArrives, 3))), "buyCost": (+s.buyCost)}
    set it = v.%GetIterator()
    while it.%GetNext(.k, .x) { do ctx.%Push({"parameterName": (k), "value": (x _ "")}) }
    set out = ##class(SC.Core.Analytics.SAM.API.ScenarioAnalysisApiImpl).RunScenarioAnalysis({"templateName": (..#TEMPLATE), "contexts": (ctx)}, .code)
    if ((code \ 100) '= 2) || '$isobject(out) || (out.uid = "") {
        $$$LOGWARNING("SCO did not start the scenario analysis of " _ uid _ " (" _ $get(code) _ ")")
        quit ""
    }
    set s.whatIf = out.uid
    do s.%Save()
    quit out.uid
}

/// The run of the newest shortage of an issue as the app shows it, or "" when there is none:
/// {run, status, shipDay, unitsMissing, recommended, options: {name: {atDock, stillShort, newPurchase, steps, snapshot}}} (an option SCO found
/// impossible is left out of SCO's report, so it is missing here too).
ClassMethod Result(issueUid As %String) As %DynamicObject
{
    set s = ##class(BasketOdds.Engine.Shortage).Open(issueUid)
    quit:'$isobject(s)||(s.whatIf="") ""
    set run = ##class(SC.Core.Analytics.SAM.API.ScenarioAnalysisApiImpl).GetScenarioAnalysisById(s.whatIf, .code)
    quit:'$isobject(run) ""
    set names = ..Options(), out = {"run": (s.whatIf), "status": (run.status), "shipDay": ($zdate(s.shipDay, 3)), "unitsMissing": (s.units), "recommended": "", "options": {}}
    set it = $select($isobject(run.report): run.report.%GetIterator(), 1: [].%GetIterator())
    while it.%GetNext(, .r) {
        set name = names.%Get($piece(r.transformationRuleName, " ")), o = {"snapshot": (r.snapshotId)}
        continue:name=""
        set j = r.impactResultItems.%GetIterator()
        while j.%GetNext(, .i) {
            set key = $case(i.impactName, "UnitsByShipDay": "atDock", "UnitsShort": "stillShort", "PurchaseCost": "newPurchase", "Steps": "steps", : "")
            do:key'="" o.%Set(key, +i.impactResult, "number")
        }
        do out.options.%Set(name, o)
        set:(run.recommendation'="")&&(run.recommendation=r.snapshotId) out.recommended = name
    }
    quit out
}

/// Waits up to the given seconds for SCO to finish the run of an issue. Returns the result or "".
ClassMethod Await(issueUid As %String, seconds As %Integer = 60) As %DynamicObject
{
    for i = 1:1:seconds * 2 {
        set r = ..Result(issueUid)
        quit:'$isobject(r)
        quit:(r.status'="")&&("|Created|Queued|In Progress|"'[("|" _ r.status _ "|"))
        hang 0.5
    }
    quit $get(r)
}

/// Resolves a run with the snapshot of the option Sam chose ("" keeps none). SCO then deletes the
/// snapshots of the other options and calls the call action. Errors are logged, not thrown: the
/// choice itself is already done and recorded.
ClassMethod Resolve(run As %String, snapshot As %String) As %Status
{
    quit:run="" $$$OK
    set body = {"scenarioanalysisId": (run)}
    set:snapshot'="" body.snapshotId = snapshot
    set out = ##class(SC.Core.Analytics.SAM.API.ScenarioAnalysisApiImpl).ResolveScenarioAnalysis(body, .code)
    if (code \ 100) '= 2 {
        set msg = "SCO did not resolve scenario analysis " _ run _ " (" _ code _ "): " _ $select($isobject(out): out.%ToJSON(), 1: $get(out))
        $$$LOGWARNING(msg)
        quit $$$ERROR($$$GeneralError, msg)
    }
    quit $$$OK
}

/// After Sam chose an option of a shortage issue: resolve its run with that option's snapshot.
ClassMethod Chosen(issueUid As %String, optionName As %String) As %Status
{
    // Inside a caller's transaction (the build checks) SCO's run is left alone: dropping snapshots is not undone by a rollback.
    quit:$tlevel $$$OK
    set r = ..Result(issueUid)
    quit:'$isobject(r) $$$OK
    set o = r.options.%Get(optionName)
    quit ..Resolve(r.run, $select($isobject(o): o.snapshot, 1: ""))
}

// ---- Rules: SCO calls them with the template's parameters, then the run context and the snapshot.

/// Transformation of "Do nothing": the snapshot stays as it is.
ClassMethod Wait(samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Status
{
    do snapshot.AddContext("", "", "mode", "wait")
    quit $$$OK
}

/// Transformation of "Call the supplier first": the delivery's ETA becomes the shipping day, if it was later.
ClassMethod Call(callShipment As %String, shipDay As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Status
{
    do snapshot.AddContext("", "", "mode", "call")
    quit:callShipment="-" $$$OK
    do snapshot.Query("UPDATE SC_Data.SupplyShipment SET estimatedTimeOfArrival = ? WHERE uid = ? AND estimatedTimeOfArrival > ?",
        [].%Push(shipDay _ " 07:30:00").%Push(callShipment).%Push(shipDay _ " 07:30:00"))
    quit $$$OK
}

/// Transformation of "Buy a backup": a purchase order of the missing units, asked for the day the
/// fastest supplier delivers in 9 orders of 10.
ClassMethod Buy(buySupplier As %String, partId As %String, units As %String, buyArrives As %String, buyCost As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Status
{
    do snapshot.AddContext("", "", "mode", "buy")
    quit:buySupplier="-" $$$OK
    set po = ..#PREFIX _ $system.Util.CreateGUID()
    do snapshot.Query("INSERT INTO SC_Data.PurchaseOrder (uid, supplierId, orderStatus, requestedDeliveryDate) VALUES (?, ?, ?, ?)",
        [].%Push(po).%Push(buySupplier).%Push("OPEN").%Push(buyArrives _ " 07:30:00"))
    do snapshot.Query("INSERT INTO SC_Data.PurchaseOrderLine (uid, purchaseOrderId, lineNumber, productId, quantity, value) VALUES (?, ?, ?, ?, ?, ?)",
        [].%Push(po _ "-1").%Push(po).%Push(1).%Push(partId).%Push(+units).%Push(+buyCost))
    quit $$$OK
}

/// Validation: there must be something to call about, or someone to buy from, in the snapshot.
ClassMethod Possible(callShipment As %String, buySupplier As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Boolean
{
    set mode = snapshot.GetContextByName("mode")
    if mode = "call" {
        quit:callShipment="-" 0
        quit ..One(snapshot, "SELECT COUNT(*) FROM SC_Data.SupplyShipment WHERE uid = ? AND status = ?", [].%Push(callShipment).%Push("SHIPPED")) > 0
    }
    if mode = "buy" {
        quit:buySupplier="-" 0
        quit ..One(snapshot, "SELECT COUNT(*) FROM SC_Data.Supplier WHERE uid = ?", [].%Push(buySupplier)) > 0
    }
    quit 1
}

/// Impact: units of the part on trucks whose ETA is by the shipping day, plus the backup purchase
/// when it is asked for by then. Two plain queries: joins on tables changed in a snapshot are avoided.
ClassMethod Units(partId As %String, shipDay As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Numeric
{
    set by = shipDay _ " 23:59:59", n = 0
    set rs = snapshot.Query("SELECT uid FROM SC_Data.SupplyShipment WHERE status = ? AND estimatedTimeOfArrival <= ?", [].%Push("SHIPPED").%Push(by))
    while rs.%Next() { set due(rs.%GetData(1)) = "" }
    set rs = snapshot.Query("SELECT supplyShipmentId, quantityShipped FROM SC_Data.SupplyShipmentLine WHERE productId = ?", [].%Push(partId))
    while rs.%Next() { set:$data(due(rs.%GetData(1))) n = n + rs.%GetData(2) }
    set rs = snapshot.Query("SELECT uid FROM SC_Data.PurchaseOrder WHERE uid LIKE ? AND requestedDeliveryDate <= ?", [].%Push(..#PREFIX _ "%").%Push(by))
    while rs.%Next() { set po(rs.%GetData(1)) = "" }
    set rs = snapshot.Query("SELECT purchaseOrderId, quantity FROM SC_Data.PurchaseOrderLine WHERE uid LIKE ? AND productId = ?", [].%Push(..#PREFIX _ "%").%Push(partId))
    while rs.%Next() { set:$data(po(rs.%GetData(1))) n = n + rs.%GetData(2) }
    quit n
}

/// Impact: units the waiting orders still miss on the shipping day.
ClassMethod Short(partId As %String, shipDay As %String, units As %String, samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Numeric
{
    set have = ..Units(partId, shipDay, samRunContext, snapshot)
    quit $select(have >= units: 0, 1: units - have)
}

/// Impact: value of the purchases the option adds.
ClassMethod Cost(samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Numeric
{
    set n = 0, rs = snapshot.Query("SELECT value FROM SC_Data.PurchaseOrderLine WHERE uid LIKE ?", [].%Push(..#PREFIX _ "%"))
    while rs.%Next() { set n = n + rs.%GetData(1) }
    quit n
}

/// Impact: 0 when Sam does nothing, 1 for a call or a purchase; with the same units short and cost,
/// the option with less to do is recommended.
ClassMethod Steps(samRunContext As %DynamicObject, snapshot As SC.Core.Analytics.SAM.Data.Internal.Snapshot) As %Numeric
{
    quit $select(snapshot.GetContextByName("mode") = "wait": 0, 1: 1)
}

ClassMethod One(snapshot, sql As %String, params As %DynamicArray) As %String [ Private ]
{
    set rs = snapshot.Query(sql, params)
    quit $select(rs.%Next(): rs.%GetData(1), 1: "")
}

}
