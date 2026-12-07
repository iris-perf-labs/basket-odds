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

}
