/// Store orders as of the business date, one fact per sales order.
/// The built-in SalesOrderCube judges lateness with the real clock, so its
/// late count drifts from day to day. This cube uses the business date and the
/// same open-order rule as the odds run: status Open or PartialShip and some
/// line still has baskets left to ship.
Class BasketOdds.Cube.SalesOrders Extends %DeepSee.CubeDefinition [ DependsOn = BasketOdds.Cube.Fn, ProcedureBlock ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="BOSalesOrders" displayName="Store orders (Basket Odds)" sourceClass="SC.Data.SalesOrder" countMeasureName="%COUNT" disabled="false">
  <dimension name="timing" displayName="Ship timing" hasAll="false" type="data">
    <hierarchy name="H1">
      <level name="status" displayName="Ship timing" sourceExpression="##class(BasketOdds.Cube.Fn).Label(##class(BasketOdds.Cube.Fn).OrderTiming(%source.uid,%source.orderStatus,%source.committedShipDate))"/>
    </hierarchy>
  </dimension>
  <dimension name="open" displayName="Open" hasAll="false" type="data">
    <hierarchy name="H1">
      <level name="isOpen" displayName="Open" sourceExpression="$select(##class(BasketOdds.Cube.Fn).IsOpen(%source.uid,%source.orderStatus):&quot;Yes&quot;,1:&quot;No&quot;)"/>
    </hierarchy>
  </dimension>
  <dimension name="customer" displayName="Customer" hasAll="false" type="data">
    <hierarchy name="H1">
      <level name="name" displayName="Customer" sourceExpression="##class(SC.Core.Util.CubeUtil).getCustomerName(%source.customerId)"/>
    </hierarchy>
  </dimension>
  <measure name="baskets" displayName="Baskets left to ship" sourceExpression="##class(BasketOdds.Cube.Fn).OpenBaskets(%source.uid,%source.orderStatus)" aggregate="SUM" type="integer"/>
  <measure name="value" displayName="Order value" sourceProperty="orderValue" aggregate="SUM" type="number"/>
</cube>
}

}
