/// Chance that an accepted store order ships by its committed ship date.
Class BasketOdds.Data.OrderOdds Extends %Persistent
{

Property oddsRun As %Integer [ Required ];

Property orderUid As %String(MAXLEN = 64) [ Required ];

Property customerId As %String(MAXLEN = 64);

Property committedShip As %Date;

Property baskets As %Integer;

/// The committed ship date was already past on the business date.
Property alreadyLate As %Boolean;

/// Chance that every part of the order is in the warehouse by the committed date.
Property pParts As %Numeric(SCALE = 3);

/// Chance that it ships by the committed date (parts and usual handling).
Property pOnTime As %Numeric(SCALE = 3);

Property shipP50 As %Date;

Property shipP90 As %Date;

/// The part that most often holds the order back, and how often.
Property blockingPart As %String(MAXLEN = 32);

Property pBlocked As %Numeric(SCALE = 3);

Index RunOrder On (oddsRun, orderUid) [ Unique ];

}
