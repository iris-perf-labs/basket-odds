/// The API documentation matches the routes the API really has: every route of the UrlMap is
/// documented, nothing documented is missing from it, and the OpenAPI answer lists each one.
/// Negative test: a table with a route removed and a route invented must be caught.
Class BasketOdds.Setup.DocsCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK, errors = ""
    try {
        set errors = ##class(BasketOdds.API.Docs).Differences()

        // Negative test: drop one documented route and invent another.
        set broken = ##class(BasketOdds.API.Docs).Table()
        do broken.%Remove("GET /stock")
        do broken.%Set("GET /nowhere", {"tag": "x", "summary": "x", "answers": [200]})
        set found = $listtostring(##class(BasketOdds.API.Docs).Differences(broken), "; ")
        set:found'["GET /stock has no documentation" errors = errors _ $listbuild("a route without documentation was not caught")
        set:found'["GET /nowhere is documented but is not a route" errors = errors _ $listbuild("an invented route was not caught")

        // The OpenAPI answer: one operation per API route, a runnable example per GET.
        set spec = ##class(%DynamicObject).%FromJSON(##class(BasketOdds.API.Docs).Spec().%ToJSON())
        set routes = ##class(BasketOdds.API.Docs).UrlRoutes()
        set want = 0, gets = 0
        for i = 0:1:routes.%Size() - 1 {
            set key = routes.%Get(i)
            set want = want + 1, gets = gets + (($piece(key, " ") = "GET") && (key '[ ":"))
        }
        set ops = 0, examples = 0
        set it = spec.paths.%GetIterator()
        while it.%GetNext(.path, .item) {
            set:path[":" errors = errors _ $listbuild(path _ " keeps the :name form")
            set it2 = item.%GetIterator()
            while it2.%GetNext(.method, .op) {
                set ops = ops + 1
                set:op.%IsDefined("x-example-get") examples = examples + 1
                set:op.responses.%Size()=0 errors = errors _ $listbuild(method _ " " _ path _ " has no answers")
            }
        }
        set:ops'=want errors = errors _ $listbuild("OpenAPI lists " _ ops _ " operations, the API has " _ want)
        set:examples'=gets errors = errors _ $listbuild("OpenAPI has " _ examples _ " GET examples for " _ gets _ " GET routes")
        set:spec.openapi'="3.0.3" errors = errors _ $listbuild("not an OpenAPI 3 document")
        // The page: a files-only app with no password and no code, and its three files there.
        set app = ..PagesApp()
        if '$isobject(app) {
            set errors = errors _ $listbuild("the /basketodds pages app is missing")
        } else {
            set:app.dispatch'="" errors = errors _ $listbuild("the pages app runs code (" _ app.dispatch _ ")")
            set:app.roles'="" errors = errors _ $listbuild("the pages app grants roles (" _ app.roles _ ")")
            for file = "index.html", "app.js", "app.css" {
                set:'##class(%File).Exists(app.path _ "api-docs/" _ file) errors = errors _ $listbuild("api-docs/" _ file _ " is not in the pages app")
            }
        }
        write "Docs check: ", ops, " operations documented, ", examples, " runnable GET examples (routes without a uid), missing and invented routes caught", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    if $$$ISOK(sc) && (errors '= "") {
        set sc = $$$ERROR($$$GeneralError, "API docs differ: " _ $listtostring(errors, "; "))
    }
    quit sc
}

ClassMethod PagesApp() As %DynamicObject
{
    new $namespace
    set $namespace = "%SYS"
    quit:'##class(Security.Applications).Get("/basketodds", .p) ""
    quit {"path": (##class(%File).NormalizeDirectory($get(p("Path")))), "dispatch": ($get(p("DispatchClass"))), "roles": ($get(p("MatchRoles")))}
}

}
