/// Settings shared by every part of Basket Odds.
Class BasketOdds.Config
{

/// The contest data is a snapshot taken on Friday, December 11, 2026, and the
/// organizers asked to treat that day as "today". Every calculation reads the
/// business date from here and never from the real clock, so the numbers are
/// the same on the day we test and in the week the judges run the app.
Parameter DEFAULTASOF = "2026-12-11";

/// Business "today" as a $horolog day number.
ClassMethod AsOf() As %Date
{
    quit $zdateh($get(^BasketOdds.Config("asOf"), ..#DEFAULTASOF), 3)
}

/// Business "today" as YYYY-MM-DD.
ClassMethod AsOfText() As %String
{
    quit $zdate(..AsOf(), 3)
}

/// Last day the odds look at: the end of the holiday season in the demand plan.
Parameter DEFAULTHORIZON = "2027-01-31";

ClassMethod Horizon() As %Date
{
    quit $zdateh($get(^BasketOdds.Config("horizon"), ..#DEFAULTHORIZON), 3)
}

/// Simulated futures for the odds, and for each "ask the supplier" option.
/// Fixed seed: the same data gives the same numbers on every machine.
ClassMethod Runs() As %Integer
{
    quit +$get(^BasketOdds.Config("runs"), 500)
}

ClassMethod OptionRuns() As %Integer
{
    quit +$get(^BasketOdds.Config("optionRuns"), 100)
}

ClassMethod Seed() As %Integer
{
    quit +$get(^BasketOdds.Config("seed"), 20261211)
}

/// Public demo only: the daily task starts the demo day over first, so every visitor finds the
/// same clean day. Off by default: on your own machine nothing you decided is undone at night.
/// Turn it on with: do ##class(BasketOdds.Config).SetDemoReset(1)
ClassMethod DemoReset() As %Boolean
{
    quit ''$get(^BasketOdds.Config("demoReset"), 0)
}

ClassMethod SetDemoReset(on As %Boolean = 1) As %Status
{
    set ^BasketOdds.Config("demoReset") = ''on
    quit $$$OK
}

/// Changes the business date (YYYY-MM-DD). Cubes must be rebuilt afterwards.
ClassMethod SetAsOf(date As %String) As %Status
{
    set day = $zdateh(date, 3, , , , , , , "")
    if day = "" {
        quit $$$ERROR($$$GeneralError, "Invalid date, use YYYY-MM-DD: " _ date)
    }
    set ^BasketOdds.Config("asOf") = $zdate(day, 3)
    quit $$$OK
}

}
