/// Saved goals: "N baskets of product X by day D", checked every day.
Class BasketOdds.API.Goals
{

ClassMethod List() As %DynamicObject
{
    set list = []
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid FROM BasketOdds_Data.Goal ORDER BY due, uid")
    while rs.%Next() {
        do list.%Push(..One(rs.uid, 0))
    }
    quit {"asOf": (##class(BasketOdds.Config).AsOfText()),
        "rule": "Every day each goal is run through the goal simulator. Below 90% chance it is at risk: an SCO issue with the same uid says what to do, and closes when the goal is back on track or cancelled.",
        "goals": (list)}
}

ClassMethod One(uid As %String, withHistory As %Boolean = 1) As %DynamicObject
{
    set g = ##class(BasketOdds.Data.Goal).UidIndexOpen(uid)
    if '$isobject(g) {
        throw ##class(BasketOdds.API.Error).New(404, "No goal " _ uid)
    }
    &sql(SELECT TOP 1 todo INTO :todo FROM BasketOdds_Data.GoalCheck WHERE goalUid = :uid ORDER BY checkedAt DESC, ID DESC)
    set o = {"uid": (g.uid), "product": (g.productId), "baskets": (g.baskets), "by": ($zdate(g.due, 3)), "note": (g.note),
        "status": (g.status), "chance": (+g.chance), "mostWith90": (g.mostWith90),
        "checkedAsOf": ($select(g.checkedAsOf = "": "", 1: $zdate(g.checkedAsOf, 3))),
        "todo": ($select(SQLCODE = 0: todo, 1: "")), "scoIssue": (g.issueUid), "createdBy": (g.createdBy), "createdAt": (g.createdAt)}
    if withHistory {
        set o.history = []
        set rs = ##class(BasketOdds.API.SQL).Run("SELECT checkedAsOf, checkedAt, chance, verdict, mostWith90, bottleneck, todo "
            _ "FROM BasketOdds_Data.GoalCheck WHERE goalUid = ? ORDER BY checkedAt, ID", uid)
        while rs.%Next() {
            do o.history.%Push({"asOf": ($zdate(rs.checkedAsOf, 3)), "at": (rs.checkedAt), "chance": (+rs.chance),
                "verdict": (rs.verdict), "mostWith90": (rs.mostWith90), "bottleneck": (rs.bottleneck), "todo": (rs.todo)})
        }
        set o.fieldHistory = ##class(BasketOdds.API.Audit).Fields(uid)
    }
    quit o
}

ClassMethod Create(body As %DynamicObject) As %DynamicObject
{
    set g = ##class(BasketOdds.Engine.Goals).Create(body.product, body.baskets _ "", body.by, body.note)
    quit ..One(g.uid)
}

ClassMethod Cancel(uid As %String) As %DynamicObject
{
    set g = ##class(BasketOdds.Engine.Goals).Cancel(uid)
    quit ..One(g.uid)
}

}
