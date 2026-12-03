"""Where scraped records go.

Firestore layout
  scraped_prices/{date}_{crop}   every scraped record, with status
                                 "approved" | "pending_approval" | "rejected"
  crops/{crop}                   live official price the app shows (+ vendor fields)
  crops/{crop}/history/{date}    daily official price history (for charts/forecast)
  market_prices/{crop}           live vendor (retail) price
  market_prices/{crop}/history/{date}
  scraper_runs/{auto-id}         one log entry per run (success / errors)

Only records with status "approved" are copied into crops / market_prices.
With --dry-run nothing touches Firestore; records are written to scraper/output/.
"""

import json
import logging
import os
from pathlib import Path

from config import CROPS

logger = logging.getLogger(__name__)

OUTPUT_DIR = Path(__file__).parent / "output"
CROP_META = {c["name"]: c for c in CROPS}


def submission_id(day_iso, crop_name):
    return f"{day_iso}_{crop_name}"


def _live_crop_fields(record):
    """Fields written to crops/{crop} when a record is published."""
    meta = CROP_META[record["crop"]]
    official, vendor = record["official"], record["vendor"]
    price = official["price"]
    return {
        "id": meta["id"],
        "name": meta["name"],
        "urduName": meta["urduName"],
        "category": meta["category"],
        "imageEmoji": meta["imageEmoji"],
        "unit": meta["unit"],
        "price": price,
        "previousPrice": record["previousPrice"] or price,
        "trend": record["trend"],
        "changePercent": record["changePercent"],
        "cityPrices": official["cityPrices"],
        "previousCityPrices": record.get("previousCityPrices") or {},
        "priceScope": official["priceScope"],
        "punjabAverage": official["punjabAverage"],
        "marketsReporting": official["marketsReporting"],
        "vendorPrice": vendor["price"] if vendor else None,
        "vendorCityPrices": vendor["cityPrices"] if vendor else {},
        "deviationPercent": record["deviationPercent"],
        "isOverpriced": record["isOverpriced"],
        "priceDate": record["date"],
        "source": "AMIS Punjab (amis.pk)",
        "isEstimated": False,
    }


class FirestoreStorage:
    def __init__(self, cred_path):
        import firebase_admin
        from firebase_admin import credentials, firestore

        if not firebase_admin._apps:
            firebase_admin.initialize_app(credentials.Certificate(cred_path))
        self._fs = firestore
        self.db = firestore.client()

    # ── reads ──────────────────────────────────────────────────────────────

    def previous_entry(self, crop_name, before_day_iso):
        """Most recent published history entry strictly before the given day:
        {"price": .., "cityPrices": {...}} or None."""
        docs = (
            self.db.collection("crops").document(crop_name).collection("history")
            .where("date", "<", before_day_iso)
            .order_by("date", direction=self._fs.Query.DESCENDING)
            .limit(1).get()
        )
        return docs[0].to_dict() if docs else None

    def approved_unpublished(self):
        """Records an admin approved (or auto-approved) that are not live yet."""
        docs = (
            self.db.collection("scraped_prices")
            .where("status", "==", "approved")
            .where("published", "==", False)
            .get()
        )
        return [d.to_dict() for d in docs]

    # ── writes ─────────────────────────────────────────────────────────────

    def save_submission(self, record, status):
        """Saves a scraped record for review. Returns False (and changes
        nothing) when an admin has already approved/rejected this crop/day:
        re-scraping the same day must never overwrite an admin's decision."""
        ref = self.db.collection("scraped_prices").document(submission_id(record["date"], record["crop"]))
        existing = ref.get()
        if existing.exists and (existing.to_dict() or {}).get("reviewedBy"):
            return False
        ref.set({
            **record,
            "status": status,
            "published": False,
            "scrapedAt": self._fs.SERVER_TIMESTAMP,
        })
        return True

    def publish(self, record):
        """Copies an approved record into the collections the app reads."""
        name, day = record["crop"], record["date"]
        batch = self.db.batch()
        crop_ref = self.db.collection("crops").document(name)
        market_ref = self.db.collection("market_prices").document(name)

        if record["official"]:
            batch.set(crop_ref.collection("history").document(day), {
                "date": day,
                "price": record["official"]["price"],
                "cityPrices": record["official"]["cityPrices"],
                "vendorPrice": record["vendor"]["price"] if record["vendor"] else None,
            })
        if record["vendor"]:
            batch.set(market_ref.collection("history").document(day), {
                "date": day,
                "price": record["vendor"]["price"],
                "cityPrices": record["vendor"]["cityPrices"],
            })

        # Only move the live documents forward in time (a backfill of older
        # days must not overwrite today's price).
        live = crop_ref.get()
        live_date = (live.to_dict() or {}).get("priceDate") if live.exists else None
        if live_date is None or day >= live_date:
            if record["official"]:
                batch.set(crop_ref, {**_live_crop_fields(record),
                                     "updatedAt": self._fs.SERVER_TIMESTAMP}, merge=True)
            if record["vendor"]:
                meta = CROP_META[name]
                batch.set(market_ref, {
                    "name": name,
                    "price": record["vendor"]["price"],
                    "cityPrices": record["vendor"]["cityPrices"],
                    "priceScope": record["vendor"]["priceScope"],
                    "unit": meta["unit"],
                    "priceDate": day,
                    "source": "AMIS Punjab retail (amis.pk)",
                    "updatedAt": self._fs.SERVER_TIMESTAMP,
                }, merge=True)

        batch.set(self.db.collection("scraped_prices").document(submission_id(day, name)),
                  {"published": True, "publishedAt": self._fs.SERVER_TIMESTAMP}, merge=True)
        batch.commit()

    def log_run(self, summary):
        self.db.collection("scraper_runs").add({**summary, "loggedAt": self._fs.SERVER_TIMESTAMP})


class DryRunStorage:
    """Same interface, but writes JSON files to scraper/output/ instead of Firestore."""

    def __init__(self):
        OUTPUT_DIR.mkdir(exist_ok=True)
        self._history = {}  # crop -> {date: history entry}
        self._submissions = {}

    def previous_entry(self, crop_name, before_day_iso):
        earlier = {d: e for d, e in self._history.get(crop_name, {}).items() if d < before_day_iso}
        return earlier[max(earlier)] if earlier else None

    def approved_unpublished(self):
        return []

    def save_submission(self, record, status):
        self._submissions[submission_id(record["date"], record["crop"])] = {**record, "status": status}
        return True

    def publish(self, record):
        if record["official"]:
            self._history.setdefault(record["crop"], {})[record["date"]] = {
                "price": record["official"]["price"],
                "cityPrices": record["official"]["cityPrices"],
            }

    def log_run(self, summary):
        stamp = summary["startedAt"].replace(":", "-")
        path = OUTPUT_DIR / f"dry_run_{stamp}.json"
        path.write_text(json.dumps({"run": summary, "records": self._submissions},
                                   indent=2, ensure_ascii=False), encoding="utf-8")
        logger.info("Dry run output written to %s", path)


def open_storage(dry_run):
    if dry_run:
        return DryRunStorage()
    cred_path = os.getenv("FIREBASE_SERVICE_ACCOUNT",
                          str(Path(__file__).parent / "serviceAccountKey.json"))
    if not os.path.exists(cred_path):
        raise SystemExit(
            f"Firebase key not found at {cred_path}. Put serviceAccountKey.json in the scraper "
            "folder, set FIREBASE_SERVICE_ACCOUNT, or run with --dry-run."
        )
    return FirestoreStorage(cred_path)
