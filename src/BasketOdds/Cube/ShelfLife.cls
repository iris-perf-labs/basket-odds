/// Stock on hand by shelf life, as of the business date, in units. Feeds the
/// shelf-life KPI: the share of units that can no longer ship to a store.
/// Same rule as the next-lot API and the shelf-life report: a lot ships to a
/// store only if it expires more than 21 days after the business date.
Class BasketOdds.Cube.ShelfLife Extends %DeepSee.CubeDefinition [ DependsOn = BasketOdds.Cube.Fn, ProcedureBlock ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="BOShelfLife" displayName="Stock by shelf life (Basket Odds)" sourceClass="SC.Data.ProductInventory" countMeasureName="%COUNT" disabled="false">
  <dimension name="shelf" displayName="Shelf life" hasAll="false" type="data">
    <hierarchy name="H1">
      <level name="status" displayName="Shelf life" sourceExpression="##class(BasketOdds.Cube.Fn).Label(##class(BasketOdds.Cube.Fn).Shelf(%source.expirationDate))"/>
    </hierarchy>
  </dimension>
  <dimension name="store" displayName="Can ship to a store" hasAll="false" type="data">
    <hierarchy name="H1">
      <level name="ready" displayName="Can ship to a store" sourceExpression="$select(##class(BasketOdds.Cube.Fn).Shelf(%source.expirationDate)=&quot;StoreReady&quot;:&quot;Yes&quot;,1:&quot;No&quot;)"/>
    </hierarchy>
  </dimension>
  <dimension name="stock" displayName="On hand" hasAll="false" type="data">
    <hierarchy name="H1">
      <level name="onHand" displayName="On hand" sourceExpression="$select(%source.quantity&gt;0:&quot;Yes&quot;,1:&quot;No&quot;)"/>
    </hierarchy>
  </dimension>
  <dimension name="item" displayName="Item" hasAll="false" type="data">
    <hierarchy name="H1">
      <level name="id" displayName="Item" sourceProperty="productId"/>
    </hierarchy>
  </dimension>
  <measure name="units" displayName="Units" sourceProperty="quantity" aggregate="SUM" type="number"/>
</cube>
}

}
