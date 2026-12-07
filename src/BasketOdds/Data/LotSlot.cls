/// Where a stock lot sits in the warehouse (slotting). Our own data: the
/// contest dataset only says every lot is at LOC-WARE-001. Moving a lot to
/// another zone is one of the actions Sam can approve.
Class BasketOdds.Data.LotSlot Extends %Persistent
{

/// uid of the SC.Data.ProductInventory row (the lot).
Property lotUid As %String(MAXLEN = 64) [ Required ];

Property zoneCode As %String(MAXLEN = 16) [ Required ];

/// Why the lot is here: "default for Cookies" or the approved action id.
Property reason As %String(MAXLEN = 200);

Index LotIndex On lotUid [ Unique ];

}
