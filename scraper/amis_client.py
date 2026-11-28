"""Reads real prices from the AMIS Punjab website (www.amis.pk) with Playwright.

Two sources:
  * Wholesale (official) prices: one page per crop listing every market city
    with Min / Max / FQP (average) in Rs per 100 kg.
  * Retail (vendor) prices: the "District wise Retail Prices" report, a
    multi-page table of Min / Max in Rs per kg for each district.

Any date can be requested, which is how history is backfilled.
Nothing here invents numbers: if a page fails, the method raises and the
caller logs it.
"""

import asyncio
import datetime
import logging
import re

from playwright.async_api import async_playwright

from config import REQUEST_DELAY_SECONDS, RETAIL_URL, WHOLESALE_URL

logger = logging.getLogger(__name__)

PAGE_TIMEOUT_MS = 60_000

# Returns the rows of the wholesale price table (the one whose header starts with "Dated:").
_JS_WHOLESALE_ROWS = """
() => {
  const t = [...document.querySelectorAll('table')]
    .find(t => t.rows.length > 1 && t.rows[0].innerText.trim().startsWith('Dated:'));
  return t ? [...t.rows].map(r => [...r.cells].map(c => c.innerText.trim())) : null;
}
"""

# Returns the rows of the retail report table (the one with a "Crop Name" row).
_JS_RETAIL_ROWS = """
() => {
  for (const t of document.querySelectorAll('table')) {
    const rows = [...t.rows].map(r => [...r.cells].map(c => c.innerText.trim()));
    if (rows.length > 3 && rows.some(r => r[0] === 'Crop Name')) return rows;
  }
  return null;
}
"""


class AmisError(Exception):
    """A page could not be loaded or did not look like we expected."""


def _to_number(text):
    """'13,750' -> 13750.0 ; '-', '', '0' -> None."""
    cleaned = (text or "").replace(",", "").replace("\xa0", "").strip()
    if cleaned in ("", "-"):
        return None
    try:
        value = float(cleaned)
    except ValueError:
        return None
    return value if value > 0 else None


def _clean_city(text):
    """'1\xa0Lahore' -> 'Lahore'."""
    return re.sub(r"^\d+\s*", "", (text or "").replace("\xa0", " ")).strip()


class AmisClient:
    """Use as: async with AmisClient() as amis: await amis.wholesale(...)"""

    async def __aenter__(self):
        self._pw = await async_playwright().start()
        self._browser = await self._pw.chromium.launch(headless=True)
        self._page = await self._browser.new_page()
        self._page.set_default_timeout(PAGE_TIMEOUT_MS)
        return self

    async def __aexit__(self, *exc):
        await self._browser.close()
        await self._pw.stop()

    async def _pause(self):
        await asyncio.sleep(REQUEST_DELAY_SECONDS)

    async def _wait_for_text(self, wanted: str, what: str):
        """Polls until the page shows `wanted`.

        Submitting the date form reloads the page. On a fast connection the
        reload can happen mid-check, which makes Playwright's built-in waiters
        fail instantly ("execution context was destroyed"), so errors during
        the reload are ignored and we simply check again.
        """
        loop = asyncio.get_running_loop()
        deadline = loop.time() + PAGE_TIMEOUT_MS / 1000
        last_error, last_seen = None, ""
        while loop.time() < deadline:
            try:
                text = await self._page.evaluate("document.body ? document.body.innerText : ''")
                if wanted in text:
                    return
                match = re.search(r"Dated:\S+", text)
                last_seen = match.group(0) if match else last_seen
            except Exception as e:  # page is navigating; try again shortly
                last_error = e
            await asyncio.sleep(0.5)
        detail = f"; page showed {last_seen}" if last_seen else ""
        if last_error:
            detail += f"; last error: {str(last_error).splitlines()[0][:150]}"
        raise AmisError(f"{what} never showed {wanted}{detail}")

    # ── Wholesale ──────────────────────────────────────────────────────────

    async def wholesale(self, commodity_id: int, day: datetime.date) -> dict:
        """Returns {amis_city_name: {"min": x, "max": y, "fqp": z}} for one crop
        on one day. Cities without a price that day are left out."""
        page = self._page
        await page.goto(WHOLESALE_URL.format(commodity_id=commodity_id))
        await self._pause()

        # Pick the date with the page's own "Enter date" box + "Show prices" button.
        await page.evaluate(
            """(v) => {
                const box = document.getElementById('ctl00_cphPage_DateTextBox');
                const btn = document.getElementById('ctl00_cphPage_ReminderButton');
                if (!box || !btn) throw new Error('date controls not found');
                box.value = v;
                document.getElementById('aspnetForm').requestSubmit(btn);
            }""",
            day.strftime("%m/%d/%Y"),
        )
        wanted = day.strftime("Dated:%d-%m-%Y")
        await self._wait_for_text(wanted, f"wholesale page for commodity {commodity_id}")

        # The HTML streams in, so the "Dated:" header can appear before all rows
        # have arrived. Wait for the full load, then until the table stops growing.
        await page.wait_for_load_state("load")
        rows, previous_count = None, -1
        for _ in range(20):
            rows = await page.evaluate(_JS_WHOLESALE_ROWS)
            count = len(rows) if rows else 0
            if count > 1 and count == previous_count:
                break
            previous_count = count
            await asyncio.sleep(0.5)
        if not rows:
            raise AmisError(f"wholesale table missing for commodity {commodity_id} on {day}")

        header = [h.lower() for h in rows[0]]
        if not (len(header) >= 5 and header[2] == "min" and header[3] == "max" and header[4] == "fqp"):
            raise AmisError(f"unexpected wholesale table header: {rows[0]}")

        result = {}
        for cells in rows[1:]:
            if len(cells) < 5:
                continue
            city = _clean_city(cells[0])
            entry = {"min": _to_number(cells[2]), "max": _to_number(cells[3]), "fqp": _to_number(cells[4])}
            if city and any(entry.values()):
                result[city] = entry
        await self._pause()
        return result

    # ── Retail ─────────────────────────────────────────────────────────────

    async def retail(self, day: datetime.date) -> dict:
        """Returns {crop_row_name: {district_name: {"min": x, "max": y}}} for one day,
        reading every page of the report."""
        page = self._page
        await page.goto(RETAIL_URL)
        await self._pause()
        await page.fill("#PriceDistrict_ctl08_ctl03_txtValue", day.strftime("%m/%d/%Y"))
        await page.click("#PriceDistrict_ctl08_ctl00")  # "View Report"

        rows = await self._wait_for_retail_rows(previous_first_crop=None)

        result = {}
        self._parse_retail_rows(rows, result)
        # The report's "of N" page count grows as it renders more pages, so
        # re-read it after every page instead of trusting the first value.
        page_no = 1
        while page_no < await self._retail_page_count() and page_no < 20:
            page_no += 1
            first_crop = self._first_retail_crop(rows)
            await self._pause()
            box = "#PriceDistrict_ctl09_ctl00_CurrentPage"
            await page.fill(box, str(page_no))
            await page.press(box, "Enter")
            rows = await self._wait_for_retail_rows(previous_first_crop=first_crop)
            self._parse_retail_rows(rows, result)

        if not result:
            raise AmisError(f"retail report for {day} had no rows")
        await self._pause()
        return result

    async def _retail_page_count(self) -> int:
        text = await self._page.evaluate("document.body.innerText")
        match = re.search(r"\bof\s+(\d+)", text)
        return int(match.group(1)) if match else 1

    @staticmethod
    def _first_retail_crop(rows):
        start = next(i for i, r in enumerate(rows) if r and r[0] == "Crop Name")
        return rows[start + 1][0] if len(rows) > start + 1 else None

    async def _wait_for_retail_rows(self, previous_first_crop):
        """Polls until the report table is rendered (and, when paging, until it
        shows a different page than before)."""
        deadline = asyncio.get_running_loop().time() + PAGE_TIMEOUT_MS / 1000
        while asyncio.get_running_loop().time() < deadline:
            text = await self._page.evaluate("document.body.innerText")
            if "rsReportParameterTypeMismatch" in text or "is not valid" in text:
                raise AmisError("retail report rejected the date parameter")
            rows = await self._page.evaluate(_JS_RETAIL_ROWS)
            if rows and any(r and r[0] == "Crop Name" for r in rows):
                if previous_first_crop is None or self._first_retail_crop(rows) != previous_first_crop:
                    return rows
            await asyncio.sleep(1)
        raise AmisError("retail report did not load in time")

    @staticmethod
    def _parse_retail_rows(rows, result):
        # Header layout: a row ['', 'Lahore', 'Shekhupura', ...] then
        # ['Crop Name', 'MIN', 'MAX', 'MIN', 'MAX', ...], then one row per crop.
        crop_header_idx = next(i for i, r in enumerate(rows) if r and r[0] == "Crop Name")
        districts = None
        for r in reversed(rows[:crop_header_idx]):
            names = [c for c in r[1:] if c]
            if len(names) > 5:
                districts = r[1:]
                break
        if not districts:
            raise AmisError("retail report: district header row not found")

        for r in rows[crop_header_idx + 1:]:
            if not r or not r[0]:
                continue
            crop = r[0]
            values = r[1:]
            per_district = {}
            for i, district in enumerate(districts):
                if not district or 2 * i + 1 >= len(values):
                    continue
                lo, hi = _to_number(values[2 * i]), _to_number(values[2 * i + 1])
                if lo or hi:
                    per_district[district.strip()] = {"min": lo, "max": hi}
            if per_district:
                result.setdefault(crop, {}).update(per_district)
