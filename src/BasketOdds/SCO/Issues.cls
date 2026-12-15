/// Writes issues through the SCO Data API (SC.Core.API.Data.IssueApiImpl),
/// the same path the SCO UI and REST clients use, never straight into the table.
Class BasketOdds.SCO.Issues
{

/// Creates the issue, or updates it if one with the same uid exists.
/// An issue someone already closed stays closed: a re-run refreshes its
/// text but does not reopen it. One that a run closed by itself (noLongerValid)
/// opens again when the problem is back. When the numbers of an open issue that names
/// an analysis process change, SCO is asked to analyse it again (SCO only
/// analyses new issues by itself).
ClassMethod Upsert(issue As %DynamicObject) As %Status
{
    set sc = $$$OK
    // The API answers through %response, so it needs one inside IRIS too.
    new %response
    try {
        set api = "SC.Core.API.Data.IssueApiImpl"
        set %response = ##class(%CSP.Response).%New()
        set current = ..Lookup(issue.uid, .code)
        set changed = 0
        if $get(code) = 200 {
            set changed = (current.description '= issue.description) || (current.issueData '= issue.issueData)
            set now = current.status
            if (now = "closed") && (current.resolutionType = "noLongerValid") {
                $$$ThrowOnError(..Reopen(issue.uid, "measured again"))
                set now = "open", changed = 1
            }
            if (now '= "") && (now '= "open") {
                // Closed stays closed. One that waits for the planner's choice keeps SCO's own status.
                do issue.%Remove("status")
            }
            set %response = ##class(%CSP.Response).%New()
            set reply = $classmethod(api, "UpdateIssue", issue.uid, issue)
        } elseif $get(code) = 404 {
            set %response = ##class(%CSP.Response).%New()
            set reply = $classmethod(api, "CreateIssue", issue)
        } else {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Issue " _ issue.uid _ " lookup answered " _ $get(code)))
        }
        set status = +%response.Status
        if (status < 200) || (status >= 300) {
            set detail = $select($isobject($get(reply)): reply.%ToJSON(), 1: "")
            set sc = $$$ERROR($$$GeneralError, "Issue " _ issue.uid _ " not saved: " _ %response.Status _ " " _ detail)
        } elseif changed && (now '= "closed") && (issue.processName '= "") {
            // New numbers, new options: SCO ends the analysis that was waiting and starts another.
            set sc = ..Analyse(issue.uid, issue.processName, 1)
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Reads what the app needs of an issue, with the code the Data API would give: 200 or 404.
/// Straight from SCO's table: the API's own lookup also asks for the state of the running analysis,
/// and while SCO moves that along it can refuse the whole answer. Writing stays with the API.
ClassMethod Lookup(uid As %String, Output code)
{
    set code = 404, rs = ##class(BasketOdds.API.SQL).Run("SELECT status, resolutionType, description, issueData FROM SC_Data.Issue WHERE uid = ?", uid)
    quit:'rs.%Next() ""
    set code = 200
    quit {"status": (rs.status), "resolutionType": (rs.resolutionType), "description": (rs.description), "issueData": (rs.issueData)}
}

/// Closes the issue SCO's KPI opened for a late delivery (Setup/KPIs.cls, LateDeliveries), when
/// Sam logs the call or receives it. The note starts with the action uid, so its undo finds it.
/// No issue (on time, or SCO has not raised it yet): nothing to do.
ClassMethod CloseLate(shipment As %String, actionUid As %String, note As %String, user As %String) As %Status
{
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid FROM SC_Data.Issue WHERE triggerType = 'KPI' AND triggerObjectId = ? AND impactedObjectId = ? AND status <> 'closed'",
        ##class(BasketOdds.Setup.KPIs).#LATEKPI, shipment)
    set sc = $$$OK
    while rs.%Next() && $$$ISOK(sc) { set sc = ..Close(rs.uid, actionUid _ ": " _ note, user) }
    quit sc
}

/// Opens again the late-delivery issues an action closed (its undo).
ClassMethod ReopenLate(actionUid As %String, note As %String) As %Status
{
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid FROM SC_Data.Issue WHERE triggerType = 'KPI' AND triggerObjectId = ? AND status = 'closed' AND resolutionNote %STARTSWITH ?",
        ##class(BasketOdds.Setup.KPIs).#LATEKPI, actionUid _ ":")
    set sc = $$$OK
    while rs.%Next() && $$$ISOK(sc) { set sc = ..Reopen(rs.uid, note) }
    quit sc
}

/// Starts a new SCO analysis of an issue with the named process, through the
/// same call as POST /api/SC/scbi/v1/runissueanalysis/{uid} {processName}.
/// SCO refuses closed issues. With ifIdle, an analysis still running is left
/// alone instead of being an error.
ClassMethod Analyse(uid As %String, processName As %String, ifIdle As %Boolean = 0) As %Status
{
    set sc = $$$OK
    new %response
    try {
        set %response = ##class(%CSP.Response).%New()
        set reply = $classmethod("SC.Core.API.KPI.IssueApiImpl", "RunIssueAnalysis", uid, {"processName": (processName)}, .code)
        set code = +$get(code, +%response.Status)
        set running = $isobject($get(reply)) && (reply.Message [ "still running")
        if ((code < 200) || (code >= 300)) && '(ifIdle && running) {
            set msg = "Analysis of issue " _ uid _ " not started: " _ code _ " "
                _ $select($isobject($get(reply)): $extract(reply.%ToJSON(), 1, 300), 1: $get(reply))
            set sc = $$$ERROR($$$GeneralError, msg)
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Closes an issue with a note: the result of the action, who resolved it.
/// resolutionType: manual (done) or noLongerValid (cancelled).
ClassMethod Close(uid As %String, note As %String, user As %String, resolutionType As %String = "manual") As %Status
{
    set sc = $$$OK
    new %response
    try {
        set api = "SC.Core.API.Data.IssueApiImpl"
        set %response = ##class(%CSP.Response).%New()
        set issue = ..Lookup(uid, .code)
        if $get(code) '= 200 {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Issue " _ uid _ " lookup answered " _ $get(code) _ " " _ $select($isobject($get(issue)): $extract(issue.%ToJSON(), 1, 300), 1: $get(issue))))
        }
        quit:issue.status="closed"
        // Only the closing fields: the lookup also returns ID, which the
        // update refuses.
        set body = {"status": "closed", "resolutionType": (resolutionType), "resolutionNote": ($extract(note, 1, 500)),
            "resolutionUser": (user), "closeTime": ($zdatetime($ztimestamp, 3, 7))}
        set %response = ##class(%CSP.Response).%New()
        set reply = $classmethod(api, "UpdateIssue", uid, body)
        set status = +%response.Status
        if (status < 200) || (status >= 300) {
            set sc = $$$ERROR($$$GeneralError, "Issue " _ uid _ " not closed: " _ %response.Status _ " " _ $select($isobject($get(reply)): reply.%ToJSON(), 1: ""))
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// Opens a closed issue again (a check undone by mistake), with the reason as
/// its resolution note. An issue that is already open is left as it is.
ClassMethod Reopen(uid As %String, note As %String) As %Status
{
    set sc = $$$OK
    new %response
    try {
        set api = "SC.Core.API.Data.IssueApiImpl"
        set %response = ##class(%CSP.Response).%New()
        set issue = ..Lookup(uid, .code)
        if $get(code) '= 200 {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Issue " _ uid _ " lookup answered " _ $get(code)))
        }
        // "workflow action error": an option that could not be carried out. SCO takes a new analysis
        // of it only once the issue is open again.
        quit:(issue.status'="closed")&&(issue.status'="workflow action error")
        set body = {"status": "open", "resolutionType": "", "resolutionNote": ($extract("Reopened: " _ note, 1, 500)), "resolutionUser": ""}
        do body.%Set("closeTime", "", "null")
        set %response = ##class(%CSP.Response).%New()
        set reply = $classmethod(api, "UpdateIssue", uid, body)
        set status = +%response.Status
        if (status < 200) || (status >= 300) {
            set sc = $$$ERROR($$$GeneralError, "Issue " _ uid _ " not reopened: " _ %response.Status _ " " _ $select($isobject($get(reply)): reply.%ToJSON(), 1: ""))
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

}
