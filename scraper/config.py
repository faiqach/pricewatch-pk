"""Settings for the PriceWatch PK scrapers: which cities and crops to track
and how to convert AMIS units into the units the app displays."""

import datetime

# Pakistan Standard Time (UTC+5, no daylight saving). AMIS dates are in PKT.
PKT = datetime.timezone(datetime.timedelta(hours=5))

AMIS_BASE = "http://www.amis.pk"  # https is broken on this site
WHOLESALE_URL = AMIS_BASE + "/ViewPrices.aspx?searchType=0&commodityId={commodity_id}"
RETAIL_URL = AMIS_BASE + "/Reports/districtretail.aspx"

# Seconds to wait between page loads so we don't hammer a government site.
REQUEST_DELAY_SECONDS = 1.5

# App city name -> spellings AMIS uses (wholesale pages and retail report differ).
CITIES = {
    "Lahore": ["Lahore"],
    "Multan": ["Multan"],
    "Rawalpindi": ["Rawalpindi"],
    "Bahawalpur": ["BahawalPur", "Bahawalpur"],
    "Bahawalnagar": ["BahawalNagar", "Bahawalnagar"],
}

# One entry per crop shown in the app.
#   name           - document ID in Firestore; must match the app's crop name
#   amis_id        - commodityId on the AMIS wholesale page
#   retail_names   - row name(s) in the AMIS district retail report
#   unit_kg        - how many kg the app's displayed unit covers (40 = one maund)
# AMIS wholesale prices are Rs per 100 kg; retail prices are Rs per kg.
CROPS = [
    {"id": 1, "name": "Wheat", "urduName": "گندم", "category": "Grain", "imageEmoji": "🌾",
     "amis_id": 1, "retail_names": ["Wheat"], "unit": "PKR/40kg", "unit_kg": 40},
    {"id": 2, "name": "Rice (Basmati)", "urduName": "چاول (باسمتی)", "category": "Grain", "imageEmoji": "🍚",
     "amis_id": 3, "retail_names": ["Rice Basmati Super (New)"], "unit": "PKR/40kg", "unit_kg": 40},
    {"id": 3, "name": "Cotton", "urduName": "کپاس (پھٹی)", "category": "Cash Crop", "imageEmoji": "🧵",
     "amis_id": 49, "retail_names": ["Seed Cotton(Phutti)"], "unit": "PKR/40kg", "unit_kg": 40},
    {"id": 4, "name": "Sugar", "urduName": "چینی", "category": "Essential", "imageEmoji": "🧂",
     "amis_id": 7, "retail_names": ["Sugar"], "unit": "PKR/kg", "unit_kg": 1},
    {"id": 5, "name": "Maize", "urduName": "مکئی", "category": "Grain", "imageEmoji": "🌽",
     "amis_id": 17, "retail_names": ["Maize"], "unit": "PKR/40kg", "unit_kg": 40},
    {"id": 6, "name": "Onion", "urduName": "پیاز", "category": "Vegetable", "imageEmoji": "🧅",
     "amis_id": 23, "retail_names": ["Onion"], "unit": "PKR/kg", "unit_kg": 1},
    {"id": 7, "name": "Tomato", "urduName": "ٹماٹر", "category": "Vegetable", "imageEmoji": "🍅",
     "amis_id": 26, "retail_names": ["Tomato"], "unit": "PKR/kg", "unit_kg": 1},
    {"id": 8, "name": "Potato", "urduName": "آلو", "category": "Vegetable", "imageEmoji": "🥔",
     "amis_id": 21, "retail_names": ["Potato Fresh", "Potato"], "unit": "PKR/kg", "unit_kg": 1},
]

# Vendor (retail) price this many percent above the official price = "Overpriced".
OVERPRICED_THRESHOLD_PERCENT = 40.0

# A day-over-day change bigger than this sends the record to manual review
# instead of publishing it automatically.
MAX_DAILY_CHANGE_PERCENT = 50.0

# Trend label thresholds (percent change vs previous published price).
TREND_STABLE_BAND_PERCENT = 1.0
