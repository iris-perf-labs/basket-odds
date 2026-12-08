/// Stock value lost to shelf life per item: expired, under 21 days, expiring unused by the horizon, latest finished run.
/// Read-only SQL view for Power BI and other BI tools (schema BasketOdds_BI).
Class BasketOdds.BI.ShelfLoss [ ClassType = view, CompileAfter = BasketOdds.Data.OddsRun, DdlAllowed, Owner = {_SYSTEM}, Not ProcedureBlock, SqlTableName = ShelfLoss, ViewQuery = {
    SELECT p.name AS Item, l.unitCost AS UnitCost, l.expiredUnits AS ExpiredUnits, l.expiredValue AS ExpiredValue,
        l.under21Units AS Under21Units, l.under21Value AS Under21Value, l.usableUnits AS UsableUnits,
        l.projectedExpiredUnits AS ExpiresUnusedUnits, l.projectedExpiredValue AS ExpiresUnusedValue
      FROM BasketOdds_Data.ShelfLoss l
      LEFT JOIN SC_Data.Product p ON p.uid = l.partId
      WHERE l.oddsRun = (SELECT MAX(ID) FROM BasketOdds_Data.OddsRun WHERE seconds IS NOT NULL)
} ]
{

}
