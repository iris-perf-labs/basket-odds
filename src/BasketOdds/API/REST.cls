/// REST API of Basket Odds, served by IRIS at /api/basketodds/v1.
Class BasketOdds.API.REST Extends %CSP.REST
{

Parameter CONTENTTYPE = "application/json";

Parameter CHARSET = "utf-8";

Parameter HandleCorsRequest = 0;

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
  <Route Url="/status" Method="GET" Call="Status"/>
  <Route Url="/me" Method="GET" Call="Me"/>
  <Route Url="/explain" Method="GET" Call="Explain"/>
  <Route Url="/openapi.json" Method="GET" Call="OpenAPI"/>
  <Route Url="/lots/next" Method="GET" Call="NextLot"/>
  <Route Url="/board" Method="GET" Call="Board"/>
  <Route Url="/reach" Method="GET" Call="Reach"/>
  <Route Url="/goal" Method="GET" Call="Goal"/>
  <Route Url="/shelf" Method="GET" Call="Shelf"/>
  <Route Url="/stock" Method="GET" Call="Stock"/>
  <Route Url="/buy" Method="GET" Call="Buy"/>
  <Route Url="/buy/preview" Method="GET" Call="BuyPreview"/>
  <Route Url="/backtest" Method="GET" Call="Backtest"/>
  <Route Url="/health" Method="GET" Call="Health"/>
  <Route Url="/dashboard" Method="GET" Call="Dashboard"/>
  <Route Url="/actions" Method="GET" Call="Actions"/>
  <Route Url="/actions" Method="POST" Call="Decide"/>
  <Route Url="/actions/:uid" Method="GET" Call="Action"/>
  <Route Url="/actions/:uid/cancel" Method="POST" Call="Cancel"/>
  <Route Url="/actions/:uid/undo" Method="POST" Call="Undo"/>
  <Route Url="/issues/:uid" Method="GET" Call="Issue"/>
  <Route Url="/issues/:uid/choose" Method="POST" Call="Choose"/>
  <Route Url="/demo/reset" Method="POST" Call="ResetDemo"/>
  <Route Url="/promise" Method="GET" Call="CheckPromise"/>
  <Route Url="/orders" Method="GET" Call="Orders"/>
  <Route Url="/orders" Method="POST" Call="Promise"/>
  <Route Url="/orders/:uid" Method="GET" Call="OneOrder"/>
  <Route Url="/orders/:uid/cancel" Method="POST" Call="CancelOrder"/>
</Routes>
}

/// Runs before every route. Security headers on every answer (S7). A request that writes must
/// carry JSON, which a plain HTML form on another site cannot send, and must not come from another
/// origin (S5). Nothing writes on GET.
ClassMethod OnPreDispatch(pUrl As %String, pMethod As %String, ByRef pContinue As %Boolean) As %Status
{
    do %response.SetHeader("X-Content-Type-Options", "nosniff")
    do %response.SetHeader("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'")
    do %response.SetHeader("Referrer-Policy", "no-referrer")
    do %response.SetHeader("Cache-Control", "no-store")
    set pContinue = 1
    if pMethod = "GET" quit $$$OK

    set type = $zconvert($zstrip($piece(%request.ContentType, ";"), "<>W"), "L")
    set origin = $get(%request.CgiEnvs("HTTP_ORIGIN"))
    set host = $get(%request.CgiEnvs("HTTP_HOST"))
    set site = $zconvert($get(%request.CgiEnvs("HTTP_SEC_FETCH_SITE")), "L")
    set status = "", message = ""
    if type '= "application/json" {
        set status = "415 Unsupported Media Type", message = "Send the body as JSON (Content-Type: application/json)."
    } elseif (site = "cross-site") || (site = "same-site") || ((origin '= "") && ($piece(origin, "://", 2) '= host)) {
        set status = "403 Forbidden", message = "Requests that write must come from this app."
    }
    if status '= "" {
        set %response.Status = status
        write {"error": {"status": (+status), "message": (message)}}.%ToJSON()
        set pContinue = 0
    }
    quit $$$OK
}

/// GET /lots/next?item=PART004 (or the item name)[&asOf=YYYY-MM-DD][&minDays=21][&location=LOC-WARE-001][&qty=500]
ClassMethod NextLot() As %Status
{
    try {
        set answer = ##class(BasketOdds.API.Lots).Next(
            $get(%request.Data("item", 1)),
            $get(%request.Data("asOf", 1)),
            $get(%request.Data("minDays", 1)),
            $get(%request.Data("location", 1)),
            $get(%request.Data("qty", 1)))
        write answer.%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /status: what the container healthcheck and smoke.sh call. Ready means the database
/// answers and the engine has a run and a data health check to show; otherwise 503 with what is
/// missing.
ClassMethod Status() As %Status
{
    try {
        set answer = ##class(BasketOdds.API.Session).Status()
        set:'answer.ready %response.Status = "503 Service Unavailable"
        write answer.%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /me
ClassMethod Me() As %Status
{
    try {
        write ##class(BasketOdds.API.Session).Me().%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /openapi.json: the API described in OpenAPI 3, from the route map (DPI-I-767).
ClassMethod OpenAPI() As %Status
{
    try {
        write ##class(BasketOdds.API.Docs).Spec().%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /explain[?field=pOnTime]
ClassMethod Explain() As %Status
{
    try {
        write ##class(BasketOdds.API.Explain).Report($get(%request.Data("field", 1))).%ToJSON()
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
            $get(%request.Data("by", 1)),
            $get(%request.Data("quick", 1)))
        write answer.%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /board
ClassMethod Board() As %Status
{
    try {
        write ##class(BasketOdds.API.Board).Report()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /reach
ClassMethod Reach() As %Status
{
    try {
        do ##class(BasketOdds.Engine.Reach).Latest().OutputToDevice()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /buy/preview?item=PART008&supplier=SUP-0001&units=500[&orderBy=2026-12-14]
ClassMethod BuyPreview() As %Status
{
    try {
        set answer = ##class(BasketOdds.Engine.Purchase).Preview(
            $get(%request.Data("item", 1)),
            $get(%request.Data("supplier", 1)),
            $get(%request.Data("units", 1)),
            $get(%request.Data("orderBy", 1)))
        write answer.%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /stock[?item=PART008]
ClassMethod Stock() As %Status
{
    try {
        write ##class(BasketOdds.API.Stock).Report($get(%request.Data("item", 1))).%ToJSON()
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
ClassMethod Dashboard() As %Status
{
    try {
        write ##class(BasketOdds.API.Dashboard).Report().%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

ClassMethod Health() As %Status
{
    try {
        write ##class(BasketOdds.API.Health).Report().%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /actions
ClassMethod Actions() As %Status
{
    try {
        write ##class(BasketOdds.API.Actions).List().%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /actions/:uid
ClassMethod Action(uid As %String) As %Status
{
    try {
        write ##class(BasketOdds.API.Actions).One(uid).%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// POST /actions {"kind": "buy", "ref": "PART008|1", "decision": "approve", "note": "..."}
ClassMethod Decide() As %Status
{
    try {
        set answer = ##class(BasketOdds.API.Actions).Decide(..Body())
        set %response.Status = "201 Created"
        write answer.%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// POST /actions/:uid/undo {"note": "..."}
ClassMethod Undo(uid As %String) As %Status
{
    try {
        write ##class(BasketOdds.API.Actions).Undo(uid, ..Body()).%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /issues/:uid
ClassMethod Issue(uid As %String) As %Status
{
    try {
        write ##class(BasketOdds.API.Issues).One(uid).%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// POST /issues/:uid/choose {"option": 1, "note": "..."}
ClassMethod Choose(uid As %String) As %Status
{
    try {
        write ##class(BasketOdds.API.Issues).Choose(uid, ..Body()).%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// POST /demo/reset {"note": "..."}
ClassMethod ResetDemo() As %Status
{
    try {
        write ##class(BasketOdds.API.Actions).ResetDemo(..Body()).%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// POST /actions/:uid/cancel {"note": "..."}
ClassMethod Cancel(uid As %String) As %Status
{
    try {
        write ##class(BasketOdds.API.Actions).Cancel(uid, ..Body()).%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /promise?customer=CUST001&product=PROD003&baskets=300&by=2026-12-23
ClassMethod CheckPromise() As %Status
{
    try {
        write ##class(BasketOdds.API.Promises).Check(
            $get(%request.Data("customer", 1)),
            $get(%request.Data("product", 1)),
            $get(%request.Data("baskets", 1)),
            $get(%request.Data("by", 1))).%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /orders
ClassMethod Orders() As %Status
{
    try {
        write ##class(BasketOdds.API.Promises).List().%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// GET /orders/:uid
ClassMethod OneOrder(uid As %String) As %Status
{
    try {
        write ##class(BasketOdds.API.Promises).One(uid).%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// POST /orders {"customer": "CUST001", "product": "PROD003", "baskets": 300, "by": "2026-12-23", "withPurchase": true, "note": "..."}
ClassMethod Promise() As %Status
{
    try {
        set answer = ##class(BasketOdds.API.Promises).Create(..Body())
        set %response.Status = "201 Created"
        write answer.%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// POST /orders/:uid/cancel {"note": "..."}
ClassMethod CancelOrder(uid As %String) As %Status
{
    try {
        write ##class(BasketOdds.API.Promises).Cancel(uid, ..Body()).%ToJSON()
    } catch ex {
        do ..Fail(ex)
    }
    quit $$$OK
}

/// JSON body of the request; 400 when it is not a JSON object.
ClassMethod Body() As %DynamicObject
{
    try {
        set body = ##class(%DynamicObject).%FromJSON(%request.Content)
    } catch {
        set body = ""
    }
    if '$isobject(body) || 'body.%IsA("%DynamicObject") {
        throw ##class(BasketOdds.API.Error).New(400, "The body must be a JSON object")
    }
    quit body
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
    set %response.Status = status _ " " _ $case(status, 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 409: "Conflict", : "Internal Server Error")
    write {"error": {"status": (status), "message": (message)}}.%ToJSON()
}

}
