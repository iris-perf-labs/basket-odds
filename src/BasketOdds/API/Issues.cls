/// The SCO issues Basket Odds raises, with the options of their analysis: GET /issues/:uid and
/// POST /issues/:uid/choose. The work is in BasketOdds.SCO.Choice.
Class BasketOdds.API.Issues
{

ClassMethod One(uid As %String) As %DynamicObject
{
    set issue = ##class(BasketOdds.SCO.Choice).Issue(uid)
    if '$isobject(issue) { throw ##class(BasketOdds.API.Error).New(404, "No Basket Odds issue " _ uid) }
    set out = ##class(BasketOdds.SCO.Choice).Offer(uid), out.choices = []
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT ID FROM BasketOdds_Data.IssueChoice WHERE issueUid = ? ORDER BY ID DESC", uid)
    while rs.%Next() { do out.choices.%Push(..Choice(##class(BasketOdds.Data.IssueChoice).%OpenId(rs.ID))) }
    quit out
}

ClassMethod Choose(uid As %String, body As %DynamicObject) As %DynamicObject
{
    set c = ##class(BasketOdds.SCO.Choice).Choose(uid, body.option, body.note)
    if c.status = "failed" { throw ##class(BasketOdds.API.Error).New(409, "The option could not be carried out: " _ c.result) }
    set out = ..Choice(c), out.issueStatus = ##class(BasketOdds.SCO.Choice).Issue(uid).status
    quit out
}

ClassMethod Choice(c As BasketOdds.Data.IssueChoice) As %DynamicObject
{
    quit {"issue": (c.issueUid), "option": (c.optionNumber), "name": (c.optionName), "note": (c.note), "by": (c.chosenBy),
        "at": (c.chosenAt), "status": (c.status), "result": (c.result)}
}

}
