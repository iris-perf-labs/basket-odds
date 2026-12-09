/// Field-level history of an action or a promised order (BasketOdds.Data.FieldChange):
/// every field that changed, from what to what, who and when.
Class BasketOdds.API.Audit
{

ClassMethod Fields(uid As %String) As %DynamicArray
{
    set list = []
    set rs = ##class(BasketOdds.API.SQL).Run("SELECT changedAt, byUser, field, oldValue, newValue, operation "
        _ "FROM BasketOdds_Data.FieldChange WHERE recordUid = ? ORDER BY changedAt, ID", uid)
    while rs.%Next() {
        do list.%Push({"at": (rs.changedAt), "by": (rs.byUser), "field": (rs.field), "from": (rs.oldValue), "to": (rs.newValue),
            "operation": ($zconvert(rs.operation, "L"))})
    }
    quit list
}

}
