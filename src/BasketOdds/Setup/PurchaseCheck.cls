/// Check of the purchases the planner shapes, inside a transaction that is
/// rolled back, so nothing stays in Basket Odds or in SCO:
///   1. the preview of the first suggested purchase measures a gain; with half
///      the units the same futures are the base and the part is short in more
///      baskets (baskets on time in total need not follow: see the diary);
///   2. approving it with half the units saves an "adjusted" action that keeps
///      what was suggested, the audit row says what changed, the SCO issue
///      carries the origin, and the buy plan then suggests fewer units (the
///      approved half counts as on the way);
///   3. a purchase the run did not suggest is saved as "planned";
///   4. bad input is refused with the right HTTP status (negative tests).
Class BasketOdds.Setup.PurchaseCheck
{

ClassMethod Run() As %Status
{
    set sc = $$$OK, errors = ""
    tstart
    try {
        set runId = ##class(BasketOdds.Engine.Odds).LatestRun()
        &sql(SELECT TOP 1 partId, lineNo, supplierId, units INTO :part, :line, :sup, :units
             FROM BasketOdds_Data.BuyLine WHERE oddsRun = :runId AND supplierId IS NOT NULL AND units > 1 ORDER BY orderBy, partId, lineNo)
        if SQLCODE '= 0 {
            $$$ThrowStatus($$$ERROR($$$GeneralError, "Purchase check: no purchase suggested"))
        }
        set half = units \ 2
        set asOf = ##class(BasketOdds.Config).AsOf(), horizon = ##class(BasketOdds.Config).Horizon()

        // 1. Preview.
        set full = ##class(BasketOdds.Engine.Purchase).Preview(part, sup, units, "")
        set part2 = ##class(BasketOdds.Engine.Purchase).Preview(part, sup, half, "")
        set:full.gain.basketsOnTime<=0 errors = errors _ $listbuild("full purchase gains " _ full.gain.basketsOnTime _ " baskets")
        set:part2.shortBasketsOfPart.with<full.shortBasketsOfPart.with errors = errors _ $listbuild("half the units leave the part short in fewer baskets: " _ part2.shortBasketsOfPart.with _ " vs " _ full.shortBasketsOfPart.with)
        set:(full.without.basketsOnTime'=part2.without.basketsOnTime)||(full.without.expiredValue'=part2.without.expiredValue) errors = errors _ $listbuild("the base differs between two previews")

        // 2. Approve with half the units.
        set path = ##class(BasketOdds.Humidity.Model).PythonPath()
        set before = ##class(BasketOdds.Setup.ActionsCheck).Suggested(path, asOf, horizon, part)
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("buy", part _ "|" _ line, "approve", "check", .action, {"units": (half)}))
        set uid = action.uid
        &sql(SELECT origin, units, suggested, effect INTO :origin, :got, :was, :effect FROM BasketOdds_Data.Action WHERE uid = :uid)
        set:(origin'="adjusted")||(got'=half) errors = errors _ $listbuild("saved as " _ origin _ " with " _ got _ " units")
        set:$piece(was, "|", 1, 2)'=(units _ "|" _ sup) errors = errors _ $listbuild("suggestion kept as " _ was)
        set:$extract(effect, 1, 8)'="Measured" errors = errors _ $listbuild("effect " _ effect)
        &sql(SELECT note INTO :note FROM BasketOdds_Data.ActionEvent WHERE actionUid = :uid)
        set:note'[("units " _ units _ " -> " _ half) errors = errors _ $listbuild("audit note " _ note)
        &sql(SELECT issueData INTO :data FROM SC_Data.Issue WHERE uid = :uid)
        set:data'["""origin"":""adjusted""" errors = errors _ $listbuild("SCO issue data " _ data)
        set after = ##class(BasketOdds.Setup.ActionsCheck).Suggested(path, asOf, horizon, part)
        set:after>(before - (half * 0.9)) errors = errors _ $listbuild(part _ " suggested " _ before _ " before, " _ after _ " after approving " _ half)

        // 3. A purchase the run did not suggest.
        $$$ThrowOnError(##class(BasketOdds.Engine.Actions).Decide("buy", "new", "approve", "", .planned, {"item": (part), "supplier": (sup), "units": 10}))
        set puid = planned.uid
        &sql(SELECT origin, ref INTO :porigin, :pref FROM BasketOdds_Data.Action WHERE uid = :puid)
        set:(porigin'="planned")||(pref'=(part _ "|new|" _ puid)) errors = errors _ $listbuild("planned saved as " _ porigin _ " " _ pref)

        // 4. Refused.
        set bad = [
            [400, "buy", "new", "approve", {"item": (part), "supplier": (sup), "units": 0}],
            [404, "buy", "new", "approve", {"item": (part), "supplier": "NO-SUCH-SUPPLIER", "units": 5}],
            [404, "buy", "new", "approve", {"item": "NO-SUCH-PART", "supplier": (sup), "units": 5}],
            [400, "buy", "new", "approve", {"item": (part), "supplier": (sup), "units": 5, "orderBy": ($zdate(horizon + 1, 3))}],
            [400, "buy", "new", "reject", {"item": (part), "supplier": (sup), "units": 5}],
            [400, "reduce", "any", "approve", {"units": 5}]
        ]
        set refused = 0
        for i = 0:1:bad.%Size() - 1 {
            set case = bad.%Get(i), want = case.%Get(0)
            try {
                do ##class(BasketOdds.Engine.Actions).Decide(case.%Get(1), case.%Get(2), case.%Get(3), "x", .x, case.%Get(4))
                set errors = errors _ $listbuild("case " _ (i + 1) _ " was accepted")
            } catch e {
                if e.%IsA("BasketOdds.API.Error") && (e.HttpStatus = want) {
                    set refused = refused + 1
                } else {
                    set errors = errors _ $listbuild("case " _ (i + 1) _ ": " _ $select(e.%IsA("BasketOdds.API.Error"): e.HttpStatus _ " ", 1: "") _ e.DisplayString())
                }
            }
        }

        write "Purchase check: ", part, " preview +", full.gain.basketsOnTime, " baskets with ", units, " units, +",
            part2.gain.basketsOnTime, " with ", half, "; approved ", half, " as adjusted (", uid, "), suggested ", before,
            " -> ", after, "; planned ", puid, "; ", refused, " of ", bad.%Size(), " bad inputs refused", !
    } catch ex {
        set sc = ex.AsStatus()
        set:ex.%IsA("BasketOdds.API.Error") sc = $$$ERROR($$$GeneralError, ex.HttpStatus _ " " _ ex.Name)
    }
    trollback 1  // only our level: an IPM install runs inside its own transaction
    if $$$ISOK(sc) && (errors '= "") {
        set sc = $$$ERROR($$$GeneralError, "Purchases differ: " _ $listtostring(errors, "; "))
    }
    quit sc
}

}
