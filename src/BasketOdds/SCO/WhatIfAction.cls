/// Call action of SCO's scenario analysis of a shortage: SCO calls it when a run is resolved with the
/// option Sam chose. The app has already done what the option says (SCO.Choice.Do: the call is logged,
/// the purchase order is in SCO), so this only tells SCO the run's action succeeded.
Class BasketOdds.SCO.WhatIfAction Extends Ens.BusinessProcess
{

Method OnRequest(request As SC.Core.BP.Message.CallActionRequest, Output response As Ens.Response) As %Status
{
    quit ##class(SC.Core.Analytics.SAM.API.ScenarioAnalysisApiImpl).CallActionStatus(request.scenarioAnalysisId, $$$OK,
        "Done by Basket Odds when the option was chosen (" _ request.transformationRuleName _ ")")
}

}
