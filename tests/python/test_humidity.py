"""Tests for the zone humidity model (run: python -m pytest tests/python)."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "src", "python"))

from basketodds.humidity import dew_point, leak_factor, saturation_vapor_pressure, zone_conditions  # noqa: E402


def test_saturation_vapor_pressure_known_values():
    # Reference values: 6.11 hPa at 0 C, about 23.4 hPa at 20 C.
    assert abs(saturation_vapor_pressure(0) - 6.112) < 0.01
    assert abs(saturation_vapor_pressure(20) - 23.37) < 0.1


def test_dew_point_round_trip():
    # At 100 percent the dew point is the air temperature.
    assert abs(dew_point(12.0, 100) - 12.0) < 0.05
    # 20 C and 50 percent has a dew point near 9.3 C.
    assert abs(dew_point(20.0, 50) - 9.3) < 0.2


def test_air_that_warms_up_gets_drier():
    outdoor = {"temperature": 2.0, "dewPoint": 1.0, "windSpeed": 0, "precipitation": 0}
    sealed = zone_conditions(outdoor, 0.0, 15.0)
    assert sealed["temperature"] == 15.0
    assert sealed["relativeHumidity"] < 50
    assert sealed["dewPoint"] == 1.0


def test_leaky_zone_is_more_humid_than_core():
    storm = {"temperature": 8.7, "dewPoint": 5.9, "windSpeed": 18.6, "precipitation": 3.0}
    dock = zone_conditions(storm, 0.55, 15.0)
    core = zone_conditions(storm, 0.08, 15.0)
    assert dock["temperature"] < core["temperature"]
    assert dock["relativeHumidity"] > core["relativeHumidity"]


def test_wind_and_rain_raise_the_leak_but_never_past_095():
    assert leak_factor(0.3, 0, 0) == 0.3
    assert leak_factor(0.3, 40, 0) == 0.6
    assert leak_factor(0.3, 40, 2.0) > 0.6
    assert leak_factor(0.9, 200, 10) == 0.95


def test_relative_humidity_stays_between_0_and_100():
    # Outdoor air colder than its dew point would mean fog; the model clamps.
    weird = {"temperature": -5.0, "dewPoint": 3.0, "windSpeed": 50, "precipitation": 5}
    rh = zone_conditions(weird, 0.95, 15.0)["relativeHumidity"]
    assert 0 <= rh <= 100
