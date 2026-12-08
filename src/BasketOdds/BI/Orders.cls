/// Store orders with their chance to ship on the committed day, latest finished run.
/// Read-only SQL view for Power BI and other BI tools (schema BasketOdds_BI).
Class BasketOdds.BI.Orders [ ClassType = view, CompileAfter = BasketOdds.Data.OddsRun, DdlAllowed, Owner = {_SYSTEM}, Not ProcedureBlock, SqlTableName = Orders, ViewQuery = {
    SELECT o.orderUid AS OrderId, c.name AS Customer, o.committedShip AS CommittedShip, o.baskets AS Baskets,
        o.alreadyLate AS AlreadyLate, o.pOnTime AS ChanceOnTime,
        CASE WHEN o.alreadyLate = 1 THEN 'Late' WHEN o.pOnTime >= 0.9 THEN 'Safe' WHEN o.pOnTime >= 0.5 THEN 'At risk' ELSE 'Unlikely' END AS ChanceBand,
        o.shipP50 AS LikelyShip, o.shipP90 AS ShipBy90, p.name AS HeldBy, o.pBlocked AS HeldByShare
      FROM BasketOdds_Data.OrderOdds o
      LEFT JOIN SC_Data.Customer c ON c.uid = o.customerId
      LEFT JOIN SC_Data.Product p ON p.uid = o.blockingPart
      WHERE o.oddsRun = (SELECT MAX(ID) FROM BasketOdds_Data.OddsRun WHERE seconds IS NOT NULL)
} ]
{

}
