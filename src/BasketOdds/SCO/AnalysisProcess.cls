/// Issue analysis for the problems Basket Odds raises in SCO: late supplier,
/// promised order at risk, humidity. SCO's router sends one IssueAnalysisRequest per
/// analysis; the tree below asks its questions from the newest Basket Odds
/// numbers and leaves a one-line recommendation on SCO's analysis row.
/// Same shape as the SCO Workbench issue-analysis processes, so it shows as a
/// decision tree in the Management Portal BPL viewer.
Class BasketOdds.SCO.AnalysisProcess Extends Ens.BusinessProcessBPL [ ClassType = persistent, DependsOn = BasketOdds.SCO.AnalysisContext ]
{

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='SC.Core.BP.Message.IssueAnalysisRequest' response='Ens.Response' contextsuperclass='BasketOdds.SCO.AnalysisContext' layout='automatic'>
<sequence>
<scope name='Analyse a Basket Odds issue'>
  <code name='Load issue, analysis and Basket Odds numbers'><![CDATA[ do context.Load(request) ]]></code>
  <switch name='Which problem?'>
    <case name='Late supplier' condition='context.kind = "supplier"'>
      <code name='Ask: the delay puts baskets at risk?'><![CDATA[ do context.Ask("atRisk") ]]></code>
      <switch name='Baskets at risk?'>
        <case name='No' condition='context.answer = "no"'>
          <code name='Recommend: track the new date'><![CDATA[ do context.Recommend("track") ]]></code>
        </case>
        <default name='Yes'>
          <code name='Ask: delivering on the ETA saves baskets?'><![CDATA[ do context.Ask("onTimeHelps") ]]></code>
          <switch name='On time saves baskets?'>
            <case name='Yes' condition='context.answer = "yes"'>
              <code name='Recommend: ask the supplier to hold the ETA'><![CDATA[ do context.Recommend("onTime") ]]></code>
            </case>
            <default name='No'>
              <code name='Recommend: buy per the buy plan'><![CDATA[ do context.Recommend("buyElsewhere") ]]></code>
            </default>
          </switch>
        </default>
      </switch>
    </case>
    <case name='Promised order at risk' condition='context.kind = "order"'>
      <code name='Ask: 90% chance or more?'><![CDATA[ do context.Ask("onTrack") ]]></code>
      <switch name='On track?'>
        <case name='Yes' condition='context.answer = "yes"'>
          <code name='Recommend: no action'><![CDATA[ do context.Recommend("keep") ]]></code>
        </case>
        <default name='No'>
          <code name='Ask: still time to order the missing part?'><![CDATA[ do context.Ask("canMakeIt") ]]></code>
          <switch name='Time to order?'>
            <case name='Yes' condition='context.answer = "yes"'>
              <code name='Recommend: what to buy and by when'><![CDATA[ do context.Recommend("act") ]]></code>
            </case>
            <default name='No'>
              <code name='Recommend: move the date or take fewer baskets'><![CDATA[ do context.Recommend("lower") ]]></code>
            </default>
          </switch>
        </default>
      </switch>
    </case>
    <case name='Humidity' condition='context.kind = "humidity"'>
      <code name='Ask: above the act limit?'><![CDATA[ do context.Ask("critical") ]]></code>
      <switch name='Critical?'>
        <case name='Yes' condition='context.answer = "yes"'>
          <code name='Recommend: protect the lots'><![CDATA[ do context.Recommend("protect") ]]></code>
        </case>
        <default name='No'>
          <code name='Recommend: watch the zone'><![CDATA[ do context.Recommend("watch") ]]></code>
        </default>
      </switch>
    </case>
    <default name='Other'>
      <code name='Recommend: review manually'><![CDATA[ do context.Recommend("other") ]]></code>
    </default>
  </switch>
  <code name='Save recommendation'><![CDATA[ do context.Finalise() ]]></code>
  <faulthandlers>
    <catchall name='Record failure'>
      <code name='Mark analysis failed'><![CDATA[ do context.Fail() ]]></code>
    </catchall>
  </faulthandlers>
</scope>
</sequence>
</process>
}

}
