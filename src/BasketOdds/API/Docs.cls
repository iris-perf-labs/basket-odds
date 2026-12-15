/// Interactive API documentation (Community Idea DPI-I-767). GET /openapi.json answers an
/// OpenAPI 3 description built from the real route map of BasketOdds.API.REST plus the
/// Routes table below. The page /basketodds/api-docs/ (src/web/api-docs) reads it, signs in,
/// runs every route ("Try it") and shows the "?" text of every field it gets back.
/// BasketOdds.Setup.DocsCheck keeps the table and the route map in step.
Class BasketOdds.API.Docs
{

/// One entry per route: "METHOD /path" as in the UrlMap. tag groups the page; query lists
/// the query parameters; body is a request example; answers the HTTP codes it can give;
/// planner marks routes a viewer gets 403 on; uid is the example for :uid.
XData Routes [ MimeType = application/json ]
{
{
  "GET /status": {"tag": "Session", "summary": "Is the app ready: the run behind the numbers, the data health and the next daily run.", "answers": [200, 503]},
  "GET /me": {"tag": "Session", "summary": "Who is signed in and whether they can approve.", "answers": [200]},
  "GET /explain": {"tag": "Session", "summary": "The meaning of a number and how it is computed: the text behind every \"?\".", "query": [{"name": "field", "example": "basketsOnTime", "about": "One field; leave it out for all of them."}], "answers": [200, 404]},
  "GET /openapi.json": {"tag": "Session", "summary": "This description of the API, in OpenAPI 3.", "answers": [200]},
  "GET /lots/next": {"tag": "Contest tasks", "summary": "Next lots to use for a part, first expiring first, skipping lots that expire too soon.", "query": [{"name": "item", "required": true, "example": "PART004", "about": "Part number, or the item name (any case)."}, {"name": "asOf", "example": "", "about": "Day the lots leave, YYYY-MM-DD. When empty, the shipping day: the next working day after the business date (data of Friday Dec 11, trucks of Monday Dec 14 in the contest data), as the app shows it. stockAsOf says which day's stock is read."}, {"name": "minDays", "example": "", "about": "Days of shelf life a lot must still have."}, {"name": "location", "example": "", "about": "Only lots at this location."}, {"name": "qty", "example": "", "about": "Units to pick: the answer adds the lots that cover them, first expiring first."}], "answers": [200, 400, 404]},
  "GET /shelf": {"tag": "Contest tasks", "summary": "Shelf-life risk: stock that expires before it is used and what to do with it.", "answers": [200]},
  "GET /board": {"tag": "Session", "summary": "Everything the app's screens show in one answer: the newest run, orders, plan, suppliers, open purchases, lots, humidity and the SCO issues the app opened.", "answers": [200, 503]},
  "GET /reach": {"tag": "Orders", "summary": "Simulator table: baskets that can be built each day with what is on hand and on the way (21 quantiles over the futures), and from which day a purchase placed today arrives.", "answers": [200, 503]},
  "GET /goal": {"tag": "Orders", "summary": "What-if before promising: the odds of N baskets of a product by a day on top of the accepted orders, the parts most likely to be missing, and what to buy so it holds (withPurchase).", "query": [{"name": "product", "required": true, "example": "PROD003", "about": "Basket (product) number."}, {"name": "baskets", "required": true, "example": "300", "about": "Baskets wanted."}, {"name": "by", "required": true, "example": "2026-12-23", "about": "Day they must be ready, YYYY-MM-DD."}, {"name": "quick", "example": "", "about": "1: 100 futures and no earliest-day search, for the simulator screen."}], "answers": [200, 400, 404]},
  "GET /promise": {"tag": "Orders", "summary": "Check a store order before promising it: the chance its parts are ready by the day, with and without the purchases it needs, and the accepted orders it would hurt.", "query": [{"name": "customer", "required": true, "example": "CUST001", "about": "Store (customer) number."}, {"name": "product", "required": true, "example": "PROD003", "about": "Basket (product) number."}, {"name": "baskets", "required": true, "example": "300", "about": "Baskets to promise."}, {"name": "by", "required": true, "example": "2026-12-23", "about": "Committed ship day, YYYY-MM-DD."}], "answers": [200, 400, 404]},
  "GET /orders": {"tag": "Orders", "summary": "Store orders promised through Basket Odds, with their chance at the last check.", "answers": [200]},
  "POST /orders": {"tag": "Orders", "planner": true, "summary": "Promise a store order: checked again, then written as an SCO sales order (with the purchases it needs approved when withPurchase is true) and checked every day.", "body": {"customer": "CUST001", "product": "PROD003", "baskets": 300, "by": "2026-12-23", "withPurchase": true, "note": "Christmas order"}, "answers": [201, 400, 403, 404, 409]},
  "GET /orders/:uid": {"tag": "Orders", "summary": "One promised order with its daily checks and its history, field by field.", "uid": "BO-ORDER-00001", "answers": [200, 404]},
  "POST /orders/:uid/cancel": {"tag": "Orders", "planner": true, "summary": "Cancel a promised order: the SCO sales order becomes CANCELLED and its parts are free again.", "uid": "BO-ORDER-00001", "body": {"note": "Store cancelled"}, "answers": [200, 400, 403, 404, 409]},
  "GET /buy": {"tag": "Purchases", "summary": "Buy plan: what to buy, from whom and by when, measured on the simulated futures.", "query": [{"name": "item", "example": "PART008", "about": "Only this part."}], "answers": [200, 404]},
  "GET /buy/preview": {"tag": "Purchases", "summary": "Measure a purchase before approving it: baskets on time and shelf-life loss, with and without it.", "query": [{"name": "item", "required": true, "example": "PART008", "about": "Part number."}, {"name": "supplier", "required": true, "example": "SUP-0001", "about": "Supplier."}, {"name": "units", "required": true, "example": "500", "about": "Whole units."}, {"name": "orderBy", "example": "", "about": "Day the order is placed, YYYY-MM-DD; today when empty."}], "answers": [200, 400, 404]},
  "GET /stock": {"tag": "Purchases", "summary": "Stock coverage per part: on hand, on the way and the last day covered.", "query": [{"name": "item", "example": "PART008", "about": "Only this part."}], "answers": [200, 404]},
  "GET /backtest": {"tag": "Trust", "summary": "How right the odds were in the past: Brier score and calibration bands.", "answers": [200]},
  "GET /health": {"tag": "Trust", "summary": "Data health: the SCO data rules and how many rows break each one, the weather feed loaded by Data Integration, and the value SCO computes now for each Basket Odds KPI.", "answers": [200]},
  "GET /dashboard": {"tag": "Contest tasks", "summary": "Task 4, live: the Basket Odds dashboard saved in the SCO analytics (IRIS BI), each widget with the query of its saved pivot run now on the cubes, and the link that opens it in SCO.", "answers": [200, 503]},
  "GET /actions": {"tag": "Decisions", "summary": "Every decision: suggested, approved, ordered in SCO, arrived, cancelled.", "answers": [200]},
  "POST /actions": {"tag": "Decisions", "planner": true, "summary": "Approve or reject a suggestion, adjust or plan a purchase (units, supplier, orderBy, item), log a call to a supplier (kind chase, ref the SCO delivery, note, eta), or receive a delivery in SCO (kind task, ref 2026-12-14|receive:the SCO delivery, expires with the label's day per item).", "body": {"kind": "buy", "ref": "PART008|1", "decision": "approve", "note": "Supplier confirmed by phone"}, "answers": [201, 400, 403, 404, 409]},
  "GET /actions/:uid": {"tag": "Decisions", "summary": "One decision with its status history and its field history (who changed what, when).", "uid": "BO-BUY-00001", "answers": [200, 404]},
  "POST /actions/:uid/cancel": {"tag": "Decisions", "planner": true, "summary": "Cancel an approved decision.", "uid": "BO-BUY-00001", "body": {"note": "Supplier cannot deliver"}, "answers": [200, 400, 403, 404, 409]},
  "POST /actions/:uid/undo": {"tag": "Decisions", "planner": true, "summary": "Undo a decision with a new record: an approval is cancelled, a rejection withdrawn.", "uid": "BO-BUY-00001", "body": {"note": "Approved by mistake"}, "answers": [200, 400, 403, 404, 409]},
  "GET /issues/:uid": {"tag": "Decisions", "summary": "An SCO issue Basket Odds raised: the options of its newest analysis, whether SCO is waiting for a choice, and the choices made before.", "uid": "BO-LATE-1", "answers": [200, 404]},
  "POST /issues/:uid/choose": {"tag": "Decisions", "planner": true, "summary": "Choose an option of an issue analysis that waits for one. SCO wakes the analysis, which does what the option says (asks the supplier, approves the purchases, marks the lots moved) and closes the issue.", "uid": "BO-LATE-1", "body": {"option": 1, "note": "Supplier confirmed by phone"}, "answers": [200, 400, 403, 404, 409]},
  "POST /demo/reset": {"tag": "Decisions", "planner": true, "summary": "Start the demo day over: every open promised order is cancelled with its purchases, every decision that can still be undone is undone, newest first, with the same records as one undo. Decisions SCO already acted on stay, with the reason.", "body": {"note": "Demo day started over"}, "answers": [200, 403]}
}
}

/// Routes of the UrlMap as "METHOD /path", in their order.
ClassMethod UrlRoutes() As %DynamicArray
{
    set xdata = ##class(%Dictionary.CompiledXData).%OpenId("BasketOdds.API.REST||UrlMap")
    set text = xdata.Data.Read(xdata.Data.Size)
    set routes = []
    set m = ##class(%Regex.Matcher).%New("<Route\s+Url=""([^""]+)""\s+Method=""([A-Z]+)""", text)
    while m.Locate() {
        do routes.%Push(m.Group(2) _ " " _ m.Group(1))
    }
    quit routes
}

ClassMethod Table() As %DynamicObject
{
    set xdata = ##class(%Dictionary.CompiledXData).%OpenId($classname() _ "||Routes")
    quit ##class(%DynamicObject).%FromJSON(xdata.Data)
}

ClassMethod Spec() As %DynamicObject
{
    set table = ..Table()
    set paths = {}
    set routes = ..UrlRoutes()
    for i = 0:1:routes.%Size() - 1 {
        set key = routes.%Get(i)
        set doc = table.%Get(key)
        continue:'$isobject(doc)
        set method = $zconvert($piece(key, " "), "L"), url = $piece(key, " ", 2)
        set path = ##class(%Regex.Matcher).%New(":([A-Za-z]+)", url).ReplaceAll("{$1}")
        set op = {"summary": (doc.summary), "tags": [(doc.tag)], "parameters": [], "responses": {}}
        set try = path
        if url [ ":uid" {
            do op.parameters.%Push({"name": "uid", "in": "path", "required": true, "schema": {"type": "string"}, "example": (doc.uid)})
            set try = $replace(try, "{uid}", doc.uid)
        }
        set sep = "?"
        if $isobject(doc.query) {
            set it = doc.query.%GetIterator()
            while it.%GetNext(, .q) {
                set p = {"name": (q.name), "in": "query", "description": (q.about), "schema": {"type": "string"}}
                do p.%Set("required", ''q.required, "boolean")
                do:q.example'="" p.%Set("example", q.example)
                do op.parameters.%Push(p)
                if q.required || (q.example '= "") {
                    set try = try _ sep _ q.name _ "=" _ q.example, sep = "&"
                }
            }
        }
        if $isobject(doc.body) {
            set op.requestBody = {"required": true, "content": {"application/json": {"example": (doc.body)}}}
        }
        if doc.planner {
            set op.description = "Needs a planner (sam). A viewer gets 403. Every write is signed with the user in the audit trail."
            do op.%Set("x-role", "planner")
        }
        set it = doc.answers.%GetIterator()
        while it.%GetNext(, .code) {
            do op.responses.%Set(code, {"description": (..CodeText(code))})
        }
        // A request that answers 200 with the examples: smoke.sh runs every GET one. Routes
        // with a uid are left out: which uids exist depends on what was decided.
        do:(method="get")&&(url'[":") op.%Set("x-example-get", try)
        do:'$isobject(paths.%Get(path)) paths.%Set(path, {})
        do paths.%Get(path).%Set(method, op)
    }
    quit {
        "openapi": "3.0.3",
        "info": {
            "title": "Basket Odds API",
            "version": "1",
            "description": "Odds that the holiday baskets ship on time, the purchases that raise them and the decisions taken, on top of InterSystems Supply Chain Orchestrator. Every number has its meaning at GET /explain?field=name."
        },
        "servers": [{"url": "/api/basketodds/v1"}],
        "security": [{"basic": []}],
        "components": {"securitySchemes": {"basic": {"type": "http", "scheme": "basic"}}},
        "paths": (paths)
    }
}

ClassMethod CodeText(code As %Integer) As %String
{
    quit $case(code,
        200: "OK",
        201: "Created: the new record",
        400: "The request is wrong; the message says what to fix",
        403: "Not allowed for this user, or the write came from another site",
        404: "Not found",
        409: "Not possible in the current state; the message says why",
        503: "Not ready yet; the answer says what is missing",
        : "See the message")
}

/// Differences between the table and the route map, as a list of sentences; empty when
/// they match. table is optional so the check can feed a broken one.
ClassMethod Differences(table As %DynamicObject = "") As %List
{
    set:'$isobject(table) table = ..Table()
    set errors = "", seen = ""
    set routes = ..UrlRoutes()
    for i = 0:1:routes.%Size() - 1 {
        set key = routes.%Get(i), seen(key) = ""
        set doc = table.%Get(key)
        if '$isobject(doc) {
            set errors = errors _ $listbuild(key _ " has no documentation")
            continue
        }
        set:doc.summary="" errors = errors _ $listbuild(key _ " has no summary")
        set:'$isobject(doc.answers) errors = errors _ $listbuild(key _ " lists no answers")
        set:(key[":uid")&&(doc.uid="") errors = errors _ $listbuild(key _ " has no example uid")
        set:($piece(key, " ")="POST")&&'$isobject(doc.body) errors = errors _ $listbuild(key _ " has no body example")
    }
    set it = table.%GetIterator()
    while it.%GetNext(.key) {
        set:'$data(seen(key)) errors = errors _ $listbuild(key _ " is documented but is not a route")
    }
    quit errors
}

}
