"""Builds the "storm week" dataset in data/scenarios/storm-week/.

Our own dataset (contest bonus), made once and kept in the repository; this script shows exactly
how, and running it again gives the same files (fixed seed):

  python scripts/make-storm-week.py data/weather/open-meteo-harrisburg.json <contest dataset folder>

- weather.csv: the business week from Dec 11 to Dec 17, 2026 at the warehouse, in the same CSV
  the weather pipeline reads. Hours outside the storm are the recorded Open-Meteo forecast; from
  Dec 14 12:00 to Dec 16 06:00 a nor'easter passes: rain, wind and air close to saturation.
- zone-readings.csv: one humidity sensor per warehouse zone, read every hour. The readings come from
  the same physics as the estimate but with the building as it "really" is (the dock and the
  perimeter leak more than our default settings) plus sensor noise, and the dock sensor is offline
  for three hours. That is what lets the app measure how far its estimate is from a sensor.
- supply-shipments.csv: the contest supply shipments still on the road whose ETA falls inside the
  storm, with the ETA pushed two days (roads closed). Same column names as the contest file.
"""

import csv
import json
import math
import os
import random
import sys
from datetime import datetime, timedelta

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "src", "python"))
from basketodds.humidity import zone_conditions, dew_point  # noqa: E402

LOCATION = "LOC-WARE-001"
WEEK_START = datetime(2026, 12, 11, 0, 0)
HOURS = 7 * 24
STORM_START = datetime(2026, 12, 14, 12, 0)
STORM_END = datetime(2026, 12, 16, 6, 0)
SOURCE = "Basket Odds storm week (own dataset: data/scenarios/storm-week/README.md)"
# (zone, sensor, leak of the real building, setpoint) - our settings are DOCK 0.55, PERIM 0.30, CORE 0.08 at 15 C
SENSORS = [("DOCK", "RH-DOCK-01", 0.62, 15.0), ("PERIM", "RH-PERIM-01", 0.36, 15.0), ("CORE", "RH-CORE-01", 0.07, 15.5)]
OFFLINE = ("DOCK", datetime(2026, 12, 15, 2, 0), 3)
DELAY_DAYS = 2


def storm_hour(t):
    """Outdoor weather of one storm hour: a ramp in, a wet core and a cold tail."""
    span = (STORM_END - STORM_START).total_seconds() / 3600.0
    x = (t - STORM_START).total_seconds() / 3600.0 / span  # 0 .. 1 across the storm
    strength = math.sin(math.pi * x)  # 0 at the edges, 1 in the middle
    temp = 4.0 + 2.5 * strength - 3.0 * max(0.0, x - 0.7) / 0.3
    rh = 88.0 + 10.0 * strength
    return {
        "temperature": round(temp, 1),
        "humidity": round(min(rh, 99.0)),
        "dewPoint": round(dew_point(temp, min(rh, 99.0)), 1),
        "precipitation": round(0.4 + 3.6 * strength, 1),
        "wind": round(18.0 + 34.0 * strength, 1),
    }


def main(snapshot_path, dataset_dir, out_dir):
    rnd = random.Random(20261211)
    with open(snapshot_path, encoding="utf-8") as f:
        snap = json.load(f)["hourly"]
    base = {}
    for i, t in enumerate(snap["time"]):
        base[t] = {
            "temperature": snap["temperature_2m"][i],
            "humidity": snap["relative_humidity_2m"][i],
            "dewPoint": snap["dew_point_2m"][i],
            "precipitation": snap["precipitation"][i],
            "wind": snap["wind_speed_10m"][i],
        }
    os.makedirs(out_dir, exist_ok=True)

    weather = []
    for h in range(HOURS):
        t = WEEK_START + timedelta(hours=h)
        key = t.strftime("%Y-%m-%dT%H:%M")
        w = storm_hour(t) if STORM_START <= t < STORM_END else base[key]
        weather.append((t, w))
    with open(os.path.join(out_dir, "weather.csv"), "w", newline="", encoding="ascii") as f:
        out = csv.writer(f, lineterminator="\n")
        out.writerow(["location", "time", "temperature", "humidity", "dewPoint", "precipitation", "wind", "source"])
        for t, w in weather:
            out.writerow([LOCATION, t.strftime("%Y-%m-%dT%H:%M"), w["temperature"], w["humidity"], w["dewPoint"],
                          w["precipitation"], w["wind"], SOURCE])

    with open(os.path.join(out_dir, "zone-readings.csv"), "w", newline="", encoding="ascii") as f:
        out = csv.writer(f, lineterminator="\n")
        out.writerow(["zone", "sensor", "time", "temperature", "humidity"])
        for t, w in weather:
            outdoor = {"temperature": w["temperature"], "dewPoint": w["dewPoint"],
                       "windSpeed": w["wind"], "precipitation": w["precipitation"]}
            for zone, sensor, leak, setpoint in SENSORS:
                z, start, hours = OFFLINE
                noise_t, noise_rh = rnd.gauss(0, 0.3), rnd.gauss(0, 1.5)
                if zone == z and start <= t < start + timedelta(hours=hours):
                    continue
                c = zone_conditions(outdoor, leak, setpoint)
                out.writerow([zone, sensor, t.strftime("%Y-%m-%dT%H:%M"), round(c["temperature"] + noise_t, 1),
                              int(min(100, max(0, round(c["relativeHumidity"] + noise_rh))))])

    with open(os.path.join(dataset_dir, "supplyShipments.csv"), encoding="utf-8") as f:
        rows = list(csv.DictReader(f))
    with open(os.path.join(out_dir, "supply-shipments.csv"), "w", newline="", encoding="ascii") as f:
        out = csv.writer(f, lineterminator="\n")
        out.writerow(["ID", "SupplierId", "Status", "ETA", "StormETA", "Reason"])
        for r in rows:
            if r["Status"] != "Shipped" or not r["ETA"]:
                continue
            eta = datetime.strptime(r["ETA"], "%Y-%m-%d %H:%M:%S")
            if STORM_START.date() <= eta.date() <= STORM_END.date():
                new = eta + timedelta(days=DELAY_DAYS)
                out.writerow([r["ID"], r["SupplierId"], r["Status"], r["ETA"], new.strftime("%Y-%m-%d %H:%M:%S"),
                              "Roads closed by the storm"])


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: make-storm-week.py <open-meteo snapshot json> <contest dataset folder>")
    main(sys.argv[1], sys.argv[2], os.path.join(HERE, "..", "data", "scenarios", "storm-week"))
