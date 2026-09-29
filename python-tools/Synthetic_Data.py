#!/usr/bin/env python3
"""Generate sector-specific synthetic cybersecurity benchmark data from Excel.

The program reads the PCA Dimensions worksheet, generates a configurable
number of records for each sector, and writes the results to CSV.

Example:
    python Synthetic_Data.py \
        --workbook "Industry_Benchmarks.xlsx" \
        --records-per-sector 1000 \
        --output synthetic_data.csv \
        --seed 2026
"""

from __future__ import annotations

import argparse
import csv
import random
import numpy as np

from pathlib import Path
from typing import Any, Iterable

from openpyxl import load_workbook


MATURITY_LEVELS = ("mature", "medium", "low")

# Ascending severity, matching the labels used in the PCA Dimensions worksheet.
RISK_SCALE = ("Low", "Medium-Low", "Medium", "Medium-High", "High", "Critical")
RISK_SCALE_INDEX = {label.lower(): index for index, label in enumerate(RISK_SCALE)}

# Dimensions read from the PCA Dimensions worksheet, in output order:
# (worksheet dimension name, output column, value kind, decimal places).
# kind "risk" samples an index along RISK_SCALE; "int"/"float" sample a
# number from a normal distribution truncated to the sector's Low-High range.
DIMENSION_OUTPUTS = (
    ("MTTD", "MTTD (hours)", "float", 2),
    ("MTTR", "MTTR (hours)", "float", 2),
    ("Residual Risk", "Residual Risk", "risk", None),
    ("Vulnerability", "Vulnerability", "int", None),
    ("Pen Test", "Pen Test Remaining Issues", "int", None),
    ("Cybersecurity % of IT budget", "Cybersecurity % of IT Budget", "float", 2),
    ("Cybersecurity as % of total revenue", "Cybersecurity % of Total Revenue", "float", 3),
    ("Cyber training frequency", "Cyber Training Frequency (months)", "int", None),
    ("Multiple frameworks", "Multiple Frameworks (%)", "float", 2),
    ("Privacy framework", "Privacy Framework (%)", "float", 2),
)

# Extra vocabulary creates millions of possible names before numeric fallback.
NAME_PREFIXES = {
    "Finance": [
        "Apex", "Atlas", "Beacon", "Bluecrest", "Cedar", "Crown", "Evergreen",
        "Granite", "Harbour", "Keystone", "Liberty", "Meridian", "Northstar",
        "Oakmont", "Pinnacle", "Prosperity", "Sterling", "Summit", "Vanguard",
        "Westbridge", "Clearwater", "Stonegate", "Redwood", "Ironwood",
    ],
    "Healthcare": [
        "Aster", "Carewell", "Evercare", "Greenleaf", "Harmony", "Horizon",
        "Lifeline", "Medora", "Northwell", "NovaCare", "Oakridge", "Optima",
        "PrimeHealth", "Riverbend", "Sage", "SilverCross", "Unity", "Vitalis",
        "WellSpring", "Willow", "BrightPath", "Cura", "HealthBridge", "Solace",
    ],
    "Public": [
        "Civic", "Commonwealth", "Community", "County", "Crown", "District",
        "Federal", "Frontier", "Gateway", "Harbour", "Heritage", "Metro",
        "Municipal", "National", "Northern", "Provincial", "Regional", "State",
        "Union", "Western", "Capital", "Public", "Central", "Intercity",
    ],
    "Manufacturing": [
        "Alloy", "Apex", "Atlas", "Core", "Forge", "Foundry", "Granite",
        "Ironclad", "Keystone", "Machina", "Northstar", "Precision", "Prime",
        "Redline", "Rivet", "Steelworks", "Summit", "Titan", "Vector",
        "Westline", "Industrial", "ProForm", "Millstone", "BlueForge",
    ],
    "Energy": [
        "Aurora", "BlueRiver", "BrightGrid", "ClearSky", "EcoVolt", "Evergreen",
        "Frontier", "GeoCore", "GreenPeak", "Helios", "Hydra", "Lumina",
        "NorthGrid", "Nova", "Powercrest", "Solara", "Terra", "Vertex",
        "WestWind", "Zenith", "GridStone", "SunHarbour", "VoltEdge", "ArcLight",
    ],
    "Transport": [
        "Aero", "Atlas", "BlueLine", "Bridgeway", "CargoLink", "Coastal",
        "Continental", "CrossRoad", "Express", "Fleetway", "Gateway", "Harbour",
        "Interstate", "Metro", "Northbound", "Pacific", "Rapid", "Skyway",
        "Transit", "Waypoint", "RailBridge", "RoadStar", "Vector", "WestRoute",
    ],
    "Education": [
        "Academy", "Beacon", "Brighton", "Cedar", "Central", "Cornerstone",
        "Discovery", "Evergreen", "Frontier", "Grandview", "Heritage", "Horizon",
        "Knowledge", "Lakeside", "Maple", "Northfield", "Oakridge", "Pioneer",
        "Riverside", "Summit", "Westlake", "Scholars", "Learning", "Newbridge",
    ],
    "IT Services": [
        "Apex", "Binary", "BlueCloud", "ByteWorks", "Cipher", "CloudBridge",
        "CoreLogic", "DataForge", "Digital", "EdgePoint", "Hyperion", "InfiniTech",
        "LogicWorks", "Nexa", "Northstar", "Nova", "Quantum", "Signal",
        "TechNova", "Vertex", "CodeHarbour", "StackWorks", "Synapse", "Vector",
    ],
    "Hospitality": [
        "Amber", "Azure", "Cedar", "Coastal", "Crown", "Emerald", "Grand",
        "Harbour", "Heritage", "Horizon", "Lakeside", "Maple", "Meadow",
        "Oasis", "Pacific", "Premier", "Regency", "Royal", "Silver", "Summit",
        "Vista", "Willow", "Sunset", "Northshore",
    ],
}

SECTOR_TERMS = {
    "Finance": ["Capital", "Credit", "Financial", "Holdings", "Investments", "Trust", "Advisors", "Banking"],
    "Healthcare": ["Health", "Medical", "Care", "Clinical", "Wellness", "Health Network", "Health Services", "Diagnostics"],
    "Public": ["Services", "Authority", "Commission", "Agency", "Administration", "Council", "Department", "Office"],
    "Manufacturing": ["Industries", "Manufacturing", "Works", "Engineering", "Fabrication", "Components", "Products", "Systems"],
    "Energy": ["Energy", "Power", "Utilities", "Renewables", "Grid Services", "Resources", "Generation", "Energy Systems"],
    "Transport": ["Logistics", "Transit", "Transport", "Freight", "Mobility", "Rail", "Shipping", "Fleet Services"],
    "Education": ["University", "College", "Institute", "Academy", "Learning Network", "Schools", "Education Group", "Training Centre"],
    "IT Services": ["Technologies", "Digital", "Systems", "Networks", "Cloud Services", "Cyber Solutions", "Data Services", "Software"],
    "Hospitality": ["Hotels", "Resorts", "Hospitality", "Lodging", "Guest Services", "Hotel Group", "Suites", "Travel Group"],
}

NAME_SUFFIXES = [
    "Group", "Partners", "Corporation", "Enterprises", "International", "Solutions",
    "Alliance", "Collective", "Network", "Associates", "Company", "Holdings",
]

REGION_WORDS = [
    "Atlantic", "Central", "Eastern", "Great Lakes", "Northern", "Pacific",
    "Prairie", "Southern", "Western", "National", "Regional", "Metropolitan",
]


def clean_text(value: Any) -> str:
    if value is None:
        return ""
    return str(value).strip().replace("–", "-").replace("—", "-")


def normalize_sector(value: str) -> str:
    aliases = {
        "public sector": "Public",
        "it": "IT Services",
        "information technology": "IT Services",
        "transportation": "Transport",
    }
    text = clean_text(value)
    return aliases.get(text.lower(), text)


def parse_pca_dimensions(workbook: Path, sheet_name: str = "PCA Dimensions") -> tuple[list[str], dict[tuple[str, str, str], tuple[Any, Any]]]:
    """Parse the PCA Dimensions worksheet.

    Layout: row 2 gives one sector name per pair of columns (Low, High),
    starting at column C. Column A gives the dimension name on the first
    row of each three-row maturity block (column B: mature/medium/low).
    """
    wb = load_workbook(workbook, read_only=False, data_only=True)
    if sheet_name not in wb.sheetnames:
        raise ValueError(f"Worksheet {sheet_name!r} was not found. Available sheets: {wb.sheetnames}")

    ws = wb[sheet_name]
    sector_columns: dict[str, tuple[int, int]] = {}
    for col in range(3, ws.max_column + 1):
        value = ws.cell(2, col).value
        if value:
            sector_columns[normalize_sector(str(value))] = (col, col + 1)

    ranges: dict[tuple[str, str, str], tuple[Any, Any]] = {}
    current_dimension = ""

    for row in range(4, ws.max_row + 1):
        dimension_cell = ws.cell(row, 1).value
        maturity_cell = ws.cell(row, 2).value

        if dimension_cell:
            current_dimension = clean_text(dimension_cell)

        maturity = clean_text(maturity_cell).lower()
        if maturity not in MATURITY_LEVELS or not current_dimension:
            continue

        for sector, (low_col, high_col) in sector_columns.items():
            low = ws.cell(row, low_col).value
            high = ws.cell(row, high_col).value
            ranges[(current_dimension.lower(), maturity, sector)] = (low, high)

    if not ranges:
        raise ValueError("No sector/maturity dimension ranges were found in the worksheet.")

    return list(sector_columns.keys()), ranges


def truncated_normal(low, high, size):
    mean = (high + low) / 2
    rng = np.random.default_rng()
    std_dev = (high - low) / 10
    data = rng.normal(loc=mean, scale=std_dev, size=size)
    out_of_bounds = (data < low) | (data > high)

    while np.any(out_of_bounds):
        num_missing = np.sum(out_of_bounds)
        data[out_of_bounds] = rng.normal(loc=mean, scale=std_dev, size=num_missing)
        out_of_bounds = (data < low) | (data > high)

    return data


def sample_risk_scale(low: Any, high: Any, rng: random.Random) -> str:
    lo_idx, hi_idx = sorted((RISK_SCALE_INDEX[clean_text(low).lower()], RISK_SCALE_INDEX[clean_text(high).lower()]))
    if lo_idx == hi_idx:
        return RISK_SCALE[lo_idx]
    sampled = truncated_normal(lo_idx, hi_idx, 1)[0]
    index = max(lo_idx, min(hi_idx, round(sampled)))
    return RISK_SCALE[index]

def sample_numeric(low: Any, high: Any, rng: random.Random, kind: str, decimals: int | None) -> float | int:
    lo, hi = sorted((float(low), float(high)))
    value = truncated_normal(lo, hi, 1)[0]
    if kind == "int":
        return int(round(value))
    return round(value, decimals)


def sample_value(low: Any, high: Any, rng: random.Random, kind: str, decimals: int | None) -> Any:
    if kind == "risk":
        return sample_risk_scale(low, high, rng)
    return sample_numeric(low, high, rng, kind, decimals)


def get_range(ranges: dict[tuple[str, str, str], tuple[Any, Any]], dimension: str, maturity: str, sector: str) -> tuple[Any, Any]:
    key = (dimension.lower(), maturity, sector)
    if key not in ranges:
        raise KeyError(f"Missing Dimensions value for dimension={dimension!r}, maturity={maturity!r}, sector={sector!r}")
    return ranges[key]


def generate_company_name(sector: str, used: set[str], rng: random.Random) -> str:
    prefixes = NAME_PREFIXES.get(sector, ["Apex", "Atlas", "Pioneer", "Summit"])
    terms = SECTOR_TERMS.get(sector, ["Enterprises", "Services", "Solutions"])

    patterns = (
        lambda: f"{rng.choice(prefixes)} {rng.choice(terms)}",
        lambda: f"{rng.choice(REGION_WORDS)} {rng.choice(prefixes)} {rng.choice(terms)}",
        lambda: f"{rng.choice(prefixes)} {rng.choice(terms)} {rng.choice(NAME_SUFFIXES)}",
        lambda: f"{rng.choice(prefixes)} {rng.choice(REGION_WORDS)} {rng.choice(terms)}",
        lambda: f"{rng.choice(prefixes)}-{rng.choice(prefixes)} {rng.choice(terms)}",
    )

    for _ in range(100):
        candidate = rng.choice(patterns)()
        if candidate not in used:
            used.add(candidate)
            return candidate

    # Guaranteed uniqueness even after the vocabulary combinations are used.
    base = f"{rng.choice(prefixes)} {rng.choice(terms)}"
    serial = 2
    candidate = f"{base} {serial}"
    while candidate in used:
        serial += 1
        candidate = f"{base} {serial}"
    used.add(candidate)
    return candidate


def balanced_maturities(count: int, rng: random.Random) -> list[str]:
    base, remainder = divmod(count, 3)
    values = ["mature"] * base + ["medium"] * base + ["low"] * base
    values.extend(MATURITY_LEVELS[:remainder])
    rng.shuffle(values)
    return values


def generate_rows(
    sectors: list[str],
    ranges: dict[tuple[str, str, str], tuple[Any, Any]],
    records_per_sector: int,
    rng: random.Random,
) -> Iterable[dict[str, Any]]:
    used_names: set[str] = set()

    for sector in sectors:
        for maturity in balanced_maturities(records_per_sector, rng):
            row: dict[str, Any] = {
                "Organization": generate_company_name(sector, used_names, rng),
                "Sector": sector,
                "Maturity": maturity.title(),
            }
            for dimension, column, kind, decimals in DIMENSION_OUTPUTS:
                low, high = get_range(ranges, dimension, maturity, sector)
                row[column] = sample_value(low, high, rng, kind, decimals)
            yield row


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--workbook", type=Path, required=True, help="Excel workbook containing the PCA Dimensions worksheet")
    parser.add_argument("--sheet", default="PCA Dimensions", help="PCA Dimensions worksheet name (default: PCA Dimensions)")
    parser.add_argument("--records-per-sector", type=int, default=1000, help="Records generated for each sector")
    parser.add_argument("--output", type=Path, default=Path("Industry_Benchmarks_Synthetic_Data.csv"), help="Output CSV path")
    parser.add_argument("--seed", type=int, default=None, help="Optional random seed for reproducible output")
    args = parser.parse_args()

    if args.records_per_sector <= 0:
        parser.error("--records-per-sector must be greater than zero")
    if not args.workbook.exists():
        parser.error(f"Workbook does not exist: {args.workbook}")

    rng = random.Random(args.seed)
    sectors, ranges = parse_pca_dimensions(args.workbook, args.sheet)
    rows = generate_rows(sectors, ranges, args.records_per_sector, rng)

    fieldnames = ["Organization", "Sector", "Maturity"] + [column for _, column, _, _ in DIMENSION_OUTPUTS]

    args.output.parent.mkdir(parents=True, exist_ok=True)
    count = 0
    with args.output.open("w", newline="", encoding="utf-8-sig") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames)
        writer.writeheader()
        for row in rows:
            writer.writerow(row)
            count += 1

    print(f"Generated {count:,} records across {len(sectors)} sectors.")
    print(f"CSV written to: {args.output.resolve()}")


if __name__ == "__main__":
    main()
