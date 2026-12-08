#!/bin/sh
# Switches our own dataset on or off in the running container, then reruns humidity, cubes and odds.
#   sh scripts/scenario.sh storm-week     the storm week: weather, zone sensors, delayed shipments
#   sh scripts/scenario.sh base           back to the contest data, every changed value put back
case "$1" in
    storm-week|base) ;;
    *) echo "usage: sh scripts/scenario.sh storm-week|base"; exit 1 ;;
esac
docker exec -i basket-odds iris session iris -U SC <<END
set sc = ##class(BasketOdds.Setup.Scenario).Load("$1")
write \$select(sc: "SCENARIO: OK, in use: " _ \$select(##class(BasketOdds.Setup.Scenario).Current() = "": "contest data", 1: ##class(BasketOdds.Setup.Scenario).Current()), 1: "SCENARIO: FAILED " _ \$system.Status.GetErrorText(sc)), !
halt
END
