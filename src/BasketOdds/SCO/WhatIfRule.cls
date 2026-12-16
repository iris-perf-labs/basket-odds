/// Recommendation of SCO's scenario analysis of a shortage (BasketOdds.SCO.WhatIf): fewer units short on
/// the shipping day, then less money on new purchases, then less for Sam to do. SCO compares the options two at a time.
Class BasketOdds.SCO.WhatIfRule Extends Ens.Rule.Definition
{

Parameter RULECONTEXT = "SC.Core.BP.Message.ComparatorContext";

XData RuleDefinition [ XMLNamespace = "http://www.intersystems.com/rule" ]
{
<ruleDefinition alias="" context="SC.Core.BP.Message.ComparatorContext" production="">
<ruleSet name="" effectiveBegin="" effectiveEnd="">
<rule name="fewerShortThenCheaper" disabled="false">
<when condition="1">
<return>WhatIfBetter(optionA,optionB)</return>
</when>
</rule>
</ruleSet>
</ruleDefinition>
}

}
