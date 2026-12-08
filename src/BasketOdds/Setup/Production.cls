/// Adds the Basket Odds hosts to the SCO production (SC.Core.BP.SCDefaultProduction)
/// with the production object API, never by recompiling SCO's production class.
Class BasketOdds.Setup.Production
{

Parameter PRODUCTION = "SC.Core.BP.SCDefaultProduction";

/// Process first, service last, so no message arrives before its target exists.
ClassMethod Install() As %Status
{
    set sc = $$$OK
    try {
        set prod = ##class(Ens.Config.Production).%OpenId(..#PRODUCTION, , .sc)
        $$$ThrowOnError(sc)
        do ..Item(prod, "BasketOdds.DI.BP.WeatherProcess", "BasketOdds.DI.BP.WeatherProcess", "Weather Data Integration: map and save one hour", 4)
        do ..Item(prod, ##class(BasketOdds.SCO.AnalysisContext).#ITEM, "BasketOdds.SCO.AnalysisProcess", "Issue analysis: one-line recommendation for the issues Basket Odds raises", 1)
        do ..Item(prod, "BasketOdds.DI.BS.WeatherFileService", "BasketOdds.DI.BS.WeatherFileService", "Weather Data Integration: read CSV files from the weather inbox", 1)
        $$$ThrowOnError(prod.%Save())
        if ##class(Ens.Director).IsProductionRunning() {
            $$$ThrowOnError(##class(Ens.Director).UpdateProduction(30))
        }
        write "Production: weather pipeline and issue analysis registered on ", ..#PRODUCTION, !
    } catch ex {
        set sc = ex.AsStatus()
    }
    quit sc
}

ClassMethod Item(prod As Ens.Config.Production, name As %String, class As %String, comment As %String, poolSize As %Integer)
{
    set item = ""
    for i = 1:1:prod.Items.Count() {
        if prod.Items.GetAt(i).Name = name {
            set item = prod.Items.GetAt(i)
            quit
        }
    }
    if item = "" {
        set item = ##class(Ens.Config.Item).%New()
        set item.Name = name
        do prod.Items.Insert(item)
    }
    set item.ClassName = class
    set item.Comment = comment
    set item.PoolSize = poolSize
    set item.Enabled = 1
}

/// Waits until the pipeline has saved at least minRows weather hours since
/// the given time, so a re-run waits for the new file, not the old rows.
ClassMethod WaitForWeather(minRows As %Integer, since As %TimeStamp, seconds As %Integer = 600) As %Status
{
    for i = 1:1:seconds {
        &sql(SELECT COUNT(*) INTO :n FROM BasketOdds_Data.WeatherHour WHERE loadedAt >= :since)
        quit:n>=minRows
        hang 1
    }
    if n < minRows {
        quit $$$ERROR($$$GeneralError, "Weather pipeline loaded " _ n _ " of " _ minRows _ " hours in " _ seconds _ " s; see the production Event Log")
    }
    write "Weather: ", n, " hours loaded by the Data Integration pipeline", !
    quit $$$OK
}

}
