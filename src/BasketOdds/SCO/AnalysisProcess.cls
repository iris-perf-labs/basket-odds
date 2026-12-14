/// Issue analysis for the problems Basket Odds raises in SCO: late supplier, store orders that
/// wait for a part, promised order at risk, humidity. SCO's router sends one IssueAnalysisRequest per
/// analysis; the tree below asks its questions from the newest Basket Odds
/// numbers and leaves a one-line recommendation on SCO's analysis row. For a late
/// supplier or a humid zone the process then waits for the planner to choose one of
/// the options, carries that option out and tells SCO, which closes the issue.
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
      <code name='Ask: late baskets wait for it?'><![CDATA[ do context.Ask("atRisk") ]]></code>
      <switch name='Late baskets?'>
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
    <case name='Store orders wait for a part' condition='context.kind = "shortage"'>
      <code name='Ask: is a delivery likely to bring it in time?'><![CDATA[ do context.Ask("comingInTime") ]]></code>
      <switch name='Coming in time?'>
        <case name='Yes' condition='context.answer = "yes"'>
          <code name='Recommend: call the latest delivery first'><![CDATA[ do context.Recommend("callFirst") ]]></code>
        </case>
        <default name='No'>
          <code name='Recommend: buy a backup'><![CDATA[ do context.Recommend("buyBackup") ]]></code>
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
  <code name='Save recommendation and options'><![CDATA[ do context.Finalise() ]]></code>
  <if name='Is there a choice to make?' condition='context.waiting'>
    <true>
      <call name='Ask the planner to choose' target='Basket Odds Planner Choice' async='1'>
        <request type='EnsLib.Workflow.TaskRequest'>
          <assign property='callrequest.%Subject' value='context.taskSubject' action='set' />
          <assign property='callrequest.%Message' value='context.taskMessage' action='set' />
          <assign property='callrequest.%Actions' value='context.taskActions' action='set' />
        </request>
        <response type='EnsLib.Workflow.TaskResponse'>
          <assign property='context.choice' value='callresponse.%Action' action='set' />
          <assign property='context.chosenBy' value='callresponse.%UserName' action='set' />
        </response>
      </call>
      <sync name='Wait for the choice' calls='Ask the planner to choose' type='all' />
      <code name='Carry out the choice and report to SCO'><![CDATA[ do context.CarryOut() ]]></code>
    </true>
  </if>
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
