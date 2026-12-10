/// Estimated indoor humidity per zone and hour, judged against the limits of
/// the most sensitive stock in the zone. Feeds the humidity KPI.
Class BasketOdds.Cube.ZoneHumidity Extends %DeepSee.CubeDefinition [ DependsOn = BasketOdds.Data.ZoneHumidity, ProcedureBlock ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube name="BOZoneHumidity" displayName="Warehouse humidity by zone (Basket Odds)" sourceClass="BasketOdds.Data.ZoneHumidity" countMeasureName="%COUNT" disabled="false">
  <dimension name="zone" displayName="Zone" hasAll="false" type="data">
    <hierarchy name="H1">
      <level name="code" displayName="Zone" sourceExpression="##class(BasketOdds.Cube.Fn).Label(%source.zoneCode)"/>
    </hierarchy>
  </dimension>
  <dimension name="risk" displayName="Humidity risk" hasAll="false" type="data">
    <hierarchy name="H1">
      <level name="level" displayName="Risk" sourceExpression="##class(BasketOdds.Humidity.Rules).Level(%source.zoneCode,%source.relativeHumidity)"/>
    </hierarchy>
  </dimension>
  <dimension name="window" displayName="When" hasAll="false" type="data">
    <hierarchy name="H1">
      <level name="period" displayName="When" sourceExpression="##class(BasketOdds.Humidity.Rules).Window(%source.readingHour)"/>
    </hierarchy>
  </dimension>
  <dimension name="hourDate" displayName="Date" type="time" sourceProperty="readingHour" hasAll="false">
    <hierarchy name="H1">
      <level name="DayMonthYear" displayName="Day" timeFunction="DayMonthYear"/>
    </hierarchy>
  </dimension>
  <measure name="maxHumidity" displayName="Highest relative humidity" sourceProperty="relativeHumidity" aggregate="MAX" type="number"/>
  <measure name="avgHumidity" displayName="Average relative humidity" sourceProperty="relativeHumidity" aggregate="AVG" type="number"/>
</cube>
}

}
