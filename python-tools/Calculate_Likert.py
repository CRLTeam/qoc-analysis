"""Convert synthetic benchmark data into 7-point Likert scores using rounded Z-score-derived cutoffs.

For each scorable dimension, every record's value is converted to a Z-score
against the mean/standard deviation of that dimension across the whole
`Synthetic Data` sheet, then binned using nonnegative, upward-rounded raw cutoffs.
Dimensions where a lower raw value is the better outcome (e.g. MTTD, Vulnerability)
have their Z-score sign flipped first, so a Likert score of 7 always means "best"
and 2 always means "worst measured", regardless of the dimension's underlying direction.

Score 1 is reserved for "Not Measured / N/A" and is treated as worse than any
measured value, regardless of the dimension.

Running this script adds or replaces two sheets in `Industry_Benchmarks.xlsx`:
`Likert Mapping` (the per-record scores) and `Likert Scale` (a legend describing,
per dimension, what raw range or category each of the 1-7 scores corresponds to).
"""

from __future__ import annotations

import math
import statistics
from bisect import bisect_left
from decimal import Decimal, ROUND_CEILING
from pathlib import Path
from typing import Any

from openpyxl import load_workbook
from openpyxl.styles import Font, PatternFill
from openpyxl.utils import get_column_letter

INPUT_FILE = Path("../Industry_Benchmarks.xlsx")
SOURCE_SHEET = "Synthetic Data"
OUTPUT_SHEET = "Likert Mapping"
SCALE_SHEET = "Likert Scale"

IDENTIFIER_FIELDS = ["Organization", "Sector", "Maturity"]

# Ascending severity, matching the labels Synthetic_Data.py writes for Residual Risk.
RISK_SCALE = ("Low", "Medium-Low", "Medium", "Medium-High", "High", "High-Critical", "Critical")
RISK_SCALE_INDEX = {label.lower(): index for index, label in enumerate(RISK_SCALE)}

# Direct ordinal mapping from each risk label to a Likert score (2–7).
# 7 labels share 6 measured bins; High-Critical and Critical both map to
# score 2 (worst) since both represent unacceptable risk levels.
RESIDUAL_RISK_LIKERT: dict[str, int] = {
    "Low": 7,
    "Medium-Low": 6,
    "Medium": 6,
    "Medium-High": 5,
    "High": 4,
    "High-Critical": 3,
    "Critical": 2,
}

# Each dimension to score, and whether a HIGHER raw value is the better outcome.
# Where False, the Z-score is negated before binning so 7 still means "best".
FIELDS_TO_SCORE: dict[str, bool] = {
    "MTTD (hours)": False,
    "MTTR (hours)": False,
    "Residual Risk": False,
    "Vulnerability": False,
    "Pen Test Remaining Issues": False,
    "Cybersecurity % of IT Budget": True,
    "Cybersecurity % of Total Revenue": True,
    "Cyber Training Frequency (months)": False,
    "Multiple Frameworks (%)": True,
    "Privacy Framework (%)": True,
}

# 5 breakpoints → 6 bins → Likert scores 2-7. Score 1 is reserved for Not Measured.
LIKERT_BREAKPOINTS = (-1.5, -0.75, 0.0, 0.75, 1.5)

NOT_MEASURED_LABEL = "Not Measured / N/A"


def normalize_text(value: Any) -> str:
    if value is None:
        return ""
    return " ".join(str(value).strip().lower().replace("–", "-").split())


def to_float(value: Any) -> float | None:
    if value is None or value == "":
        return None
    if isinstance(value, (int, float)):
        return float(value)

    text = str(value).strip().replace(",", "")
    if text.endswith("%"):
        text = text[:-1].strip()
    try:
        return float(text)
    except ValueError:
        return None


def to_numeric(field: str, raw_value: Any) -> float | None:
    if field == "Residual Risk":
        index = RISK_SCALE_INDEX.get(normalize_text(raw_value))
        return float(index) if index is not None else None
    value = to_float(raw_value)
    return value if value is not None and math.isfinite(value) and value >= 0 else None


def zscore_to_likert(z: float) -> int:
    """Map a Z-score to a Likert score 2-7. Score 1 is reserved for Not Measured."""
    for score, breakpoint in enumerate(LIKERT_BREAKPOINTS, start=2):
        if z <= breakpoint:
            return score
    return 7


COUNT_FIELDS = {"Vulnerability", "Pen Test Remaining Issues"}


def round_up_nice(field: str, value: float) -> float:
    """Round upward using 1, 2, 5 times powers of ten as increments."""
    if value <= 0:
        return 0.0
    target = value / 10  # approximately two significant digits or fewer
    power = 10 ** math.floor(math.log10(target))
    step = next((m * power for m in (1, 2, 5, 10)
                 if m * power >= target), 10 * power)
    minimum = 1 if field in COUNT_FIELDS else 0.01
    step = max(minimum, step)
    d = Decimal(str(step))
    return float((Decimal(str(value)) / d).to_integral_value(
        rounding=ROUND_CEILING) * d)


def calculate_boundaries(field: str, mean: float, stdev: float) -> list[float]:
    """Compute five nonnegative, human-rounded raw cutoffs from Z-score breakpoints.

    When clamping negative raw values to zero would produce one or more zero
    boundaries, all zeros are replaced with evenly-spaced sub-boundaries in
    (0, first_nz) so that every Likert score 2-7 maps to a distinct interval
    that starts above zero.
    """
    raw = [round_up_nice(field, max(0.0, mean + bp * stdev))
           for bp in LIKERT_BREAKPOINTS]

    n_zero = sum(1 for b in raw if b == 0)
    if n_zero == 0:
        return raw

    first_nz = next(b for b in raw if b > 0)
    non_zero = [b for b in raw if b > 0]

    # Divide (0, first_nz) into n_zero + 1 equal parts; use the interior points.
    step = first_nz / (n_zero + 1)
    subs = []
    for i in range(1, n_zero + 1):
        v = round_up_nice(field, step * i)
        if v >= first_nz:
            v = step * i  # unrounded fallback so it stays strictly below first_nz
        subs.append(v)

    return subs + non_zero


def score_numeric(value: float, boundaries: list[float],
                  higher_is_better: bool) -> int:
    """Return a Likert score 2-7 for a measured value against five boundaries."""
    score = bisect_left(boundaries, value) + 2
    return score if higher_is_better else 9 - score


def format_boundary(field: str, value: float) -> str:
    text = f"{value:,.10f}".rstrip("0").rstrip(".")
    if "%" in field:
        return text + "%"
    if field == "Cyber Training Frequency (months)":
        return text + " mo"
    if "hours" in field:
        return text + " hrs"
    return text


def describe_scale(field: str, mean: float, stdev: float,
                   higher_is_better: bool, boundaries: list[float]) -> list[str]:
    """Return 6 non-overlapping descriptions for Likert scores 2-7 (index 0 → score 2).

    calculate_boundaries guarantees all five boundaries are strictly positive, so
    the first interval is always "0 to X" with X > 0 — no zero or sub-zero labels.
    """
    if field == "Residual Risk":
        by_score: dict[int, list[str]] = {s: [] for s in range(2, 8)}
        for label, score in RESIDUAL_RISK_LIKERT.items():
            by_score[score].append(label)
        return [", ".join(by_score[s]) for s in range(2, 8)]

    if stdev == 0:
        return ["No range"] * 2 + ["All valid values (constant data)"] + ["No range"] * 3

    fmt = lambda x: format_boundary(field, x)

    # Deduplicate consecutive equal boundaries (should not occur after calculate_boundaries
    # fix, but kept as a guard against unexpected edge cases).
    unique: list[float] = []
    for b in boundaries:
        if not unique or b != unique[-1]:
            unique.append(b)

    # Build non-overlapping intervals. The first always starts from 0; every boundary
    # value belongs to the interval whose right edge it is (consistent with bisect_left).
    intervals: list[str] = [f"0 to {fmt(unique[0])}"]
    for low, high in zip(unique, unique[1:]):
        intervals.append(f"> {fmt(low)} to {fmt(high)}")
    intervals.append(f"> {fmt(unique[-1])}")

    # Guard: pad to 6 if residual deduplication shortened the list.
    while len(intervals) < 6:
        intervals.insert(0, intervals[0])

    return intervals if higher_is_better else list(reversed(intervals))


def main() -> None:
    if not INPUT_FILE.exists():
        raise FileNotFoundError(f"Input workbook not found: {INPUT_FILE.resolve()}")

    workbook = load_workbook(INPUT_FILE)
    values_workbook = load_workbook(INPUT_FILE, data_only=True, read_only=True)
    if SOURCE_SHEET not in workbook.sheetnames:
        raise KeyError(
            f"Worksheet '{SOURCE_SHEET}' was not found. "
            f"Available sheets: {workbook.sheetnames}"
        )

    source = values_workbook[SOURCE_SHEET]
    headers = {
        str(cell.value).strip(): cell.column
        for cell in source[1]
        if cell.value is not None
    }

    required = IDENTIFIER_FIELDS + list(FIELDS_TO_SCORE)
    missing = [field for field in required if field not in headers]
    if missing:
        raise KeyError(f"Missing required columns: {missing}")

    # Pass 1: read all rows, convert scorable fields to numerics for stats.
    records: list[dict[str, Any]] = []
    numeric_values: dict[str, list[float]] = {field: [] for field in FIELDS_TO_SCORE}
    unrecognized: dict[str, set[str]] = {field: set() for field in FIELDS_TO_SCORE}

    for row in source.iter_rows(min_row=2, values_only=True):
        if not any(v is not None for v in row):
            continue
        identifiers = [row[headers[field] - 1] for field in IDENTIFIER_FIELDS]
        numerics: dict[str, float | None] = {}

        for field in FIELDS_TO_SCORE:
            raw_value = row[headers[field] - 1]
            numeric = to_numeric(field, raw_value)
            numerics[field] = numeric
            if numeric is None:
                unrecognized[field].add(str(raw_value))
            else:
                numeric_values[field].append(numeric)

        records.append({"identifiers": identifiers, "numerics": numerics})

    values_workbook.close()

    stats = {
        field: (statistics.mean(values), statistics.pstdev(values))
        for field, values in numeric_values.items()
        if values
    }

    cutoffs = {field: calculate_boundaries(field, *stats[field])
               for field in stats if field != "Residual Risk"}

    # Pass 2: score each record (1 = Not Measured, 2-7 = performance band).
    if OUTPUT_SHEET in workbook.sheetnames:
        del workbook[OUTPUT_SHEET]
    output = workbook.create_sheet(OUTPUT_SHEET)

    output_headers = IDENTIFIER_FIELDS + list(FIELDS_TO_SCORE)
    output.append(output_headers)

    header_fill = PatternFill("solid", fgColor="1F4E78")
    header_font = Font(color="FFFFFF", bold=True)
    for cell in output[1]:
        cell.fill = header_fill
        cell.font = header_font

    # Likert Scale legend (score 1 = Not Measured; scores 2-7 = raw ranges).
    if SCALE_SHEET in workbook.sheetnames:
        del workbook[SCALE_SHEET]
    scale_sheet = workbook.create_sheet(SCALE_SHEET)
    scale_sheet.append(["Dimension"] + [str(s) for s in range(1, 8)])
    for cell in scale_sheet[1]:
        cell.fill = header_fill
        cell.font = header_font

    for field, higher_is_better in FIELDS_TO_SCORE.items():
        if field not in stats:
            continue
        mean, stdev = stats[field]
        descriptions = describe_scale(field, mean, stdev, higher_is_better, cutoffs.get(field, []))
        scale_sheet.append([field, NOT_MEASURED_LABEL] + descriptions)

    scale_sheet.freeze_panes = "B2"
    scale_sheet.column_dimensions["A"].width = 34
    for column_number in range(2, 9):
        scale_sheet.column_dimensions[get_column_letter(column_number)].width = 26

    for record in records:
        result = list(record["identifiers"])

        for field, higher_is_better in FIELDS_TO_SCORE.items():
            numeric = record["numerics"][field]
            if numeric is None or field not in stats:
                result.append(1)  # Score 1 = Not Measured
                continue

            mean, stdev = stats[field]
            if stdev == 0:
                result.append(4)
            elif field == "Residual Risk":
                label = RISK_SCALE[int(numeric)]
                result.append(RESIDUAL_RISK_LIKERT.get(label, 4))
            else:
                result.append(score_numeric(numeric, cutoffs[field], higher_is_better))

        output.append(result)

    output.freeze_panes = "D2"
    output.auto_filter.ref = output.dimensions

    widths = {
        "Organization": 34,
        "Sector": 18,
        "Maturity": 12,
    }
    for column_number, field in enumerate(output_headers, start=1):
        width = widths.get(field, max(15, min(34, len(field) + 2)))
        output.column_dimensions[get_column_letter(column_number)].width = width

    workbook.save(INPUT_FILE)

    print(f"Converted {len(records):,} records.")
    print(f"Updated '{OUTPUT_SHEET}' and '{SCALE_SHEET}' in: {INPUT_FILE.resolve()}")

    print("\nZ-score basis per dimension (mean, population std dev):")
    for field in FIELDS_TO_SCORE:
        if field in stats:
            mean, stdev = stats[field]
            print(f"  {field}: mean={mean:.3f}, std={stdev:.3f}")

    # Report dimensions where z-score bins collapsed to zero and were redistributed.
    redistributed = {}
    for field in [f for f in FIELDS_TO_SCORE if f != "Residual Risk" and f in stats]:
        mean, stdev = stats[field]
        raw = [round_up_nice(field, max(0.0, mean + bp * stdev)) for bp in LIKERT_BREAKPOINTS]
        n_zero = sum(1 for b in raw if b == 0)
        if n_zero > 0:
            redistributed[field] = (n_zero, raw, cutoffs[field])

    if redistributed:
        print(f"\nBin redistribution — {len(redistributed)} dimension(s) had z-score bins "
              f"collapse to zero and were broken down:")
        for field, (n_zero, original, adjusted) in redistributed.items():
            orig_str = ", ".join(format_boundary(field, b) for b in original)
            adj_str = ", ".join(format_boundary(field, b) for b in adjusted)
            print(f"  {field}: {n_zero} bin(s) collapsed")
            print(f"    Z-score cutoffs (raw, clamped): [{orig_str}]")
            print(f"    Redistributed cutoffs:          [{adj_str}]")

    print("\nLikert Scale legend (scores 2-7; score 1 = Not Measured):")
    for field, higher_is_better in FIELDS_TO_SCORE.items():
        if field not in stats:
            continue
        mean, stdev = stats[field]
        descriptions = describe_scale(field, mean, stdev, higher_is_better, cutoffs.get(field, []))
        print(f"  {field}:")
        for score, label in enumerate(descriptions, start=2):
            print(f"    {score}: {label}")

    problems = {field: values for field, values in unrecognized.items() if values}
    if problems:
        print("\nUnrecognized values were left blank:")
        for field, values in problems.items():
            sample = sorted(values)[:10]
            print(f"  {field}: {sample}")


if __name__ == "__main__":
    main()
