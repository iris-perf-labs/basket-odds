/// Weather Data Integration, step 3: opens the WeatherHour for the same
/// location and hour (or makes a new one), maps the row onto it and saves.
/// Loading the same file twice updates rows instead of duplicating them.
Class BasketOdds.DI.BP.WeatherProcess Extends Ens.BusinessProcessBPL [ ClassType = persistent ]
{

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='BasketOdds.DI.Message.WeatherRequest' height='2000' width='2000' >
<sequence xend='200' yend='400' >
  <scope name='Transform and save WeatherHour' xpos='200' ypos='250' >
    <code name='Transform and save' xpos='200' ypos='350' >
      <![CDATA[
        Set tHour = $translate(request.time, "T", " ") _ $select($length(request.time) = 16: ":00", 1: "")
        Set tTarget = ##class(BasketOdds.Data.WeatherHour).LocationHourOpen(request.location, tHour)
        If '$IsObject(tTarget) { Set tTarget = ##class(BasketOdds.Data.WeatherHour).%New() }
        Set status = ##class(BasketOdds.DI.DTL.WeatherTransformation).Transform(request, .tTarget)
        If $$$ISOK(status) { Set status = tTarget.%Save() }
        If $$$ISERR(status) { Throw ##class(%Exception.StatusException).CreateFromStatus(status) }
      ]]>
    </code>
    <faulthandlers>
      <catchall xpos='200' ypos='450' >
        <code name='Log skipped request' xpos='200' ypos='550' >
          <![CDATA[
            Do ##class(Ens.Util.Log).LogError($classname(), "OnFailure", "Skipped weather row " _ request.location _ " " _ request.time _ " - " _ $System.Status.GetErrorText(..%Context.%LastError))
          ]]>
        </code>
      </catchall>
    </faulthandlers>
  </scope>
</sequence>
</process>
}

}
