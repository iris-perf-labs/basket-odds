/// Saved basket goals and their last daily check.
/// Read-only SQL view for Power BI and other BI tools (schema BasketOdds_BI).
Class BasketOdds.BI.Goals [ ClassType = view, CompileAfter = BasketOdds.Data.OddsRun, DdlAllowed, Owner = {_SYSTEM}, Not ProcedureBlock, SqlTableName = Goals, ViewQuery = {
    SELECT g.uid AS GoalId, p.name AS Basket, g.baskets AS Baskets, g.due AS Due, g.status AS Status,
        g.chance AS Chance, g.mostWith90 AS CountOn, g.checkedAsOf AS CheckedAsOf, g.note AS Note
      FROM BasketOdds_Data.Goal g
      LEFT JOIN SC_Data.Product p ON p.uid = g.productId
} ]
{

}
