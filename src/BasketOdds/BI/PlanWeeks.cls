/// Demand plan baskets per product and week: on time, late, never (no parts), latest finished run.
/// Read-only SQL view for Power BI and other BI tools (schema BasketOdds_BI).
Class BasketOdds.BI.PlanWeeks [ ClassType = view, CompileAfter = BasketOdds.Data.OddsRun, DdlAllowed, Owner = {_SYSTEM}, Not ProcedureBlock, SqlTableName = PlanWeeks, ViewQuery = {
    SELECT p.name AS Basket, w.weekStart AS WeekStart, w.planned AS Planned, w.onTimeMean AS OnTime,
        w.lateMean AS Late, w.neverMean AS NoParts, s.name AS ShortPart
      FROM BasketOdds_Data.PlanOdds w
      LEFT JOIN SC_Data.Product p ON p.uid = w.productId
      LEFT JOIN SC_Data.Product s ON s.uid = w.shortPart
      WHERE w.oddsRun = (SELECT MAX(ID) FROM BasketOdds_Data.OddsRun WHERE seconds IS NOT NULL)
} ]
{

}
