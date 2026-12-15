/// Supplier delivery performance, one fact per supply shipment.
/// The built-in SupplyShipmentCube compares shipments still in transit with the
/// real clock, so its numbers change from day to day. This cube uses the
/// business date (BasketOdds.Config) instead.
Class BasketOdds.Cube.SupplierDelivery Extends %DeepSee.CubeDefinition [ DependsOn = SC.Data.SupplyShipment, ProcedureBlock ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="BOSupplierDelivery" displayName="Supplier delivery (Basket Odds)" sourceClass="SC.Data.SupplyShipment" countMeasureName="%COUNT" disabled="false">
  <dimension name="supplier" displayName="Supplier" hasAll="false" type="data">
    <hierarchy name="H1">
      <level name="name" displayName="Supplier" sourceExpression="##class(SC.Core.Util.CubeUtil).getSupplierName(%source.supplierId)"/>
    </hierarchy>
  </dimension>
  <dimension name="delivery" displayName="Delivered or open" hasAll="false" type="data">
    <hierarchy name="H1">
      <level name="status" displayName="Delivery" sourceExpression="##class(BasketOdds.Cube.Fn).Delivery(%source.actualTimeOfArrival)"/>
    </hierarchy>
  </dimension>
  <dimension name="vsRequested" displayName="Arrival vs requested date" hasAll="false" type="data">
    <hierarchy name="H1">
      <level name="status" displayName="Arrival vs requested" sourceExpression="##class(BasketOdds.Cube.Fn).Arrival(%source.requestedTimeOfArrival,%source.actualTimeOfArrival)"/>
    </hierarchy>
  </dimension>
  <dimension name="vsCommitted" displayName="Arrival vs committed date" hasAll="false" type="data">
    <hierarchy name="H1">
      <level name="status" displayName="Arrival vs committed" sourceExpression="##class(BasketOdds.Cube.Fn).Arrival(%source.committedTimeOfArrival,%source.actualTimeOfArrival)"/>
    </hierarchy>
  </dimension>
  <dimension name="arrivalDate" displayName="Arrival date" type="time" sourceProperty="actualTimeOfArrival" hasAll="false">
    <hierarchy name="H1">
      <level name="MonthYear" displayName="Month" timeFunction="MonthYear"/>
      <level name="DayMonthYear" displayName="Day" timeFunction="DayMonthYear"/>
    </hierarchy>
  </dimension>
  <measure name="daysLateRequested" displayName="Days late vs requested (avg)" sourceExpression="##class(BasketOdds.Cube.Fn).DaysLate(%source.requestedTimeOfArrival,%source.actualTimeOfArrival)" aggregate="AVG" type="number"/>
  <measure name="daysLateCommitted" displayName="Days late vs committed (avg)" sourceExpression="##class(BasketOdds.Cube.Fn).DaysLate(%source.committedTimeOfArrival,%source.actualTimeOfArrival)" aggregate="AVG" type="number"/>
  <!-- SCO's issue KPIs read the facts through a listing: one issue per delivery (KPIs.cls, LateDeliveries). -->
  <listing name="Shipments" fieldList="uid, supplierId, committedTimeOfArrival, estimatedTimeOfArrival, actualTimeOfArrival"/>
</cube>
}

}
