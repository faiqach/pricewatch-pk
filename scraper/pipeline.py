"""Turns raw AMIS rows into clean, validated price records for the app.

No numbers are invented here. Values that fail checks are dropped and the
reason is recorded so an admin can see what happened.
"""

from statistics import mean, median

from config import (
    CITIES,
    MAX_DAILY_CHANGE_PERCENT,
    OVERPRICED_THRESHOLD_PERCENT,
    TREND_STABLE_BAND_PERCENT,
)

# Single-city values further than this from the Punjab median are treated as typos.
MAX_CITY_DEVIATION_FROM_MEDIAN = 0.6


def _round(value):
    return None if value is None else round(value, 2)


def _find_place(places, spellings: list):
    """Returns the key in `places` matching any spelling (case-insensitive), or None."""
    wanted = {s.lower() for s in spellings}
    return next((p for p in places if p.lower() in wanted), None)


def _check_range(entry, price):
    """Returns a problem description, or None if the entry looks sane."""
    lo, hi = entry.get("min"), entry.get("max")
    if price is None or price <= 0:
        return "missing or non-positive price"
    if lo and hi and lo > hi:
        return f"min {lo} > max {hi}"
    if lo and hi and not (lo * 0.98 <= price <= hi * 1.02):
        return f"average {price} outside min/max {lo}-{hi}"
    return None


def _summarise(raw_by_place: dict, price_of, factor: float, source_label: str):
    """Shared logic for wholesale and retail.

    raw_by_place: {place_name: {"min":..,"max":..,...}} straight from AMIS
    price_of:     function(entry) -> representative price in AMIS units
    factor:       multiply AMIS units by this to get the app's unit
    """
    problems = []

    all_prices = {}
    for place, entry in raw_by_place.items():
        price = price_of(entry)
        issue = _check_range(entry, price)
        if issue:
            problems.append(f"{source_label} {place}: {issue}")
            continue
        all_prices[place] = price

    if not all_prices:
        return None, problems

    punjab_median = median(all_prices.values())

    def plausible(place, price):
        if abs(price - punjab_median) / punjab_median > MAX_CITY_DEVIATION_FROM_MEDIAN:
            problems.append(
                f"{source_label} {place}: {price} is far from Punjab median {punjab_median:.0f}, ignored"
            )
            return False
        return True

    clean = {p: v for p, v in all_prices.items() if plausible(p, v)}
    if not clean:
        return None, problems

    city_prices = {}
    for app_city, spellings in CITIES.items():
        place = _find_place(clean, spellings)
        if place:
            entry = raw_by_place[place]
            city_prices[app_city] = {
                "price": _round(clean[place] * factor),
                "min": _round(entry["min"] * factor) if entry.get("min") else None,
                "max": _round(entry["max"] * factor) if entry.get("max") else None,
            }

    punjab_average = mean(clean.values()) * factor
    if city_prices:
        price = mean(c["price"] for c in city_prices.values())
        scope = "cities"
    else:
        price = punjab_average
        scope = "punjab"

    return {
        "price": _round(price),
        "priceScope": scope,  # "cities" = average of our tracked cities; "punjab" = province-wide fallback
        "punjabAverage": _round(punjab_average),
        "cityPrices": city_prices,
        "marketsReporting": len(clean),
    }, problems


def summarise_wholesale(crop: dict, raw: dict):
    """raw: {city: {"min","max","fqp"}} in Rs/100kg."""
    factor = crop["unit_kg"] / 100.0
    return _summarise(raw, lambda e: e.get("fqp"), factor, "wholesale")


def summarise_retail(crop: dict, raw_report: dict):
    """raw_report: whole retail report {crop_row: {district: {"min","max"}}} in Rs/kg."""
    raw = None
    for name in crop["retail_names"]:
        if name in raw_report:
            raw = raw_report[name]
            break
    if not raw:
        return None, [f"retail: no row for {crop['name']}"]

    def midpoint(e):
        lo, hi = e.get("min"), e.get("max")
        if lo and hi:
            return (lo + hi) / 2
        return lo or hi

    return _summarise(raw, midpoint, float(crop["unit_kg"]), "retail")


def trend_from(price, previous_price):
    if not previous_price:
        return "stable", None
    change = (price - previous_price) / previous_price * 100
    if change > TREND_STABLE_BAND_PERCENT:
        return "up", round(change, 2)
    if change < -TREND_STABLE_BAND_PERCENT:
        return "down", round(change, 2)
    return "stable", round(change, 2)


def build_record(crop: dict, day_iso: str, official, vendor, previous_price, problems: list):
    """Combines official + vendor data for one crop/day into the record that
    is saved for review and (once approved) published to the app."""
    flags = list(problems)
    trend, change_percent = ("stable", None)
    if official:
        trend, change_percent = trend_from(official["price"], previous_price)
        if change_percent is not None and abs(change_percent) > MAX_DAILY_CHANGE_PERCENT:
            flags.append(
                f"official price changed {change_percent:+.1f}% vs previous {previous_price} — needs review"
            )

    deviation = None
    if official and vendor and official["price"]:
        deviation = round((vendor["price"] - official["price"]) / official["price"] * 100, 2)

    return {
        "date": day_iso,
        "crop": crop["name"],
        "official": official,
        "vendor": vendor,
        "previousPrice": previous_price,
        "trend": trend,
        "changePercent": change_percent,
        "deviationPercent": deviation,
        "isOverpriced": deviation is not None and deviation >= OVERPRICED_THRESHOLD_PERCENT,
        "flags": flags,
        # True when a human should look before it goes live (big jump etc.).
        "needsReview": any("needs review" in f for f in flags),
    }
