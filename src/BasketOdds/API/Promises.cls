/// Promised store orders: check a promise, promise it (an SCO sales order),
/// list, read one with its history, cancel.
Class BasketOdds.API.Promises
{

ClassMethod List() As %DynamicObject
{
    set list = []
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid FROM BasketOdds_Data.Promise ORDER BY due, uid")
    while rs.%Next() {
        do list.%Push(..One(rs.uid, 0))
    }
    set stores = []
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT uid, name FROM SC_Data.Customer ORDER BY uid")
    while rs.%Next() {
        do stores.%Push({"id": (rs.uid), "name": (rs.name)})
    }
    quit {"asOf": (##class(BasketOdds.Config).AsOfText()), "stores": (stores),
        "rule": "An order is promised only after the simulation shows its parts ready by the committed day in 9 of 10 futures (with the purchases it needs, approved with it) and no accepted order losing 5 points or more. It is then an SCO sales order like any other, so every later promise counts the parts it takes. Every day it is checked again; below 90% an SCO issue with the same uid says what to do.",
        "orders": (list)}
}

ClassMethod One(uid As %String, withHistory As %Boolean = 1) As %DynamicObject
{
    set p = ##class(BasketOdds.Data.Promise).UidIndexOpen(uid)
    if '$isobject(p) {
        throw ##class(BasketOdds.API.Error).New(404, "No promised order " _ uid)
    }
    set (todo, name, product, sco) = "", cust = p.customerId, prod = p.productId
    &sql(SELECT TOP 1 todo INTO :todo FROM BasketOdds_Data.PromiseCheck WHERE promiseUid = :uid ORDER BY checkedAt DESC, ID DESC)
    &sql(SELECT name INTO :name FROM SC_Data.Customer WHERE uid = :cust)
    &sql(SELECT name INTO :product FROM SC_Data.Product WHERE uid = :prod)
    &sql(SELECT orderStatus INTO :sco FROM SC_Data.SalesOrder WHERE uid = :uid)
    set o = {"uid": (p.uid), "customer": (p.customerId), "store": (name), "product": (p.productId), "basket": (product),
        "baskets": (p.baskets), "by": ($zdate(p.due, 3)), "note": (p.note), "status": (p.status),
        "chanceAtPromise": (+p.chanceAtPromise), "chance": (+p.chance), "chanceShips": (+p.chanceShips),
        "blockingPart": (p.blockingPart), "value": (+$fnumber(p.baskets * p.unitPrice, "", 2)),
        "purchases": ($select(p.purchases = "": [], 1: ##class(%DynamicArray).%FromJSON("[""" _ $replace(p.purchases, ",", """,""") _ """]"))),
        "checkedAsOf": ($select(p.checkedAsOf = "": "", 1: $zdate(p.checkedAsOf, 3))),
        "todo": (todo), "scoIssue": (p.issueUid), "scoSalesOrder": (p.uid), "scoStatus": (sco),
        "createdBy": (p.createdBy), "createdAt": (p.createdAt)}
    if withHistory {
        set o.history = []
        set rs = ##class(BasketOdds.API.SQL).Run("SELECT checkedAsOf, checkedAt, chance, chanceShips, status, blockingPart, todo "
            _ "FROM BasketOdds_Data.PromiseCheck WHERE promiseUid = ? ORDER BY checkedAt, ID", uid)
        while rs.%Next() {
            do o.history.%Push({"asOf": ($zdate(rs.checkedAsOf, 3)), "at": (rs.checkedAt), "chance": (+rs.chance),
                "chanceShips": (+rs.chanceShips), "status": (rs.status), "blockingPart": (rs.blockingPart), "todo": (rs.todo)})
        }
        set o.fieldHistory = ##class(BasketOdds.API.Audit).Fields(uid)
    }
    quit o
}

ClassMethod Check(customer As %String, product As %String, baskets As %String, by As %String) As %DynamicObject
{
    quit ##class(BasketOdds.Engine.Promises).Check(customer, product, baskets, by)
}

ClassMethod Create(body As %DynamicObject) As %DynamicObject
{
    quit ..One(##class(BasketOdds.Engine.Promises).Create(body).uid)
}

ClassMethod Cancel(uid As %String, body As %DynamicObject) As %DynamicObject
{
    quit ..One(##class(BasketOdds.Engine.Promises).Cancel(uid, $select($isobject(body): body.note, 1: "")).uid)
}

}
