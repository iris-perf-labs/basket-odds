/// One run of the odds engine (BasketOdds.Engine.Odds): when, with which
/// settings, and the headline numbers. Every result row points to its run.
Class BasketOdds.Data.OddsRun Extends %Persistent
{

Property asOf As %Date;

Property horizon As %Date;

Property runs As %Integer;

Property optionRuns As %Integer;

Property seed As %Integer;

/// EDD (earliest committed ship date first) or FCFS (first placed first).
Property allocationRule As %String(MAXLEN = 8);

Property mrslDays As %Integer;

Property startedAt As %TimeStamp;

Property seconds As %Numeric(SCALE = 1);

Property openOrders As %Integer;

Property alreadyLate As %Integer;

Property ordersOnTimeMean As %Numeric(SCALE = 1);

Property ordersOnTimeP10 As %Integer;

Property ordersOnTimeP90 As %Integer;

Property planBaskets As %Integer;

Property planOnTimeMean As %Numeric(SCALE = 1);

Property planLateMean As %Numeric(SCALE = 1);

Property planNeverMean As %Numeric(SCALE = 1);

/// Shelf-life loss in US dollars: expired now, under the 21-day rule now,
/// and projected to expire unused by the horizon (BasketOdds.Data.ShelfLoss).
Property shelfExpiredValue As %Numeric(SCALE = 2);

Property shelfUnder21Value As %Numeric(SCALE = 2);

Property shelfProjectedValue As %Numeric(SCALE = 2);

/// Buy plan (BuyLine, BuyCut) checked in the full simulation with optionRuns
/// futures: {"now", "withBuys", "withCuts", "withBoth"} each with orders and
/// baskets on time and shelf-life loss in US dollars, plus buyValue, cutValue
/// and newPurchasesExpired.
Property buyCheck As %String(MAXLEN = 2000);

}
