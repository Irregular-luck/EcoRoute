"""Collect single-month Bengaluru reports from the KSPCB public archive."""
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from pathlib import Path
from urllib.parse import urljoin

import requests
from bs4 import BeautifulSoup

ARCHIVE = "https://kspcb.karnataka.gov.in/environmental-monitoring/noise"
CACHE = Path("tmp/pdfs")


def download(entry):
    month, url = entry
    path = CACHE / f"{month}.pdf"
    if path.exists():
        return
    if url.startswith("https://drive.google.com/file/d/"):
        url = "https://drive.google.com/uc?export=download&id=" + url.split("/")[5]
    try:
        response = requests.get(url, timeout=20)
        response.raise_for_status()
        if not response.content.startswith(b"%PDF"):
            raise ValueError("Expected PDF")
        path.write_bytes(response.content)
    except (requests.RequestException, ValueError) as error:
        print(month, type(error).__name__, flush=True)


def collect():
    CACHE.mkdir(parents=True, exist_ok=True)
    response = requests.get(ARCHIVE, timeout=20)
    response.raise_for_status()
    reports = {}
    for link in BeautifulSoup(response.content, "html.parser").select("a[href]"):
        if "Continuous Noise Monitoring Data of Bangalore City" not in link.text:
            continue
        try:
            date = datetime.strptime(link.text.split(" - ")[-1].strip(), "%B %Y")
        except ValueError:
            continue
        if datetime(2021, 6, 1) <= date <= datetime(2026, 10, 1):
            reports[date.strftime("%Y-%m")] = urljoin(ARCHIVE, link["href"])
    with ThreadPoolExecutor(max_workers=3) as pool:
        list(pool.map(download, reports.items()))
    print("Monthly reports cached:", len(list(CACHE.glob("*.pdf"))))


if __name__ == "__main__":
    collect()
