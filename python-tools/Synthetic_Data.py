#!/usr/bin/env python3
"""Generate sector-specific synthetic cybersecurity benchmark data from Excel.

The program reads the Dimensions worksheet, generates a configurable
number of records for each sector, and writes the results directly to the
'Synthetic Data' sheet of the same workbook, replacing any existing data.

Example:
    python Synthetic_Data.py \
        --workbook "Industry_Benchmarks.xlsx" \
        --records-per-sector 1000 \
        --seed 2026
"""

from __future__ import annotations

import argparse
import random
import re
import numpy as np

from pathlib import Path
from typing import Any, Iterable

from openpyxl import load_workbook


MATURITY_LEVELS = ("mature", "medium", "low")

# Probability that a given dimension is NOT tracked, by maturity level.
# Mature organizations are much more likely to have formal measurement in place.
MEASUREMENT_ABSENT_PROB: dict[str, dict[str, float]] = {
    "MTTD": {"low": 0.65, "medium": 0.30, "mature": 0.08},
    "MTTR": {"low": 0.65, "medium": 0.30, "mature": 0.08},
}

# Ascending severity, matching the labels used in the PCA Dimensions worksheet.
RISK_SCALE = ("Low", "Medium-Low", "Medium", "Medium-High", "High", "High-Critical", "Critical")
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


# ---------------------------------------------------------------------------
# Text-range parsing helpers for the Dimensions worksheet
# ---------------------------------------------------------------------------

# Lookup keys used by DIMENSION_OUTPUTS (first element, lowercased).
# Sheet dimension names may carry extra words (e.g. "MTTD in hours", "Pen Test
# CVEs") and are normalised via prefix matching against this list.
_DIMENSION_KEYS: list[str] = [name.lower() for name, _, _, _ in DIMENSION_OUTPUTS]

_RISK_MAP: dict[str, str] = {
    "low": "Low", "medium-low": "Medium-Low", "medium": "Medium",
    "medium-high": "Medium-High", "high": "High",
    "high-critical": "High-Critical", "critical": "Critical",
}


def _normalize_dimension(name: str) -> str:
    """Map a sheet dimension name to the DIMENSION_OUTPUTS lookup key.

    Handles extra words: "MTTD in hours" → "mttd", "Pen Test CVEs" → "pen test".
    """
    low = name.lower().strip()
    for key in _DIMENSION_KEYS:
        if low.startswith(key):
            return key
    return low


def _parse_count_range(text: str) -> tuple[float, float] | None:
    """Parse 'X to Y', 'X-Y', '< X', or a plain number into a numeric (lo, hi) pair.

    Handles leading-decimal values such as '.5'.
    """
    s = str(text).strip().replace(",", "")

    # "< X" — small positive lower bound
    m = re.match(r"^<\s*(\d*\.?\d+)$", s)
    if m:
        return (0.5, float(m.group(1)))

    # "X to Y" or "X-Y"
    m = re.match(r"^(\d*\.?\d+)\s*(?:to|-)\s*(\d*\.?\d+)$", s)
    if m:
        return (float(m.group(1)), float(m.group(2)))

    try:
        v = float(s)
        return (v, v)
    except ValueError:
        return None


def _parse_fraction_to_pct(text: Any) -> tuple[float, float] | None:
    """Parse a fraction (0–1) or fraction range and convert to percentage (0–100).

    Used for Multiple Frameworks and Privacy Framework where the sheet stores
    values as decimals (0.89 means 89 %).  Values already > 1 are assumed to
    already be percentages and are returned unchanged.
    """
    if text is None:
        return None
    s = str(text).strip().replace(",", "")

    try:
        v = float(s)
        return (v * 100 if v <= 1.0 else v,) * 2
    except ValueError:
        pass

    m = re.match(r"^(\d*\.?\d+)\s*(?:to|-)\s*(\d*\.?\d+)$", s)
    if m:
        lo, hi = float(m.group(1)), float(m.group(2))
        if lo <= 1.0 and hi <= 1.0:
            lo, hi = lo * 100, hi * 100
        return (lo, hi)

    return None


def _parse_risk_range(text: str) -> tuple[str, str] | None:
    """Parse a single risk label into a (label, label) point range."""
    label = _RISK_MAP.get(str(text).strip().lower())
    return (label, label) if label else None


def _parse_range(raw: Any, dimension: str) -> tuple[Any, Any] | None:
    """Dispatch to the appropriate parser for the given (normalised) dimension key."""
    if raw is None:
        return None
    dim = dimension.lower().strip()
    text = str(raw).strip()

    if dim == "residual risk":
        return _parse_risk_range(text)
    if dim in ("multiple frameworks", "privacy framework"):
        return _parse_fraction_to_pct(raw)
    # Everything else (MTTD, MTTR, Vulnerability, Pen Test, budget %, revenue %,
    # training frequency) is stored as plain numbers or "X to Y" in the sheet.
    return _parse_count_range(text)


def parse_pca_dimensions(workbook: Path, sheet_name: str = "Dimensions") -> tuple[list[str], dict[tuple[str, str, str], tuple[Any, Any]]]:
    """Parse the Dimensions worksheet.

    Layout:
        Row 2: sector names starting at column D (column index 4).
        Column B: dimension name on the first row of each maturity block.
        Column C: maturity label — mature / medium / low.

    Cell values are plain numbers or 'X to Y' ranges already expressed in the
    output unit (hours for MTTD/MTTR, months for training frequency, percentages
    for budget/revenue, fractions for framework adoption).  Dimension names may
    carry extra words and are normalised to DIMENSION_OUTPUTS lookup keys.
    """
    wb = load_workbook(workbook, read_only=False, data_only=True)
    if sheet_name not in wb.sheetnames:
        raise ValueError(
            f"Worksheet {sheet_name!r} was not found. Available sheets: {wb.sheetnames}"
        )

    ws = wb[sheet_name]

    # Row 2: sector names in columns D onward (1-based index 4+)
    sector_columns: dict[str, int] = {}
    for col in range(4, ws.max_column + 1):
        value = ws.cell(2, col).value
        if value:
            sector_columns[normalize_sector(str(value))] = col

    ranges: dict[tuple[str, str, str], tuple[Any, Any]] = {}
    current_dimension = ""
    current_dim_key = ""
    skipped: list[str] = []

    for row in range(3, ws.max_row + 1):
        dim_cell = ws.cell(row, 2).value   # column B: dimension name
        mat_cell = ws.cell(row, 3).value   # column C: maturity label

        if dim_cell:
            current_dimension = clean_text(dim_cell)
            current_dim_key = _normalize_dimension(current_dimension)

        maturity = clean_text(mat_cell).lower() if mat_cell else ""
        if maturity not in MATURITY_LEVELS or not current_dim_key:
            continue

        for sector, col in sector_columns.items():
            raw = ws.cell(row, col).value
            parsed = _parse_range(raw, current_dim_key)
            if parsed is not None:
                ranges[(current_dim_key, maturity, sector)] = parsed
            elif raw is not None:
                skipped.append(f"{current_dimension}/{maturity}/{sector}: {raw!r}")

    if not ranges:
        raise ValueError("No sector/maturity dimension ranges were found in the worksheet.")

    if skipped:
        print(f"Warning: {len(skipped)} value(s) could not be parsed and were skipped:")
        for s in skipped[:10]:
            print(f"  {s}")

    return list(sector_columns.keys()), ranges


def truncated_normal(low, high, size):
    mean = (high + low) / 2
    std_dev = (high - low) / 10
    if std_dev == 0:
        return np.full(size, mean)
    rng = np.random.default_rng()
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
                absent_prob = MEASUREMENT_ABSENT_PROB.get(dimension, {}).get(maturity, 0.0)
                if absent_prob and rng.random() < absent_prob:
                    row[column] = None
                    continue
                low, high = get_range(ranges, dimension, maturity, sector)
                row[column] = sample_value(low, high, rng, kind, decimals)
            yield row


SYNTHETIC_SHEET = "Synthetic Data"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--workbook", type=Path, required=True,
                        help="Excel workbook containing the PCA Dimensions worksheet")
    parser.add_argument("--sheet", default="Dimensions",
                        help="Dimensions worksheet name (default: Dimensions)")
    parser.add_argument("--records-per-sector", type=int, default=1000,
                        help="Records generated for each sector")
    parser.add_argument("--seed", type=int, default=None,
                        help="Optional random seed for reproducible output")
    args = parser.parse_args()

    if args.records_per_sector <= 0:
        parser.error("--records-per-sector must be greater than zero")
    if not args.workbook.exists():
        parser.error(f"Workbook does not exist: {args.workbook}")

    rng = random.Random(args.seed)
    sectors, ranges = parse_pca_dimensions(args.workbook, args.sheet)

    fieldnames = ["Organization", "Sector", "Maturity"] + [column for _, column, _, _ in DIMENSION_OUTPUTS]

    wb = load_workbook(args.workbook)
    if SYNTHETIC_SHEET in wb.sheetnames:
        del wb[SYNTHETIC_SHEET]
    ws = wb.create_sheet(SYNTHETIC_SHEET)

    ws.append(fieldnames)
    count = 0
    for row in generate_rows(sectors, ranges, args.records_per_sector, rng):
        ws.append([row.get(field) for field in fieldnames])
        count += 1

    wb.save(args.workbook)

    print(f"Generated {count:,} records across {len(sectors)} sectors.")
    print(f"Written to '{SYNTHETIC_SHEET}' sheet in: {args.workbook.resolve()}")


if __name__ == "__main__":
    main()
