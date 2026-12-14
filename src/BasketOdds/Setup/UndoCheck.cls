/// Check of undo, inside a transaction that is rolled back:
///   1. a rejected suggestion shows as rejected in the list; undone, it is
///      withdrawn, the list shows it open again and the audit has both rows;
///   2. an approved purchase undone is cancelled, its SCO issue is closed as no
///      longer valid, and the buy plan suggests the units again;
///   3. a humidity check undone is cancelled and its SCO issue opens again;
///   4. a cancellation that fails half way changes nothing and leaves no transaction open;
///   5. negative tests: undo twice, undo without a note, undo of a missing
///      action and undo of a purchase SCO already ordered are refused.
Class BasketOdds.Setup.UndoCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK, errors = ""
    tstart
    try {
        set runId = ##class(BasketOdds.Engine.Odds).LatestRun()
        &sql(SELECT TOP 1 orderLineRef INTO :line FROM BasketOdds_Data.BuyCut WHERE oddsRun = :runId ORDER BY value DESC)
        if SQLCODE '= 0 $$$ThrowStatus($$$ERROR($$$GeneralError, "Undo check: no reduction suggested"))
        set buys = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 2 partId, lineNo FROM BasketOdds_Data.BuyLine WHERE oddsRun = ? AND supplierId IS NOT NULL ORDER BY orderBy, partId, lineNo", runId)
        do buys.%Next()
        set part = buys.partId, buyRef = buys.partId _ "|" _ buys.lineNo
        do buys.%Next()
        set buyRef2 = buys.partId _ "|" _ buys.lineNo

        // 1. Reject, then undo.
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("reduce", line, "reject", "check: not now", .rejected))
        set ruid = rejected.uid
        set:..ListedRejected(line)'=ruid errors = errors _ $listbuild("rejection not shown in the list: " _ ..ListedRejected(line))
        do ##class(BasketOdds.Engine.Actions).Undo(ruid, "check: reconsidered")
        &sql(SELECT status INTO :status FROM BasketOdds_Data.Action WHERE uid = :ruid)
        set:status'="withdrawn" errors = errors _ $listbuild("rejection undone as " _ status)
        set:..ListedRejected(line)'="" errors = errors _ $listbuild("still shown as rejected after undo")
        &sql(SELECT COUNT(*) INTO :n FROM BasketOdds_Data.ActionEvent WHERE actionUid = :ruid)
        &sql(SELECT note INTO :note FROM BasketOdds_Data.ActionEvent WHERE actionUid = :ruid AND toStatus = 'withdrawn')
        set:(n'=2)||($extract(note, 1, 19)'="Rejection withdrawn") errors = errors _ $listbuild("audit after undo: " _ n _ " rows, " _ note)

        // 2. Approve a purchase, then undo.
        set path = ##class(BasketOdds.Humidity.Model).PythonPath()
        set asOf = ##class(BasketOdds.Config).AsOf(), horizon = ##class(BasketOdds.Config).Horizon()
        set before = ##class(BasketOdds.Setup.ActionsCheck).Suggested(path, asOf, horizon, part)
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("buy", buyRef, "approve", "check", .approved))
        set auid = approved.uid
        do ##class(BasketOdds.Engine.Actions).Undo(auid, "check: supplier called back")
        &sql(SELECT a.status, i.status, i.resolutionType INTO :astatus, :istatus, :resolution
             FROM BasketOdds_Data.Action a LEFT JOIN SC_Data.Issue i ON i.uid = a.issueUid WHERE a.uid = :auid)
        set:(astatus'="cancelled")||(istatus'="closed") errors = errors _ $listbuild("approval undone as " _ astatus _ ", SCO issue " _ istatus)
        set:resolution'="noLongerValid" errors = errors _ $listbuild("SCO issue resolution " _ resolution)
        set after = ##class(BasketOdds.Setup.ActionsCheck).Suggested(path, asOf, horizon, part)
        set:after'=before errors = errors _ $listbuild(part _ " suggested " _ before _ " before, " _ after _ " after the undo")

        // A cancellation whose SCO issue cannot be closed leaves nothing half done: the action stays
        // approved, and no transaction is left open.
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("reduce", line, "approve", "check: half way", .half))
        set half.issueUid = "BO-NONE-00000", sc = half.%Save()
        $$$ThrowOnError(sc)
        set level = $tlevel, huid = half.uid, stopped = 0
        try {
            do ##class(BasketOdds.Engine.Actions).Cancel(huid, "check: the issue is missing")
        } catch e {
            set stopped = 1
        }
        set hstatus = ""
        &sql(SELECT status INTO :hstatus FROM BasketOdds_Data.Action WHERE uid = :huid)
        set:'stopped||(hstatus'="approved")||($tlevel'=level) errors = errors _ $listbuild("a cancellation that failed half way: stopped " _ stopped _ ", the action is " _ hstatus _ ", " _ ($tlevel - level) _ " transactions left open")

        // 3. Refused.
        set refused = 0
        set ordered = ""
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("buy", buyRef2, "approve", "check", .ordered))
        set ordered.poLineRef = "check-line"
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Move(ordered, "ordered", "check", "BasketOdds"))
        set cases = [[(ruid), "again", 409], [(auid), "", 400], ["BO-NONE-00000", "x", 404], [(ordered.uid), "x", 409, "purchase order line"]]
        for i = 0:1:cases.%Size() - 1 {
            set c = cases.%Get(i)
            try {
                do ##class(BasketOdds.Engine.Actions).Undo(c.%Get(0), c.%Get(1))
                set errors = errors _ $listbuild("undo case " _ (i + 1) _ " was accepted")
            } catch e {
                if e.%IsA("BasketOdds.API.Error") && (e.HttpStatus = c.%Get(2)) && ((c.%Get(3) = "") || (e.Name [ c.%Get(3))) {
                    set refused = refused + 1
                } else {
                    set errors = errors _ $listbuild("undo case " _ (i + 1) _ ": " _ e.DisplayString())
                }
            }
        }
        // A humidity check ticked by mistake: undone, the spell's SCO issue opens again.
        set hs = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 1 s.uid FROM BasketOdds_Data.HumiditySpell s JOIN SC_Data.Issue i ON i.uid = s.uid WHERE i.status <> 'closed' ORDER BY s.uid")
        set hcase = "no open humidity issue"
        if hs.%Next() {
            set huid = hs.uid
            $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("humidity", huid, "approve", "check: dry", .hum))
            set st = ##class(%SQL.Statement).%ExecDirect(, "SELECT status FROM SC_Data.Issue WHERE uid = ?", huid)
            do st.%Next()
            set:st.status'="closed" errors = errors _ $listbuild("humidity check left issue " _ st.status)
            do ##class(BasketOdds.Engine.Actions).Undo(hum.uid, "check: ticked by mistake")
            set st = ##class(%SQL.Statement).%ExecDirect(, "SELECT status FROM SC_Data.Issue WHERE uid = ?", huid)
            do st.%Next()
            set hum2 = ##class(BasketOdds.Data.Action).UidIndexOpen(hum.uid)
            set:(st.status'="open")||(hum2.status'="cancelled") errors = errors _ $listbuild("humidity undo left issue " _ st.status _ ", action " _ hum2.status)
            set hcase = "humidity check undone with " _ huid _ " open again"
        } else {
            set errors = errors _ $listbuild(hcase)
        }
        // Lots marked moved, then a new weather run that no longer sees the spell (its lots left
        // the zone) deletes it: undoing the move must still put the lots back in their zone.
        set ms = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 1 uid, zoneCode FROM BasketOdds_Data.HumiditySpell WHERE riskLevel = 'Critical' AND zoneCode <> 'CORE' AND action %STARTSWITH 'Move ' ORDER BY uid")
        set mcase = "no humid spell with lots to move"
        if ms.%Next() {
            set muid = ms.uid, mzone = ms.zoneCode
            &sql(SELECT COUNT(*) INTO :mBefore FROM BasketOdds_Data.LotSlot WHERE zoneCode = :mzone)
            $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("humidity", muid, "approve", "check: moved", .mv))
            &sql(SELECT COUNT(*) INTO :mMoved FROM BasketOdds_Data.LotSlot WHERE zoneCode = :mzone)
            $$$ThrowOnError(##class(BasketOdds.Data.HumiditySpell).UidIndexDelete(muid))
            do ##class(BasketOdds.Engine.Actions).Undo(mv.uid, "check: moved by mistake")
            &sql(SELECT COUNT(*) INTO :mAfter FROM BasketOdds_Data.LotSlot WHERE zoneCode = :mzone)
            set:(mMoved>=mBefore)||(mAfter'=mBefore) errors = errors _ $listbuild("move undo after the spell was gone: " _ mzone _ " lots " _ mBefore _ ", moved " _ mMoved _ ", after undo " _ mAfter)
            set mcase = (mBefore - mMoved) _ " lots moved out of " _ mzone _ " and back after the spell was gone"
        }
        &sql(SELECT COUNT(*) INTO :kept FROM BasketOdds_Data.Action WHERE uid IN (:ruid, :auid))
        set:kept'=2 errors = errors _ $listbuild("undone actions deleted: " _ kept _ " of 2 left")

        write "Undo check: rejection withdrawn (", ruid, "), approval cancelled with SCO issue closed (", auid,
            "), ", part, " suggested ", before, " again; ", hcase, "; ", mcase, "; ", refused, " of ", cases.%Size(), " bad undos refused", !
    } catch ex {
        set sc = ex.AsStatus()
        set:ex.%IsA("BasketOdds.API.Error") sc = $$$ERROR($$$GeneralError, ex.HttpStatus _ " " _ ex.Name)
    }
    trollback 1  // only our level: an IPM install runs inside its own transaction
    if $$$ISOK(sc) && (errors '= "") {
        set sc = $$$ERROR($$$GeneralError, "Undo differs: " _ $listtostring(errors, "; "))
    }
    quit sc
}

/// What GET /actions shows as the standing rejection of a reduction.
ClassMethod ListedRejected(line As %String) As %String
{
    set list = ##class(BasketOdds.API.Actions).List().suggestions.reduce
    for i = 0:1:list.%Size() - 1 {
        quit:list.%Get(i).ref=line
    }
    quit $select(list.%Get(i).ref = line: list.%Get(i).rejected, 1: "missing")
}

}
