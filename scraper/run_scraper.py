"""PriceWatch PK price scraper.

Usage (from the scraper folder):
  python run_scraper.py                   # last 3 days (normal daily run)
  python run_scraper.py --backfill 30     # last 30 days (first-time setup)
  python run_scraper.py --date 2026-11-20 # one specific day
  python run_scraper.py --dry-run ...     # don't touch Firestore, write JSON to output/

Environment variables:
  FIREBASE_SERVICE_ACCOUNT  path to the key (default: scraper/serviceAccountKey.json)
  AUTO_APPROVE              "true" (default) publishes records that pass all checks
                            immediately; "false" keeps everything pending until an
                            admin approves it.

If a page can't be scraped, nothing is invented: that crop/day is skipped, the
app keeps showing the last real price, and the error is logged to
scraper_runs in Firestore (and logs/scraper.log).
"""

import argparse
import asyncio
import datetime
import logging
import os
import sys
from pathlib import Path

from amis_client import AmisClient
from config import CROPS, PKT
from pipeline import build_record, summarise_retail, summarise_wholesale, trend_from
from storage import open_storage

LOG_DIR = Path(__file__).parent / "logs"
logger = logging.getLogger("scraper")


def setup_logging():
    LOG_DIR.mkdir(exist_ok=True)
    fmt = logging.Formatter("%(asctime)s %(levelname)s %(name)s: %(message)s")
    root = logging.getLogger()
    root.setLevel(logging.INFO)
    file_handler = logging.FileHandler(LOG_DIR / "scraper.log", encoding="utf-8")
    file_handler.setFormatter(fmt)
    console = logging.StreamHandler(sys.stdout)
    console.setFormatter(fmt)
    root.handlers = [file_handler, console]
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass


def today_pkt():
    return datetime.datetime.now(PKT).date()


async def _with_retries(fetch, attempts=3):
    """AMIS is sometimes slow; try a page a few times before giving up."""
    for attempt in range(1, attempts + 1):
        try:
            return await fetch()
        except Exception:
            if attempt == attempts:
                raise
            await asyncio.sleep(5 * attempt)


async def fetch_all(days):
    """Downloads raw AMIS data. Returns (wholesale, retail, errors)."""
    wholesale = {d: {} for d in days}  # day -> crop name -> raw rows
    retail = {}                        # day -> raw report
    errors = []

    async with AmisClient() as amis:
        for crop in CROPS:
            for day in days:
                try:
                    wholesale[day][crop["name"]] = await _with_retries(
                        lambda: amis.wholesale(crop["amis_id"], day))
                    logger.info("wholesale %s %s: %d markets", crop["name"], day,
                                len(wholesale[day][crop["name"]]))
                except Exception as e:
                    errors.append(f"wholesale {crop['name']} {day}: {e}")
                    logger.error(errors[-1])
        for day in days:
            try:
                retail[day] = await _with_retries(lambda: amis.retail(day))
                logger.info("retail %s: %d items", day, len(retail[day]))
            except Exception as e:
                errors.append(f"retail {day}: {e}")
                logger.error(errors[-1])
    return wholesale, retail, errors


async def run(days, dry_run, auto_approve):
    started = datetime.datetime.now(PKT)
    storage = open_storage(dry_run)
    days = sorted(days)
    logger.info("Scraping %d day(s): %s .. %s (dry_run=%s, auto_approve=%s)",
                len(days), days[0], days[-1], dry_run, auto_approve)

    wholesale, retail, errors = await fetch_all(days)

    published, pending, no_data, warnings, admin_kept = [], [], [], [], []
    for day in days:
        day_iso = day.isoformat()
        for crop in CROPS:
            name = crop["name"]
            raw_w = wholesale[day].get(name)
            official, problems = summarise_wholesale(crop, raw_w) if raw_w else (None, [])
            vendor, retail_problems = (summarise_retail(crop, retail[day])
                                       if day in retail else (None, []))
            problems += retail_problems

            if not official and not vendor:
                no_data.append(f"{name} {day_iso}")
                continue

            previous = storage.previous_entry(name, day_iso) or {}
            record = build_record(crop, day_iso, official, vendor, previous.get("price"), problems)
            # Each city's own previous price, so per-city trend arrows are honest.
            record["previousCityPrices"] = {
                city: entry["price"]
                for city, entry in (previous.get("cityPrices") or {}).items()
                if entry and entry.get("price")
            }
            # None of our cities reported, but they did the day before: almost
            # always a run before AMIS finished publishing the day. A
            # Punjab-wide fallback average isn't comparable with the city
            # average, so hold it for review instead of replacing a good live
            # price; the next run (3-day window) re-scrapes it once complete.
            if (official and official["priceScope"] == "punjab"
                    and record["previousCityPrices"]):
                record["flags"].append(
                    "no tracked city reported (Punjab-wide fallback) although they did "
                    "the previous day; probably a partial early scrape - needs review")
                record["needsReview"] = True
            warnings += [f"{name} {day_iso}: {f}" for f in record["flags"]]

            status = "approved" if auto_approve and not record["needsReview"] else "pending_approval"
            if not storage.save_submission(record, status):
                # An admin already decided on this crop/day; respect it.
                admin_kept.append(f"{name} {day_iso}")
                continue
            if status == "approved":
                storage.publish(record)
                published.append(f"{name} {day_iso}")
            else:
                pending.append(f"{name} {day_iso}")

    # Records an admin approved since the last run.
    for record in storage.approved_unpublished():
        if record.get("editedByAdmin") and record.get("official"):
            # Admin corrected the price: recompute the day's trend from it.
            record["trend"], record["changePercent"] = trend_from(
                record["official"]["price"], record.get("previousPrice"))
        storage.publish(record)
        published.append(f"{record['crop']} {record['date']} (admin-approved)")

    if errors and not published:
        status = "failed"
    elif errors:
        status = "partial"
    else:
        status = "ok"

    summary = {
        "startedAt": started.isoformat(timespec="seconds"),
        "finishedAt": datetime.datetime.now(PKT).isoformat(timespec="seconds"),
        "days": [d.isoformat() for d in days],
        "status": status,
        "dryRun": dry_run,
        "published": published,
        "pendingApproval": pending,
        "noData": no_data,
        "adminDecisionsKept": admin_kept,
        "errors": errors,
        "warnings": warnings[:200],
    }
    storage.log_run(summary)

    logger.info("Done: status=%s published=%d pending=%d no_data=%d errors=%d",
                status, len(published), len(pending), len(no_data), len(errors))
    for e in errors:
        logger.warning("error: %s", e)
    return summary


def parse_args(argv=None):
    p = argparse.ArgumentParser(description="Scrape real AMIS prices into Firestore.")
    group = p.add_mutually_exclusive_group()
    group.add_argument("--date", help="scrape one day, YYYY-MM-DD")
    group.add_argument("--backfill", type=int, metavar="DAYS",
                       help="scrape the last DAYS days (including today)")
    p.add_argument("--dry-run", action="store_true",
                   help="don't write to Firestore; save results to scraper/output/")
    return p.parse_args(argv)


def days_from_args(args):
    today = today_pkt()
    if args.date:
        return [datetime.date.fromisoformat(args.date)]
    if args.backfill:
        return [today - datetime.timedelta(days=i) for i in range(args.backfill)]
    # Last 3 days: GitHub's free scheduler can start hours late (even past
    # midnight), so overlapping windows make sure no day is ever skipped.
    # Re-scraping a day is safe; it just rewrites the same real prices.
    return [today - datetime.timedelta(days=i) for i in (2, 1, 0)]


def main(argv=None):
    setup_logging()
    args = parse_args(argv)
    auto_approve = os.getenv("AUTO_APPROVE", "true").lower() == "true"
    summary = asyncio.run(run(days_from_args(args), args.dry_run, auto_approve))
    return 1 if summary["status"] == "failed" else 0


if __name__ == "__main__":
    sys.exit(main())
