/// Check of SCO's scenario analysis of the shortages (BasketOdds.SCO.WhatIf):
///   1. the template is in SCO with its 3 options, 1 validation and 4 impacts, and SCO's snapshot clean-up is scheduled;
///   2. every open shortage issue has a run, SCO finishes it, and its numbers agree with each other:
///      doing nothing has no cost and nothing for Sam to do, the call never brings fewer units, the
///      backup costs what the shortage says, units short = units missing - units at the dock;
///   3. "do nothing" counts the same units as a direct count on SCO's real tables, so the snapshot is SCO's data;
///   4. nothing the options did in their snapshots reached the real tables;
///   5. negative test: a run with a wrong count is caught.
Class BasketOdds.Setup.WhatIfCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK, errors = ""
    try {
        set t = ##class(SC.Core.Analytics.SAM.API.TemplateApiImpl).GetTemplateByName(##class(BasketOdds.SCO.WhatIf).#TEMPLATE, .code)
        if (code \ 100) '= 2 {
            set errors = errors _ $listbuild("template not in SCO (" _ code _ ")")
        } else {
            set want = ##class(BasketOdds.SCO.WhatIf).Template()
            for part = "transformation", "validation", "impact" {
                set have = $select($isobject(t.%Get(part)) && $isobject(t.%Get(part).rules): t.%Get(part).rules.%Size(), 1: 0)
                set:have'=want.%Get(part).rules.%Size() errors = errors _ $listbuild(part _ ": " _ have _ " rules in SCO, " _ want.%Get(part).rules.%Size() _ " in the template")
            }
        }
        set id = "", name = "Basket Odds: SCO snapshot clean-up"
        &sql(SELECT ID INTO :id FROM %SYS.Task WHERE Name = :name)
        set:id="" errors = errors _ $listbuild("SCO snapshot clean-up not scheduled")
        set runs = 0, opts = 0
        set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid FROM SC_Data.Issue WHERE triggerObjectId = 'BasketOdds.Engine.Shortage' AND status <> 'closed' ORDER BY uid")
        while rs.%Next() {
            set uid = rs.uid, s = ##class(BasketOdds.Engine.Shortage).Open(uid)
            if '$isobject(s) || (s.whatIf = "") { set errors = errors _ $listbuild(uid _ ": no scenario analysis run")  continue }
            set w = ##class(BasketOdds.SCO.WhatIf).Await(uid, 180)
            if '$isobject(w) || ((w.status '= "Complete") && (w.status '= "Resolved")) { set errors = errors _ $listbuild(uid _ ": run " _ s.whatIf _ " is " _ $select($isobject(w): w.status, 1: "missing"))  continue }
            set runs = runs + 1, opts = opts + w.options.%Size()
            set errors = errors _ ..Verify(w, s, ..RealUnits(s.partId, s.shipDay))
        }
        if 'runs && (errors = "") {
            // No open shortage on this data day: nothing to compare, but the template must still run.
            set errors = errors _ $listbuild("no open shortage issue to check")
        }
        &sql(SELECT COUNT(*) INTO :leak FROM SC_Data.PurchaseOrder WHERE uid %STARTSWITH 'BO-WHATIF-')
        set:leak errors = errors _ $listbuild(leak _ " snapshot purchase orders reached the real table")
        // Negative test: the first run with one unit more at the dock than SCO's own count.
        set caught = 0
        if runs {
            set rs = ##class(BasketOdds.API.SQL).Run("SELECT TOP 1 uid FROM SC_Data.Issue WHERE triggerObjectId = 'BasketOdds.Engine.Shortage' AND status <> 'closed' ORDER BY uid")
            if rs.%Next() {
                set s = ##class(BasketOdds.Engine.Shortage).Open(rs.uid), w = ##class(BasketOdds.SCO.WhatIf).Result(rs.uid)
                set bad = {}.%FromJSON(w.%ToJSON()), x = bad.options.%Get("Do nothing")
                set:$isobject(x) x.atDock = x.atDock + 1
                set caught = (..Verify(bad, s, ..RealUnits(s.partId, s.shipDay)) '= "")
                set:'caught errors = errors _ $listbuild("negative test: a wrong count was not caught")
            }
        }
        if errors '= "" { $$$ThrowStatus($$$ERROR($$$GeneralError, "What-if check: " _ $listtostring(errors, "; "))) }
        write "What-if check: SCO scenario analysis template in SCO, ", runs, " shortage run(s), ", opts, " option(s) measured on snapshots, do nothing equals the real tables, nothing leaked; negative test caught ", caught, !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Errors of one run, as a list ("" when it holds).
ClassMethod Verify(w As %DynamicObject, s As BasketOdds.Data.Shortage, real As %Integer) As %List
{
    set e = "", uid = s.uid, wait = w.options.%Get("Do nothing")
    if '$isobject(wait) quit $listbuild(uid _ ": no 'Do nothing' option")
    set:wait.atDock'=real e = e _ $listbuild(uid _ ": do nothing counts " _ wait.atDock _ " units, SCO's tables " _ real)
    set:(wait.newPurchase'=0)||(wait.steps'=0) e = e _ $listbuild(uid _ ": doing nothing costs " _ wait.newPurchase _ " and needs " _ wait.steps _ " steps")
    set it = w.options.%GetIterator()
    while it.%GetNext(.name, .o) {
        set short = $select(o.atDock >= w.unitsMissing: 0, 1: w.unitsMissing - o.atDock)
        set:o.stillShort'=short e = e _ $listbuild(uid _ ", " _ name _ ": " _ o.stillShort _ " short, " _ w.unitsMissing _ " - " _ o.atDock _ " gives " _ short)
    }
    set call = w.options.%Get("Call the supplier first")
    if $isobject(call) {
        set:call.atDock<wait.atDock e = e _ $listbuild(uid _ ": the call brings fewer units than doing nothing")
        set:call.newPurchase'=0 e = e _ $listbuild(uid _ ": the call costs " _ call.newPurchase)
        set:s.callShipment="" e = e _ $listbuild(uid _ ": a call with no delivery to call about")
    }
    set buy = w.options.%Get("Buy a backup")
    if $isobject(buy) {
        set:$fnumber(buy.newPurchase, "", 2)'=$fnumber(s.buyCost, "", 2) e = e _ $listbuild(uid _ ": the backup costs " _ buy.newPurchase _ " in SCO, " _ s.buyCost _ " in the shortage")
        set:buy.atDock<wait.atDock e = e _ $listbuild(uid _ ": the backup brings fewer units than doing nothing")
    }
    quit e
}

/// Units of the part on trucks whose ETA is by the shipping day, counted on SCO's real tables.
ClassMethod RealUnits(part As %String, shipDay As %Date) As %Integer
{
    set by = $zdate(shipDay, 3) _ " 23:59:59", n = 0
    &sql(SELECT SUM(l.quantityShipped) INTO :n FROM SC_Data.SupplyShipmentLine l JOIN SC_Data.SupplyShipment s ON s.uid = l.supplyShipmentId
         WHERE l.productId = :part AND s.status = 'SHIPPED' AND s.estimatedTimeOfArrival <= :by)
    quit +n
}

}
