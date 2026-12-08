/// Open purchase lines to cut because the units would expire before use, latest finished run.
/// Read-only SQL view for Power BI and other BI tools (schema BasketOdds_BI).
Class BasketOdds.BI.LineCuts [ ClassType = view, CompileAfter = BasketOdds.Data.OddsRun, DdlAllowed, Owner = {_SYSTEM}, Not ProcedureBlock, SqlTableName = LineCuts, ViewQuery = {
    SELECT p.name AS Part, s.name AS Supplier, c.orderLineRef AS OrderLine, c.plannedDay AS Ships,
        c.units AS OnLine, c.cutUnits AS Cut, c.keepUnits AS Keep, c.value AS CutValue
      FROM BasketOdds_Data.BuyCut c
      LEFT JOIN SC_Data.Product p ON p.uid = c.partId
      LEFT JOIN SC_Data.Supplier s ON s.uid = c.supplierId
      WHERE c.oddsRun = (SELECT MAX(ID) FROM BasketOdds_Data.OddsRun WHERE seconds IS NOT NULL)
} ]
{

}
