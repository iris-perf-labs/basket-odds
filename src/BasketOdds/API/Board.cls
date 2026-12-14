/// Everything the app's screens read, in one answer (src/python/basketodds/board.py), and the
/// simulator's table of the newest run (BasketOdds.Engine.Reach). Reads only.
Class BasketOdds.API.Board
{

ClassMethod Report() As %String
{
    if ##class(BasketOdds.Engine.Odds).LatestRun() = "" {
        throw ##class(BasketOdds.API.Error).New(503, "No finished odds run yet: the numbers appear after the first run.")
    }
    quit ..Compute(##class(BasketOdds.Humidity.Model).PythonPath(), ##class(BasketOdds.Config).AsOf())
}

ClassMethod Compute(pythonPath As %String, asOf As %Date) As %String [ Language = python ]
{
    import sys
    import iris
    if pythonPath not in sys.path:
        sys.path.insert(0, pythonPath)
    import json
    from basketodds.board import board_json

    def query(sql, *params):
        return list(iris.sql.exec(sql, *params))

    return board_json(query, asOf, json.loads(iris.cls("BasketOdds.SCO.Choice").Offers()))
}

}
