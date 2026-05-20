from __future__ import annotations

import json
import re
from pathlib import Path

from pypdf import PdfReader


SOURCE = Path(
    "/Users/kimminsu/Documents/2026 광주지구 학사주소록.xlsx - Google Sheets.pdf"
)
OUTPUT = Path("outputs/phone_match/phone_matches.json")

NAME_RE = re.compile(r"([가-힣](?:[ \t]{0,3}[가-힣]){1,5}\(전\))")
PHONE_RE = re.compile(
    r"(?:0\d{1,2}|01[016789]|070|050\d?|02|\d{3})[- ]\d{3,4}[- ]\d{4}"
    r"(?:\([A-Za-z가-힣]\))?"
)


def normalize_name(value: str) -> str:
    return re.sub(r"\s+", "", value)


def normalize_phone(value: str) -> str:
    return re.sub(r"(?<=\d) (?=\d)", "-", value)


def extract_records() -> list[dict[str, str | int]]:
    reader = PdfReader(SOURCE)
    records: list[dict[str, str | int]] = []

    for page_number, page in enumerate(reader.pages, start=1):
        text = page.extract_text(extraction_mode="layout")
        for line in text.splitlines():
            if "(전)" not in line:
                continue

            names = [normalize_name(match.group(1)) for match in NAME_RE.finditer(line)]
            if not names:
                continue

            phones = [normalize_phone(phone) for phone in PHONE_RE.findall(line)]
            phone = phones[0] if phones else ""

            for name in names:
                records.append(
                    {
                        "page": page_number,
                        "name": name,
                        "phone": phone,
                    }
                )

    return records


def main() -> None:
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    records = extract_records()
    OUTPUT.write_text(json.dumps(records, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"wrote {len(records)} records to {OUTPUT}")


if __name__ == "__main__":
    main()
