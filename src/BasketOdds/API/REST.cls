/// REST API of Basket Odds, served by IRIS at /api/basketodds/v1.
Class BasketOdds.API.REST Extends %CSP.REST
{

Parameter CONTENTTYPE = "application/json";

Parameter CHARSET = "utf-8";

Parameter HandleCorsRequest = 0;

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
  <Route Url="/lots/next" Method="GET" Call="NextLot"/>
  <Route Url="/goal" Method="GET" Call="Goal"/>
  <Route Url="/shelf" Method="GET" Call="Shelf"/>
  <Route Url="/buy" Method="GET" Call="Buy"/>
  <Route Url="/backtest" Method="GET" Call="Backtest"/>
  <Route Url="/health" Method="GET" Call="Health"/>
</Routes>
}

/// GET /lots/next?item=PART004[&asOf=YYYY-MM-DD][&minDays=21][&location=LOC-WARE-001]
ClassMethod NextLot() As %Status
{
    try {
        set answer = ##class(BasketOdds.API.Lots).Next(
            $get(%request.Data("item", 1)),
            $get(%request.Data("asOf", 1)),
            $get(%request.Data("minDays", 1)),
            $get(%request.Data("location", 1)))
        write answer.%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /goal?product=PROD003&baskets=300&by=2026-12-23
ClassMethod Goal() As %Status
{
    try {
        set answer = ##class(BasketOdds.API.Goal).Plan(
            $get(%request.Data("product", 1)),
            $get(%request.Data("baskets", 1)),
            $get(%request.Data("by", 1)))
        write answer.%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /shelf
ClassMethod Shelf() As %Status
{
    try {
        write ##class(BasketOdds.API.Shelf).Report().%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /buy[?item=PART008]
ClassMethod Buy() As %Status
{
    try {
        write ##class(BasketOdds.API.Buy).Report($get(%request.Data("item", 1))).%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /backtest
ClassMethod Backtest() As %Status
{
    try {
        write ##class(BasketOdds.API.Backtest).Report().%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /health
ClassMethod Health() As %Status
{
    try {
        write ##class(BasketOdds.API.Health).Report().%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// Writes {"error": {"status": n, "message": "..."}} with the matching HTTP status.
/// Unexpected errors are logged and answered as 500 without internal details.
ClassMethod Fail(ex As %Exception.AbstractException)
{
    if ex.%IsA("BasketOdds.API.Error") {
        set status = ex.HttpStatus
        set message = ex.Name
    } else {
        do ex.Log()
        set status = 500
        set message = "Internal error, see the IRIS application error log"
    }
    set %response.Status = status _ " " _ $case(status, 400: "Bad Request", 404: "Not Found", : "Internal Server Error")
    write {"error": {"status": (status), "message": (message)}}.%ToJSON()
}

}
