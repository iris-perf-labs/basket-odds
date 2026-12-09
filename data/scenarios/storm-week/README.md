# Storm week: our own dataset

A winter storm at the warehouse in Harrisburg, PA, during the business week of the contest
(Dec 11 to Dec 17, 2026). It is input data, in the formats the app already reads, and it switches
on and off on top of the contest data:

```sh
sh scripts/scenario.sh storm-week   # on: weather, zone sensors, delayed shipments; reruns everything
sh scripts/scenario.sh base         # off: every changed value put back
```

`GET /api/basketodds/v1/status` says which data is in use (`scenario`) and, with the storm on, how
far the humidity estimate of each zone is from its sensor (`sensors`).

## Files

| File | Rows | Format | What it is |
|---|---|---|---|
| `weather.csv` | 168 | the CSV the weather Data Integration pipeline reads | outdoor weather, hour by hour |
| `zone-readings.csv` | 501 | zone, sensor, time, temperature (C), humidity (%) | one humidity sensor per warehouse zone |
| `supply-shipments.csv` | 21 | SCO supply shipment columns (`ID`, `SupplierId`, `Status`, `ETA`) plus `StormETA`, `Reason` | shipments on the road whose ETA moves |

### weather.csv

Columns `location, time, temperature, humidity, dewPoint, precipitation, wind, source`, the same
the pipeline gets from Open-Meteo. Outside the storm the hours are the recorded Open-Meteo forecast
(CC BY 4.0). From Dec 14 12:00 to Dec 16 06:00 a nor'easter passes for 42 hours: temperature 1.4 to 6.5 C
(it gets colder at the end), relative humidity 88 to 98%, rain 0.4 to 4 mm per hour, wind 18 to
52 km/h.

### zone-readings.csv

One sensor per zone of the warehouse model (`DOCK`, `PERIM`, `CORE`), read every hour. The dock
sensor is offline on Dec 15 from 02:00 to 05:00 (3 readings missing): those hours fall back to
the estimate. The readings come from the same physics as the estimate, with the building as it
really is: the dock and the perimeter let in more outdoor air than our default settings
(leak 0.62 and 0.36 instead of 0.55 and 0.30), the core a little less (0.07 instead of 0.08,
at 15.5 C). Sensor noise is 0.3 C and 1.5 points of humidity. So the estimate reads
2 to 4 points drier than the sensors at the dock and the perimeter, and the app shows that gap.

### supply-shipments.csv

Every contest supply shipment still `Shipped` (on the road) whose ETA falls on Dec 14, 15 or 16
gets the ETA two days later: roads closed by the storm. `ETA` is the value in the contest data and
is checked against SCO before anything changes; `StormETA` is the new one.

## How it was made

`scripts/make-storm-week.py` builds the three files from the Open-Meteo snapshot in
`data/weather/` and the contest `supplyShipments.csv`, with a fixed seed, so running it again
gives the same files.

## What the app does with it

- The weather goes through the same Data Integration pipeline as the forecast.
- Zone-hours with a sensor reading use the reading instead of the estimate. The estimate is kept
  next to it, and each humidity issue in SCO says how many of its hours were measured.
- Humidity spells the new weather no longer shows are closed in SCO as no longer valid.
- The ETAs change in SCO, so the odds, the buy plan, the data health and the promised orders are rerun.
- Before anything changes, the three files are checked; a wrong zone, a repeated reading or an
  ETA that is not the one in SCO refuses the whole scenario and nothing changes.
