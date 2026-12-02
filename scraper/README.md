# PriceWatch PK scraper

Collects **real** daily crop prices from the Punjab government's AMIS site
([www.amis.pk](http://www.amis.pk)) and saves them to Firestore for the app.

| What | AMIS page | Saved as |
|---|---|---|
| Official (wholesale) price per city | `ViewPrices.aspx?searchType=0&commodityId=…` (Rs/100 kg) | `crops/{crop}` + `crops/{crop}/history/{date}` |
| Vendor (retail) price per district | `Reports/districtretail.aspx` (Rs/kg) | `market_prices/{crop}` + `.../history/{date}` |

Tracked cities: Lahore, Multan, Rawalpindi, Bahawalpur, Bahawalnagar.
Tracked crops: Wheat, Rice (Basmati), Cotton (Phutti), Sugar, Maize, Onion, Tomato, Potato.
Both lists, units and thresholds are in `config.py`.

## No fake data

If a page fails or has no prices for a day, **nothing is written** for that
crop/day. The app keeps showing the last real price (with its `priceDate`),
and the problem is logged in the `scraper_runs` collection and `logs/scraper.log`.

## Approval workflow

Every scraped record is saved to `scraped_prices/{date}_{crop}` with a `status`:

- `approved` – passed all checks; copied into `crops` / `market_prices` (`published: true`).
- `pending_approval` – held back for an admin (e.g. price jumped more than 50% in a day,
  or `AUTO_APPROVE=false`). When an admin sets it to `approved`, the next scraper run publishes it.

Checks: positive prices, average within min/max, single-city values far from the
Punjab median are dropped (catches typos on the source site), and big day-over-day jumps go to review.

Each crop also gets `deviationPercent` (vendor vs official) and `isOverpriced`
(vendor at least 40% above official).

## Setup

```powershell
cd scraper
pip install -r requirements.txt
python -m playwright install chromium
```

Put the Firebase service-account key at `scraper/serviceAccountKey.json`
(Firebase console → Project settings → Service accounts → Generate new private key),
or set `FIREBASE_SERVICE_ACCOUNT` to its path. **Never commit this file.**

## Run

```powershell
python run_scraper.py                   # last 3 days (normal daily run)
python run_scraper.py --backfill 30     # last 30 days (first-time setup)
python run_scraper.py --date 2026-11-20 # a single day
python run_scraper.py --dry-run         # test without Firestore (writes output/*.json)
```

Daily, keeping a window open (runs at 14:00 PKT by default; AMIS publishes around midday):

```powershell
python daily_scheduler.py
```

Or schedule `python run_scraper.py` with Windows Task Scheduler.

| Variable | Default | Meaning |
|---|---|---|
| `FIREBASE_SERVICE_ACCOUNT` | `scraper/serviceAccountKey.json` | Path to the key |
| `AUTO_APPROVE` | `true` | `false` = every record waits for admin approval |
| `DAILY_SCRAPE_TIME` | `14:00` | Scheduler run time (PKT) |
| `RUN_ON_START` | `true` | Scheduler also runs once at start |
