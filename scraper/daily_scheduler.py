"""Runs the price scraper once a day (keep this window/process open).

AMIS publishes the day's prices around midday, so the default run time is
14:00 Pakistan time. Each run scrapes yesterday + today, so a missed or
early run is caught up the next time.

  DAILY_SCRAPE_TIME  HH:MM in Pakistan time (default 14:00)
  RUN_ON_START       "true" (default) also runs once immediately
"""

import datetime
import logging
import os
import time

from config import PKT
from run_scraper import main as run_scraper, setup_logging

logger = logging.getLogger("scheduler")


def _parse_time(value: str) -> tuple[int, int]:
    try:
        hour, minute = (int(p) for p in value.strip().split(":"))
        return hour, minute
    except Exception:
        return 14, 0


def _seconds_until(hour: int, minute: int) -> float:
    now = datetime.datetime.now(PKT)
    target = now.replace(hour=hour, minute=minute, second=0, microsecond=0)
    if target <= now:
        target += datetime.timedelta(days=1)
    return (target - now).total_seconds()


def _run_once():
    try:
        run_scraper([])
    except Exception:
        # Never let one bad run kill the scheduler; the error is in logs/scraper.log.
        logger.exception("Scraper run crashed")


def main() -> None:
    setup_logging()
    hour, minute = _parse_time(os.getenv("DAILY_SCRAPE_TIME", "14:00"))
    if os.getenv("RUN_ON_START", "true").lower() == "true":
        _run_once()
    while True:
        seconds = _seconds_until(hour, minute)
        logger.info("Next scrape at %02d:%02d PKT (in %d min)", hour, minute, seconds // 60)
        time.sleep(seconds)
        _run_once()


if __name__ == "__main__":
    main()
