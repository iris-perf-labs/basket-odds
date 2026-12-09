/// Store orders promised through Basket Odds and their last daily check.
/// Read-only SQL view for Power BI and other BI tools (schema BasketOdds_BI).
Class BasketOdds.BI.Promises [ ClassType = view, CompileAfter = BasketOdds.Data.OddsRun, DdlAllowed, Owner = {_SYSTEM}, Not ProcedureBlock, SqlTableName = PromisedOrders, ViewQuery = {
    SELECT pr.uid AS OrderId, c.name AS Store, p.name AS Basket, pr.baskets AS Baskets, pr.due AS CommittedShip,
        pr.status AS Status, pr.chanceAtPromise AS ChanceAtPromise, pr.chance AS Chance, pr.chanceShips AS ChanceShips,
        pr.blockingPart AS BlockingPart, pr.baskets * pr.unitPrice AS OrderValue, pr.purchases AS Purchases,
        pr.checkedAsOf AS CheckedAsOf, pr.createdBy AS PromisedBy, pr.createdAt AS PromisedAt, pr.note AS Note
      FROM BasketOdds_Data.Promise pr
      LEFT JOIN SC_Data.Product p ON p.uid = pr.productId
      LEFT JOIN SC_Data.Customer c ON c.uid = pr.customerId
} ]
{

}
