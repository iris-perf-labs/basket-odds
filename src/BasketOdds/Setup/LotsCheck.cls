/// Checks the next-lot API against plain SQL, item by item.
Class BasketOdds.Setup.LotsCheck
{

/// For every item with stock lots, the API must agree with SQL on how many
/// lots are usable, expired and too soon, and its chosen lot must be the
/// usable one with the earliest expiry. PART004 is pinned to a known answer.
ClassMethod Run() As %Status
{
    set sc = $$$OK
    try {
        // With no asOf the API picks for the business date; the app asks for the shipping day.
        set asOf = ##class(BasketOdds.Config).AsOf()
        set shipDay = $zdate(##class(BasketOdds.SCO.AnalysisContext).ShipDay(asOf), 3)
        set cutoff = asOf + ##class(BasketOdds.API.Lots).#DEFAULTMINDAYS
        set sql = "SELECT productId, "
            _ "SUM(CASE WHEN quantity > 0 AND CAST(expirationDate AS DATE) > ? THEN 1 ELSE 0 END), "
            _ "SUM(CASE WHEN quantity > 0 AND CAST(expirationDate AS DATE) < ? THEN 1 ELSE 0 END), "
            _ "SUM(CASE WHEN quantity > 0 AND CAST(expirationDate AS DATE) BETWEEN ? AND ? THEN 1 ELSE 0 END) "
            _ "FROM SC_Data.ProductInventory GROUP BY productId"
        set rs = ##class(%SQL.Statement).%ExecDirect(, sql, cutoff, asOf, asOf, cutoff)
        if rs.%SQLCODE < 0 {
            throw ##class(%Exception.SQL).CreateFromSQLCODE(rs.%SQLCODE, rs.%Message)
        }
        set errors = ""
        set totals = $listbuild(0, 0, 0)
        while rs.%Next() {
            set item = rs.%GetData(1)
            set want = $listbuild(+rs.%GetData(2), +rs.%GetData(3), +rs.%GetData(4))
            set answer = ##class(BasketOdds.API.Lots).Next(item)
            set got = $listbuild(answer.otherUsableLots + (answer.lot '= ""), 0, 0)
            set iter = answer.skipped.%GetIterator()
            while iter.%GetNext(, .lot) {
                if lot.reason = "expired" {
                    set $list(got, 2) = $list(got, 2) + 1
                } elseif lot.reason = "too soon to ship" {
                    set $list(got, 3) = $list(got, 3) + 1
                }
            }
            if got '= want {
                set errors = errors _ $listbuild(item _ " api " _ $listtostring(got, "/") _ " sql " _ $listtostring(want, "/"))
            }
            if (answer.lot '= "") && '..IsEarliest(item, answer.lot.lotId, cutoff) {
                set errors = errors _ $listbuild(item _ " chose " _ answer.lot.lotId _ ", not the earliest usable lot")
            }
            for i = 1:1:3 {
                set $list(totals, i) = $list(totals, i) + $list(got, i)
            }
        }
        // Picked from Friday, the default, the lot expiring Jan 4 passes (24 days); from Monday it is
        // too soon (21 days) and the next one leaves. Without asOf the answer carries both.
        set bare = ##class(BasketOdds.API.Lots).Next("PART004"), friday = bare.lot
        if '$isobject(friday) || (friday.lotId '= "7c6c1fec-05e8-4c04-864c-c1be8d6d942e") {
            set errors = errors _ $listbuild("PART004 from Friday should be lot 7c6c1fec (expires 2027-01-04)")
        }
        set part004 = ##class(BasketOdds.API.Lots).Next("PART004", shipDay).lot
        if '$isobject(bare.lotOnShipDay) || '$isobject(part004) || (bare.lotOnShipDay.lotId '= part004.lotId) {
            set errors = errors _ $listbuild("PART004 lotOnShipDay should be the lot asked for the shipping day")
        }
        if '$isobject(part004) || (part004.lotId '= "258f96f8-0007-4008-9ec4-00623a2778ea") {
            set errors = errors _ $listbuild("PART004 on the shipping day should be lot 258f96f8 (expires 2027-01-14)")
        }
        if $isobject(part004) && (part004.zone = "") {
            set errors = errors _ $listbuild("PART004 lot has no zone: the team would not know where to look")
        }
        // Picking with qty: one unit comes from the next lot; the whole first
        // lot plus one unit needs a second lot; the pick never exceeds a lot.
        if $isobject(part004) {
            set one = ##class(BasketOdds.API.Lots).Next("PART004", shipDay, , , 1)
            if (one.pick.%Size() '= 1) || (one.pick.%Get(0).lotId '= part004.lotId) || (one.pick.%Get(0).take '= 1) || (one.notCovered '= 0) {
                set errors = errors _ $listbuild("PART004 qty 1 should take 1 unit from lot 258f96f8")
            }
            set more = ##class(BasketOdds.API.Lots).Next("PART004", shipDay, , , part004.quantity + 1)
            if (more.pick.%Size() < 2) && (more.notCovered '= 1) {
                set errors = errors _ $listbuild("PART004 qty above the first lot should use a second lot or say what is not covered")
            }
            set iter = more.pick.%GetIterator()
            while iter.%GetNext(, .p) {
                set:p.take>p.quantity errors = errors _ $listbuild("PART004 pick takes " _ p.take _ " from a lot of " _ p.quantity)
            }
            // Negative test: a bad qty is refused.
            try {
                do ##class(BasketOdds.API.Lots).Next("PART004", , , , "0")
                set errors = errors _ $listbuild("qty 0 was accepted")
            } catch bad {
                set:'bad.%IsA("BasketOdds.API.Error") errors = errors _ $listbuild("qty 0 failed with " _ bad.DisplayString())
            }
        }
        write "Lots check: usable ", $list(totals, 1), ", expired ", $list(totals, 2),
            ", too soon ", $list(totals, 3), " (as of ", $zdate(asOf, 3), ")", !
        if errors '= "" {
            set sc = $$$ERROR($$$GeneralError, "Next-lot API differs from SQL: " _ $listtostring(errors, "; "))
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// True if no usable lot of the item expires before the chosen one.
ClassMethod IsEarliest(item As %String, lotId As %String, cutoff As %Date) As %Boolean
{
    set sql = "SELECT TOP 1 uid FROM SC_Data.ProductInventory "
        _ "WHERE productId = ? AND quantity > 0 AND CAST(expirationDate AS DATE) > ? "
        _ "ORDER BY expirationDate, uid"
    set rs = ##class(%SQL.Statement).%ExecDirect(, sql, item, cutoff)
    quit rs.%Next() && (rs.uid = lotId)
}

}
