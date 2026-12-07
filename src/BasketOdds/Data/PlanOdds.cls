/// Demand plan still open for one product and week (plan minus orders already
/// placed), and how much of it the parts on hand and on the way can cover.
Class BasketOdds.Data.PlanOdds Extends %Persistent
{

Property oddsRun As %Integer [ Required ];

Property productId As %String(MAXLEN = 32) [ Required ];

Property weekStart As %Date [ Required ];

Property planned As %Integer;

/// Baskets ready by their day: average and the 10% / 90% range.
Property onTimeMean As %Numeric(SCALE = 1);

Property onTimeP10 As %Integer;

Property onTimeP90 As %Integer;

/// Baskets ready after their day, and baskets with no parts before the horizon.
Property lateMean As %Numeric(SCALE = 1);

Property neverMean As %Numeric(SCALE = 1);

Property shortPart As %String(MAXLEN = 32);

Index RunProductWeek On (oddsRun, productId, weekStart) [ Unique ];

}
