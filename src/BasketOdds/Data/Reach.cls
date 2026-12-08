/// The goal simulator's table of one odds run: for every basket and day, how many baskets the
/// parts on hand and on the way can build after accepted orders (21 quantiles over the futures),
/// and per part the fastest supplier. Written by BasketOdds.Engine.Reach, read by GET /reach.
Class BasketOdds.Data.Reach Extends %Persistent
{

Property oddsRun As %Integer [ Required ];

Property runs As %Integer;

Property seconds As %Numeric(SCALE = 1);

/// JSON written by src/python/basketodds/reach.py
Property body As %Stream.GlobalCharacter;

Index Run On oddsRun [ Unique ];

}
