/// Purchases to place: what, from whom, order by, arrives by, latest finished run.
/// Read-only SQL view for Power BI and other BI tools (schema BasketOdds_BI).
Class BasketOdds.BI.BuyPlan [ ClassType = view, CompileAfter = BasketOdds.Data.OddsRun, DdlAllowed, Owner = {_SYSTEM}, Not ProcedureBlock, SqlTableName = BuyPlan, ViewQuery = {
    SELECT p.name AS Part, s.name AS Supplier, b.lineNo AS Purchase, b.orderBy AS OrderBy, b.arriveBy AS ArriveBy,
        b.needDay AS NeededFrom, b.coversTo AS CoversTo, b.units AS Units, b.unitsTypical AS UnitsTypical,
        b.leadDaysP90 AS LeadDays90, b.unitCost AS UnitCost, b.value AS OrderValue
      FROM BasketOdds_Data.BuyLine b
      LEFT JOIN SC_Data.Product p ON p.uid = b.partId
      LEFT JOIN SC_Data.Supplier s ON s.uid = b.supplierId
      WHERE b.oddsRun = (SELECT MAX(ID) FROM BasketOdds_Data.OddsRun WHERE seconds IS NOT NULL)
} ]
{

}
