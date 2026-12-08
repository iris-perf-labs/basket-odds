/// Dynamic SQL for the API routes. A failed query (no privilege, bad table) throws, so a route
/// answers 500 and logs the cause instead of answering with an empty list.
Class BasketOdds.API.SQL
{

ClassMethod Run(sql As %String, args...) As %SQL.StatementResult
{
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql, args...)
    if rs.%SQLCODE < 0 {
        throw ##class(%Exception.SQL).CreateFromSQLCODE(rs.%SQLCODE, rs.%Message)
    }
    quit rs
}

}
