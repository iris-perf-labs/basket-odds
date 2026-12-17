/// The numbers the README, the articles and the video quote, pinned: on the contest dataset, with
/// the fixed seed and no decision taken yet, a build that gives other numbers fails here, so the
/// text and the app never drift apart. When a number changes on purpose, change it here and in
/// the README together.
Class BasketOdds.Setup.NumbersCheck
{

/// Number, value and how far it may be off (rounding of the sentence that quotes it).
XData Quoted [ MimeType = application/json ]
{
{
  "orders to ship Monday": [140, 0],
  "orders ready": [117, 0],
  "orders waiting": [23, 0],
  "units they miss": [50, 0],
  "deliveries that carry them": [9, 0],
  "chance enough of them are here": [1, 0.01],
  "baskets on time as things are": [5427, 1],
  "baskets on time with the purchases": [9527, 1],
  "baskets in the season": [10341, 0],
  "purchases suggested": [10, 0],
  "cost of the purchases": [79885, 1],
  "backtest error (Brier)": [0.180, 0.0005],
  "Brier of the usual on-time share": [0.269, 0.0005],
  "backtest questions": [3092, 0],
  "past mornings": [16, 0],
  "mean chance given 90% or more": [0.96, 0.005],
  "share of those on time": [0.97, 0.005],
  "parts asked: one delivery here by the next working day": [224, 0],
  "of those, it came": [224, 0],
  "mean chance, one delivery given 90% or more by then": [0.96, 0.005],
  "share of those that came": [0.89, 0.005],
  "pairs of one supplier that both missed": [0.061, 0.0005],
  "pairs of different suppliers that both missed": [0.062, 0.0005],
  "a part missed is rarer than": [0.013, 0.0005],
  "held out: mornings asked": [7, 0],
  "held out: Brier": [0.206, 0.0005],
  "held out: Brier of each supplier's share": [0.329, 0.0005],
  "held out: best single number": [0.238, 0.0005],
  "held out: parts asked": [80, 0],
  "held out: of those, it came": [80, 0],
  "held out: a part missed is rarer than": [0.037, 0.0005],
  "held out: mean chance, one truck given 90% or more": [0.96, 0.005],
  "held out: share of those that came": [0.84, 0.005]
}
}

ClassMethod Run() As %Status
{
    set sc = $$$OK
    try {
        &sql(SELECT COUNT(*) INTO :decided FROM BasketOdds_Data.Action WHERE status NOT IN ('cancelled', 'withdrawn'))
        &sql(SELECT COUNT(*) INTO :promised FROM BasketOdds_Data.Promise WHERE status <> 'cancelled')
        if decided || promised {
            write "Numbers check: skipped, ", decided, " decisions and ", promised, " promised orders change the day's numbers", !
            quit
        }
        set got = ..Numbers(), errors = ""
        set want = {}.%FromJSON(##class(%Dictionary.CompiledXData).%OpenId($classname() _ "||Quoted").Data), it = want.%GetIterator()
        while it.%GetNext(.name, .pair) {
            set n = got.%Get(name)
            if (n = "") || ($zabs(n - pair.%Get(0)) > pair.%Get(1)) { set errors = errors _ $listbuild(name _ " is " _ n _ ", the README says " _ pair.%Get(0)) }
        }
        // Negative test: the comparison does see a number that moved.
        if $zabs((got.%Get("orders ready") + 1) - want.%Get("orders ready").%Get(0)) <= want.%Get("orders ready").%Get(1) { set errors = errors _ $listbuild("a moved number was not caught") }
        if errors '= "" { $$$ThrowStatus($$$ERROR($$$GeneralError, "Quoted numbers moved: " _ $listtostring(errors, "; "))) }
        write "Numbers check: ", want.%Size(), " numbers quoted in the README are the ones this build gives", !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

/// The same numbers, read the way the app reads them.
ClassMethod Numbers() As %DynamicObject
{
    set out = {}, board = {}.%FromJSON(##class(BasketOdds.API.Board).Report()), wave = board.wave
    set (ready, wait, units) = 0, it = wave.orders.%GetIterator()
    while it.%GetNext(.i, .o) {
        if o.complete { set ready = ready + 1 } else {
            set wait = wait + 1, st = o.short.%GetIterator()
            while st.%GetNext(.j, .s) { set units = units + s.units }
        }
    }
    do out.%Set("orders to ship Monday", wave.orders.%Size()), out.%Set("orders ready", ready), out.%Set("orders waiting", wait)
    do out.%Set("units they miss", units), out.%Set("deliveries that carry them", wave.arrivals.%Size())
    if wave.enough.%Size() { do out.%Set("chance enough of them are here", wave.enough.%Get(0).chance) }
    set buy = ##class(BasketOdds.API.Buy).Report("")
    do out.%Set("baskets on time as things are", buy.check.now.basketsOnTime), out.%Set("baskets on time with the purchases", buy.check.withBuys.basketsOnTime)
    do out.%Set("purchases suggested", buy.buy.%Size()), out.%Set("cost of the purchases", buy.check.buyValue)
    // As on the screens: the open store orders plus the part of the demand plan not ordered yet.
    set baskets = board.summary.planBaskets, it = board.orders.%GetIterator()
    while it.%GetNext(.i, .o) { set baskets = baskets + o.baskets }
    do out.%Set("baskets in the season", baskets)
    set b = ##class(BasketOdds.API.Backtest).Report()
    do out.%Set("backtest error (Brier)", b.brier), out.%Set("Brier of the usual on-time share", b.brierSupplierShare)
    do out.%Set("backtest questions", b.questions), out.%Set("past mornings", b.cutoffs)
    set (n, said, came) = 0, it = b.bands.%GetIterator()
    while it.%GetNext(.i, .x) { if x.from >= 0.9 { set n = n + x.points, said = said + (x.meanChance * x.points), came = came + (x.cameTrue * x.points) } }
    if n { do out.%Set("mean chance given 90% or more", said / n), out.%Set("share of those on time", came / n) }
    set n = b.nextWorkingDay
    do out.%Set("parts asked: one delivery here by the next working day", n.anyOfPart.questions)
    do out.%Set("of those, it came", $fnumber(n.anyOfPart.cameTrue * n.anyOfPart.questions, "", 0))
    do out.%Set("mean chance, one delivery given 90% or more by then", n.sure.meanChance), out.%Set("share of those that came", n.sure.cameTrue)
    do out.%Set("pairs of one supplier that both missed", n.sameSupplier.bothMissed), out.%Set("pairs of different suppliers that both missed", n.sameSupplier.otherBothMissed)
    do out.%Set("a part missed is rarer than", n.anyOfPart.missUpTo)
    set h = b.heldOut
    do out.%Set("held out: mornings asked", h.cutoffs), out.%Set("held out: Brier", h.brier)
    do out.%Set("held out: Brier of each supplier's share", h.brierSupplierShare), out.%Set("held out: best single number", h.brierHindsight)
    do out.%Set("held out: parts asked", h.anyOfPart.questions), out.%Set("held out: of those, it came", $fnumber(h.anyOfPart.cameTrue * h.anyOfPart.questions, "", 0))
    do out.%Set("held out: a part missed is rarer than", h.anyOfPart.missUpTo)
    do out.%Set("held out: mean chance, one truck given 90% or more", h.nextDaySure.meanChance), out.%Set("held out: share of those that came", h.nextDaySure.cameTrue)
    quit out
}

}
