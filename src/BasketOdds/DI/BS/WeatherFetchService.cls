/// Weather Data Integration, entry point: the morning run (and the installer) hands it a
/// WeatherFetch, and it asks the Open-Meteo operation, so the external call shows in the
/// production's message trace. No adapter: called through Ens.Director.CreateBusinessService.
Class BasketOdds.DI.BS.WeatherFetchService Extends Ens.BusinessService
{

Parameter TARGET = "BasketOdds.DI.BO.OpenMeteoOperation";

Method OnProcessInput(pInput As BasketOdds.DI.Message.WeatherFetch, Output pOutput As BasketOdds.DI.Message.WeatherFetched) As %Status
{
    quit ..SendRequestSync(..#TARGET, pInput, .pOutput, 120)
}

}
