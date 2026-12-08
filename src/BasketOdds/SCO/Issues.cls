/// Writes issues through the SCO Data API (SC.Core.API.Data.IssueApiImpl),
/// the same path the SCO UI and REST clients use, never straight into the table.
Class BasketOdds.SCO.Issues
{

/// Creates the issue, or updates it if one with the same uid exists.
/// An issue someone already closed stays closed: a re-run refreshes its
/// text but does not reopen it.
ClassMethod Upsert(issue As %DynamicObject) As %Status
{
    set sc = $$$OK
    // The API answers through %response, so it needs one inside IRIS too.
    new %response
    try {
        set api = "SC.Core.API.Data.IssueApiImpl"
        set %response = ##class(%CSP.Response).%New()
        set current = $classmethod(api, "GetIssueById", issue.uid, .code)
        if $get(code) = 200 {
            if (current.status '= "") && (current.status '= "open") {
                set issue.status = current.status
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
        set issue = $classmethod(api, "GetIssueById", uid, .code)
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

}
