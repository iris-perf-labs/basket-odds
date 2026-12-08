/// A run of consecutive hours in which a zone is above the "watch" limit of
/// the most sensitive stock it holds. Each spell is one SCO issue, written as
/// a corrective-action record: reading, limit, deviation, action, owner, check.
Class BasketOdds.Data.HumiditySpell Extends %Persistent
{

/// Same value as the SCO issue uid: HUM-{zone}-{yyyymmddhh of the first hour}.
Property uid As %String(MAXLEN = 64) [ Required ];

Property zoneCode As %String(MAXLEN = 16);

Property startHour As %TimeStamp;

Property endHour As %TimeStamp;

Property hours As %Integer;

Property peakHumidity As %Integer;

Property peakHour As %TimeStamp;

/// Watch or Critical (the worst hour of the spell).
Property riskLevel As %String(MAXLEN = 16);

/// The category that sets the limit (the most sensitive one in the zone).
Property limitCategory As %String(MAXLEN = 50);

Property warnAbove As %Integer;

Property criticalAbove As %Integer;

/// Lots and units of sensitive stock exposed during the spell.
Property lots As %Integer;

Property units As %Integer;

Property categories As %String(MAXLEN = 200);

Property action As %String(MAXLEN = 500);

Property owner As %String(MAXLEN = 100);

Property verification As %String(MAXLEN = 500);

/// Business date of the assessment that found the spell.
Property assessedAsOf As %Date;

/// Hours of the spell that are sensor readings; the rest are estimates.
Property measuredHours As %Integer;

Index UidIndex On uid [ Unique ];

}
