"""Indoor humidity by warehouse zone, estimated from the outdoor weather.

Physics in one paragraph: when outdoor air leaks into a heated warehouse it
keeps its water content (its dew point) but warms up, so its relative
humidity drops. A zone that leaks more (a loading dock, racks next to doors)
stays colder, so the same air there has a higher relative humidity. Wind and
rain make doors and gaps leak more.

This is a model, not a sensor reading. The app says so on screen, and every
parameter (setpoint, leak factor per zone) is a setting.
"""

import math

# Magnus formula constants over water (Alduchov and Eskridge, 1996).
A = 17.62
B = 243.12


def saturation_vapor_pressure(temp_c):
    """Saturation vapor pressure in hPa at temp_c degrees Celsius."""
    return 6.112 * math.exp(A * temp_c / (B + temp_c))


def dew_point(temp_c, rh):
    """Dew point in degrees Celsius from temperature and relative humidity (percent)."""
    rh = min(max(rh, 1.0), 100.0)
    gamma = math.log(rh / 100.0) + A * temp_c / (B + temp_c)
    return B * gamma / (A - gamma)


def leak_factor(base, wind_kmh, rain_mm):
    """How much of the outdoor temperature reaches the zone (0 = none, 1 = all).

    Wind pushes air through gaps; rain means doors open for wet trucks and
    damp loads. Both raise the base leak of the zone, capped at 0.95.
    """
    k = base * (1.0 + (wind_kmh or 0.0) / 40.0 + (0.5 if (rain_mm or 0.0) > 0.5 else 0.0))
    return min(max(k, 0.0), 0.95)


def zone_conditions(outdoor, zone_leak, setpoint_c):
    """Indoor temperature, relative humidity and dew point of one zone for one hour.

    outdoor: dict with temperature, dewPoint, windSpeed, precipitation.
    Returns dict with temperature, relativeHumidity, dewPoint.
    """
    t_out = outdoor["temperature"]
    td_out = outdoor["dewPoint"]
    k = leak_factor(zone_leak, outdoor.get("windSpeed"), outdoor.get("precipitation"))
    t_in = setpoint_c - k * (setpoint_c - t_out)
    vapor = saturation_vapor_pressure(td_out)
    rh_in = 100.0 * vapor / saturation_vapor_pressure(t_in)
    return {
        "temperature": round(t_in, 1),
        "relativeHumidity": round(min(max(rh_in, 0.0), 100.0)),
        "dewPoint": round(td_out, 1),
    }
