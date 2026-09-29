"""Convert synthetic benchmark data into 7-point Likert scores using Z-scores.

For each scorable dimension, every record's value is converted to a Z-score
against the mean/standard deviation of that dimension across the whole
`Synthetic Data` sheet, then binned into a 1-7 Likert scale. Dimensions where
a lower raw value is the better outcome (e.g. MTTD, Vulnerability) have their
Z-score sign flipped first, so a Likert score of 7 always means "best" and 1
always means "worst", regardless of the dimension's underlying direction.

Running this script adds or replaces two sheets directly in
`Industry_Benchmarks.xlsx`: `Likert Mapping` (the per-record scores) and
`Likert Scale` (a legend describing, per dimension, what raw range or
category each of the 1-7 scores corresponds to for this run's data).
"""

from __future__ import annotations

import statistics
from pathlib import Path
from typing import Any

from openpyxl import load_workbook
from openpyxl.styles import Font, PatternFill
from openpyxl.utils import get_column_letter

INPUT_FILE = Path("Industry_Benchmarks.xlsx")
SOURCE_SHEET = "Synthetic Data"
OUTPUT_SHEET = "Likert Mapping"
SCALE_SHEET = "Likert Scale"

IDENTIFIER_FIELDS = ["Organization", "Sector", "Maturity"]

# Ascending severity, matching the labels Synthetic_Data.py writes for Residual Risk.
RISK_SCALE = ("Low", "Medium-Low", "Medium", "Medium-High", "High", "High-Critical", "Critical")
RISK_SCALE_INDEX = {label.lower(): index for index, label in enumerate(RISK_SCALE)}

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

# Z-score bin edges for a 7-point scale, centered on the dimension's mean.
LIKERT_BREAKPOINTS = (-1.5, -1.0, -0.5, 0.5, 1.0, 1.5)


def normalize_text(value: Any) -> str:
    """Normalize categorical text for reliable matching."""
    if value is None:
        return ""
    return " ".join(str(value).strip().lower().replace("–", "-").split())


def to_float(value: Any) -> float | None:
    """Convert numbers, numeric strings, and percent strings to float."""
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
    """Reduce a field's raw cell value to the number Z-scores are computed on."""
    if field == "Residual Risk":
        index = RISK_SCALE_INDEX.get(normalize_text(raw_value))
        return float(index) if index is not None else None
    return to_float(raw_value)


def zscore_to_likert(z: float) -> int:
    for score, breakpoint in enumerate(LIKERT_BREAKPOINTS, start=1):
        if z <= breakpoint:
            return score
    return len(LIKERT_BREAKPOINTS) + 1


def format_boundary(field: str, value: float) -> str:
    if field in ("Vulnerability", "Pen Test Remaining Issues"):
        return f"{value:,.0f}"
    if "%" in field:
        return f"{value:.2f}%"
    if field == "Cyber Training Frequency (months)":
        return f"{value:.1f} mo"
    if "hours" in field:
        return f"{value:.1f} hrs"
    return f"{value:.2f}"


def describe_scale(field: str, mean: float, stdev: float, higher_is_better: bool) -> list[str]:
    """Describe what each Likert score 1-7 means for one dimension, in its own units."""
    if field == "Residual Risk":
        by_score: dict[int, list[str]] = {score: [] for score in range(1, 8)}
        for index, label in enumerate(RISK_SCALE):
            z = 0.0 if stdev == 0 else (index - mean) / stdev
            if not higher_is_better:
                z = -z
            by_score[zscore_to_likert(z)].append(label)
        return [", ".join(by_score[score]) or "—" for score in range(1, 8)]

    boundaries = [mean + bp * stdev for bp in LIKERT_BREAKPOINTS]
    ascending = [f"≤ {format_boundary(field, boundaries[0])}"]
    for low, high in zip(boundaries, boundaries[1:]):
        ascending.append(f"{format_boundary(field, low)} – {format_boundary(field, high)}")
    ascending.append(f"> {format_boundary(field, boundaries[-1])}")

    return ascending if higher_is_better else list(reversed(ascending))


def main() -> None:
    if not INPUT_FILE.exists():
        raise FileNotFoundError(f"Input workbook not found: {INPUT_FILE.resolve()}")

    workbook = load_workbook(INPUT_FILE, data_only=True)
    if SOURCE_SHEET not in workbook.sheetnames:
        raise KeyError(
            f"Worksheet '{SOURCE_SHEET}' was not found. "
            f"Available sheets: {workbook.sheetnames}"
        )

    source = workbook[SOURCE_SHEET]
    headers = {
        str(cell.value).strip(): cell.column
        for cell in source[1]
        if cell.value is not None
    }

    required = IDENTIFIER_FIELDS + list(FIELDS_TO_SCORE)
    missing = [field for field in required if field not in headers]
    if missing:
        raise KeyError(f"Missing required columns: {missing}")

    # Pass 1: read every row once, converting scorable fields to numeric proxies
    # so the mean/standard deviation for each dimension can be computed.
    records: list[dict[str, Any]] = []
    numeric_values: dict[str, list[float]] = {field: [] for field in FIELDS_TO_SCORE}
    unrecognized: dict[str, set[str]] = {field: set() for field in FIELDS_TO_SCORE}

    for row_number in range(2, source.max_row + 1):
        identifiers = [source.cell(row_number, headers[field]).value for field in IDENTIFIER_FIELDS]
        numerics: dict[str, float | None] = {}

        for field in FIELDS_TO_SCORE:
            raw_value = source.cell(row_number, headers[field]).value
            numeric = to_numeric(field, raw_value)
            numerics[field] = numeric
            if numeric is None:
                unrecognized[field].add(str(raw_value))
            else:
                numeric_values[field].append(numeric)

        records.append({"identifiers": identifiers, "numerics": numerics})

    stats = {
        field: (statistics.mean(values), statistics.pstdev(values))
        for field, values in numeric_values.items()
        if values
    }

    # Pass 2: score each record's dimensions against the Z-score computed above.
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

    # The legend describing what each Likert score means, per dimension.
    if SCALE_SHEET in workbook.sheetnames:
        del workbook[SCALE_SHEET]
    scale_sheet = workbook.create_sheet(SCALE_SHEET)
    scale_sheet.append(["Dimension"] + [str(score) for score in range(1, 8)])
    for cell in scale_sheet[1]:
        cell.fill = header_fill
        cell.font = header_font

    for field, higher_is_better in FIELDS_TO_SCORE.items():
        if field not in stats:
            continue
        mean, stdev = stats[field]
        scale_sheet.append([field] + describe_scale(field, mean, stdev, higher_is_better))

    scale_sheet.freeze_panes = "B2"
    scale_sheet.column_dimensions["A"].width = 34
    for column_number in range(2, 9):
        scale_sheet.column_dimensions[get_column_letter(column_number)].width = 26

    for record in records:
        result = list(record["identifiers"])

        for field, higher_is_better in FIELDS_TO_SCORE.items():
            numeric = record["numerics"][field]
            if numeric is None or field not in stats:
                result.append(None)
                continue

            mean, stdev = stats[field]
            z = 0.0 if stdev == 0 else (numeric - mean) / stdev
            if not higher_is_better:
                z = -z
            result.append(zscore_to_likert(z))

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
    print(f"Updated '{OUTPUT_SHEET}' and '{SCALE_SHEET}' sheets in: {INPUT_FILE.resolve()}")

    print("\nZ-score basis per dimension (mean, population std dev):")
    for field in FIELDS_TO_SCORE:
        if field in stats:
            mean, stdev = stats[field]
            print(f"  {field}: mean={mean:.3f}, std={stdev:.3f}")

    problems = {field: values for field, values in unrecognized.items() if values}
    if problems:
        print("\nUnrecognized values were left blank:")
        for field, values in problems.items():
            sample = sorted(values)[:10]
            print(f"  {field}: {sample}")


if __name__ == "__main__":
    main()
