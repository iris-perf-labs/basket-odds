/// Check of the field-level audit trail, inside a transaction that is rolled back:
///   1. an adjusted purchase approved by the app leaves one row per field it
///      was created with, and the SCO issue uid set afterwards as an update;
///   2. a change made straight through SQL is recorded too, with the user;
///   3. across the whole table, every status change in the action audit has
///      the same change in the field audit (two writers, one story);
///   4. audit rows can be neither changed nor deleted, and a reader cannot
///      write them through SQL (only the REST API, by its application role).
Class BasketOdds.Setup.AuditCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK, errors = ""
    tstart
    try {
        set runId = ##class(BasketOdds.Engine.Odds).LatestRun()
        &sql(SELECT TOP 1 partId, lineNo, units INTO :part, :line, :units FROM BasketOdds_Data.BuyLine
             WHERE oddsRun = :runId AND supplierId IS NOT NULL AND units > 1 ORDER BY orderBy, partId, lineNo)
        if SQLCODE '= 0 $$$ThrowStatus($$$ERROR($$$GeneralError, "Audit check: no purchase suggested"))
        set half = units \ 2

        // 1. Created by the app.
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("buy", part _ "|" _ line, "approve", "audit check", .action, {"units": (half)}))
        set uid = action.uid
        set want = $listbuild("status||approved|INSERT", "units||" _ half _ "|INSERT", "origin||adjusted|INSERT", "issueUid||" _ uid _ "|UPDATE")
        for i = 1:1:$listlength(want) {
            set w = $list(want, i), f = $piece(w, "|"), old = $piece(w, "|", 2), new = $piece(w, "|", 3), op = $piece(w, "|", 4)
            // An empty host variable is NULL in SQL: compare the empty old value apart.
            if old = "" {
                &sql(SELECT COUNT(*) INTO :n FROM BasketOdds_Data.FieldChange WHERE recordUid = :uid AND field = :f AND oldValue IS NULL AND newValue = :new AND operation = :op)
            } else {
                &sql(SELECT COUNT(*) INTO :n FROM BasketOdds_Data.FieldChange WHERE recordUid = :uid AND field = :f AND oldValue = :old AND newValue = :new AND operation = :op)
            }
            set:n'=1 errors = errors _ $listbuild(f _ " " _ op _ " " _ old _ " -> " _ new _ ": " _ n _ " rows")
        }

        // 2. Changed through SQL.
        set me = $username
        &sql(UPDATE BasketOdds_Data.Action SET note = 'changed through SQL' WHERE uid = :uid)
        &sql(SELECT COUNT(*) INTO :n FROM BasketOdds_Data.FieldChange WHERE recordUid = :uid AND field = 'note' AND oldValue = 'audit check' AND newValue = 'changed through SQL' AND operation = 'UPDATE' AND byUser = :me)
        set:n'=1 errors = errors _ $listbuild("SQL change of note: " _ n _ " rows")

        // 3. Status changes: action audit against field audit, whole table.
        &sql(SELECT COUNT(*) INTO :events FROM BasketOdds_Data.ActionEvent e WHERE e.fromStatus IS NOT NULL)
        &sql(SELECT COUNT(*) INTO :fields FROM BasketOdds_Data.FieldChange WHERE record = 'Action' AND field = 'status' AND operation = 'UPDATE')
        set:events'=fields errors = errors _ $listbuild("status changes: " _ events _ " in the action audit, " _ fields _ " in the field audit")
        &sql(SELECT COUNT(*) INTO :missing FROM BasketOdds_Data.ActionEvent e WHERE e.fromStatus IS NOT NULL AND NOT EXISTS (
             SELECT 1 FROM BasketOdds_Data.FieldChange f WHERE f.recordUid = e.actionUid AND f.field = 'status' AND f.oldValue = e.fromStatus AND f.newValue = e.toStatus))
        set:missing errors = errors _ $listbuild(missing _ " status changes without a field audit row")

        // 4. Locked.
        &sql(UPDATE BasketOdds_Data.FieldChange SET newValue = 'forged' WHERE recordUid = :uid)
        set:SQLCODE=0 errors = errors _ $listbuild("a field audit row was changed")
        &sql(DELETE FROM BasketOdds_Data.FieldChange WHERE recordUid = :uid)
        set:SQLCODE=0 errors = errors _ $listbuild("a field audit row was deleted")
        &sql(DELETE FROM BasketOdds_Data.ActionEvent WHERE actionUid = :uid)
        set:SQLCODE=0 errors = errors _ $listbuild("an action audit row was deleted")
        set readers = "BasketOddsViewer"
        if ..RoleExists(readers) {
            for table = "BasketOdds_Data.FieldChange", "BasketOdds_Data.ActionEvent", "BasketOdds_Data.Action" {
                for priv = "i", "u", "d" {
                    set:..Can(readers, table, priv) errors = errors _ $listbuild(readers _ " can " _ priv _ " " _ table)
                }
                set:'..Can(readers, table, "s") errors = errors _ $listbuild(readers _ " cannot select " _ table)
            }
        }
        // The API writes and closes SCO issues for the signed-in planner, so the
        // web app must grant both roles; an undo as a planner answered 500 without them.
        set roles = ..AppRoles("/api/basketodds/v1")
        set:roles'[":BasketOddsWriter" errors = errors _ $listbuild("the REST app does not grant BasketOddsWriter")
        set:..RoleExists("SC_SC_Dictionary_All")&&(roles'[":SC_SC_Dictionary_All") errors = errors _ $listbuild("the REST app does not grant the SCO data role")
        write "Audit check: ", uid, " created with one row per field, SQL change recorded, ", events,
            " status changes match the field audit, rows locked, readers cannot write", !
    } catch ex {
        set sc = ex.AsStatus()
        set:ex.%IsA("BasketOdds.API.Error") sc = $$$ERROR($$$GeneralError, ex.HttpStatus _ " " _ ex.Name)
    }
    trollback 1  // only our level: an IPM install runs inside its own transaction
    if $$$ISOK(sc) && (errors '= "") {
        set sc = $$$ERROR($$$GeneralError, "Audit differs: " _ $listtostring(errors, "; "))
    }
    quit sc
}

ClassMethod AppRoles(app As %String) As %String
{
    new $namespace
    set $namespace = "%SYS"
    quit:'##class(Security.Applications).Get(app, .props) ""
    quit $get(props("MatchRoles"))
}

ClassMethod RoleExists(role As %String) As %Boolean
{
    new $namespace
    set $namespace = "%SYS"
    quit ##class(Security.Roles).Exists(role)
}

/// SQL privilege of a user or role on a table in SC (s, i, u, d).
ClassMethod Can(who As %String, table As %String, priv As %String) As %Boolean
{
    quit ''$SYSTEM.SQL.Security.CheckPrivilege(who, 1, table, priv, "SC")
}

}
