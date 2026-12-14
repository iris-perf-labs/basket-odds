/// The option someone chose on an SCO issue analysis: which one, who, why, and what came of it.
/// One row per choice, kept when the choice is undone.
Class BasketOdds.Data.IssueChoice Extends %Persistent
{

Property issueUid As %String(MAXLEN = 80) [ Required ];

Property analysisId As %Integer;

/// Number and name of the option, as the SCO analysis lists them.
Property optionNumber As %Integer [ Required ];

Property optionName As %String(MAXLEN = 64);

Property note As %String(MAXLEN = 400);

Property chosenBy As %String(MAXLEN = 128);

Property chosenAt As %TimeStamp;

/// requested: SCO was told, the analysis is carrying it out; done; failed (result says why).
Property status As %String(MAXLEN = 12, VALUELIST = ",requested,done,failed") [ Required ];

/// What the choice did, in one line.
Property result As %String(MAXLEN = 500);

Index IssueIndex On issueUid;

}
