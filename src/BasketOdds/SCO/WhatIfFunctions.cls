/// Functions for the rule BasketOdds.SCO.WhatIfRule (a rule calls functions of a function set).
Class BasketOdds.SCO.WhatIfFunctions Extends Ens.Rule.FunctionSet
{

/// "A", "B" or "equal", as SCO's scenario analysis expects. The options carry the impact rule names.
ClassMethod WhatIfBetter(a As %DynamicObject, b As %DynamicObject) As %String
{
    if +a.UnitsShort '= +b.UnitsShort { quit $select(+a.UnitsShort < +b.UnitsShort: "A", 1: "B") }
    if +a.PurchaseCost '= +b.PurchaseCost { quit $select(+a.PurchaseCost < +b.PurchaseCost: "A", 1: "B") }
    if +a.Steps '= +b.Steps { quit $select(+a.Steps < +b.Steps: "A", 1: "B") }
    quit "equal"
}

}
