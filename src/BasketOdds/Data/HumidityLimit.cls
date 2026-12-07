/// Relative humidity limits per product category, with the source we used.
/// The contest gives no threshold, so these are our choice and a setting.
Class BasketOdds.Data.HumidityLimit Extends %Persistent
{

/// Product category as in SC.Data.Product (Cookies, Candy, Chocolate, ...).
Property category As %String(MAXLEN = 50) [ Required ];

/// Above this relative humidity (percent) the zone is "watch".
Property warnAbove As %Integer;

/// Above this relative humidity (percent) the zone is "act now".
Property criticalAbove As %Integer;

Property source As %String(MAXLEN = 300);

Property note As %String(MAXLEN = 500);

Index CategoryIndex On category [ Unique ];

}
