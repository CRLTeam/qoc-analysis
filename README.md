# QoC Measurement

Quality of Cybersecurity measurement pipeline: synthetic data generation, Likert score mapping, and PCA/CFA analysis across industry sectors.

## Pipeline overview

```
Dimensions worksheet
        │
        ▼
  Synthetic_Data.py  ──►  "Synthetic Data" sheet (in workbook)
        │
        ▼
  Calculate_Likert.py  ──►  "Likert Mapping" + "Likert Scale" sheets
        │
        ├──►  pca_synthetic_data_by_sector_normalized.R  ──►  PCA plots + CSVs
        │
        └──►  cfa_synthetic_data_by_sector.R  ──►  CFA plots + CSVs
```

All tools read from and write to `Industry_Benchmarks.xlsx`.

---

## Prerequisites

**Python 3** with dependencies:

```bash
pip install -r python-tools/requirements.txt
```

**R** with the following packages (auto-installed on first run):

- PCA: `readxl`, `dplyr`, `janitor`, `ggplot2`, `ggrepel`, `tibble`
- CFA: `readxl`, `dplyr`, `lavaan`, `ggplot2`, `tibble`, `semPlot`

---

## Step 1 — Generate synthetic data

`Synthetic_Data.py` reads sector benchmark ranges from the `Dimensions` worksheet and generates synthetic organization records directly into a `Synthetic Data` sheet in the same workbook.

```bash
cd python-tools
python3 Synthetic_Data.py \
    --workbook "../Industry_Benchmarks.xlsx" \
    --records-per-sector 1000 \
    --seed 2026
```

**Arguments:**

| Flag | Default | Description |
|------|---------|-------------|
| `--workbook` | *(required)* | Path to `Industry_Benchmarks.xlsx` |
| `--sheet` | `Dimensions` | Name of the benchmark dimensions worksheet |
| `--records-per-sector` | `1000` | Records generated per industry sector |
| `--seed` | *(none)* | Random seed for reproducible output |

The script balances maturity levels (Low / Medium / Mature) evenly across the records for each sector and generates unique synthetic organization names. Output is written to the `Synthetic Data` sheet, replacing any existing data.

---

## Step 2 — Build Likert scores

`Calculate_Likert.py` reads the `Synthetic Data` sheet and converts each raw metric to a 7-point Likert score using Z-score-derived cutoffs.

- Score **1** = Not Measured / N/A
- Scores **2–7** = performance band (7 = best, regardless of the raw metric's direction)

```bash
cd python-tools
python3 Calculate_Likert.py
```

The script writes two new sheets to `Industry_Benchmarks.xlsx`:
- **`Likert Mapping`** — per-record scores for all ten dimensions
- **`Likert Scale`** — legend describing what raw range each score (1–7) corresponds to per dimension

> The input path is set to `../Industry_Benchmarks.xlsx` by default. Run the script from the `python-tools/` directory, or edit the `INPUT_FILE` variable at the top of the file.

---

## Step 3 — Run the PCA

`pca_synthetic_data_by_sector_normalized.R` performs a standard PCA on the Likert-mapped scores (centered and scaled). It reads from the `Likert Mapping` sheet.

```bash
cd r-code
Rscript pca_synthetic_data_by_sector_normalized.R
```

To highlight a specific organization and generate gap/rank charts, set `highlight_org` near the top of the script:

```r
highlight_org <- "Apex Capital"   # exact name from the data, or NA to skip
```

**Standard outputs** (always generated):

| File | Description |
|------|-------------|
| `pca_likert_mapping_scree_plot.png` | Variance explained per principal component |
| `pca_likert_mapping_scatter_by_sector.png` | PC1 vs PC2 scores, faceted by sector |
| `pca_likert_mapping_security_by_sector_violin.png` | PC1 distribution per sector (violin + box) |
| `pca_likert_mapping_security_heatmap.png` | Mean Likert score per sector × dimension |
| `pca_likert_mapping_loadings.csv` | Component loadings for all dimensions |
| `pca_likert_mapping_scores.csv` | Per-organization PC scores |
| `pca_likert_mapping_variance_explained.csv` | Eigenvalues and variance % per component |
| `pca_likert_mapping_normalization_check.csv` | Post-scaling means and SDs (should be ≈0 and ≈1) |

**Optional outputs** (generated when `highlight_org` is set):

| File | Description |
|------|-------------|
| `pca_likert_mapping_org_radar.png` | Radar chart: org vs sector mean |
| `pca_likert_mapping_org_gap_chart.png` | Diverging bar chart: score gap vs sector mean |
| `pca_likert_mapping_org_sector_rank.png` | Ranked PC1 position within the sector |

### PCA results

**Scree plot** — variance explained by each principal component:

![Scree plot](pca_likert_mapping_scree_plot.png)

**PCA scores by sector** — PC1 (overall security posture) vs PC2, coloured by maturity level:

![PCA scatter by sector](pca_likert_mapping_scatter_by_sector.png)

---

## Step 4 — Run the CFA

`cfa_synthetic_data_by_sector.R` fits a two-factor Confirmatory Factor Analysis using `lavaan`:

- **RiskPosture** ← MTTD, MTTR, Residual Risk, Vulnerability, Pen Test Issues
- **SecurityInvestment** ← IT Budget %, Revenue %, Training Frequency, Frameworks, Privacy Framework
- Structural path: `RiskPosture ~ SecurityInvestment`

A single-factor alternative (`SecurityMaturity`) is also fit and compared via AIC/BIC and a chi-square difference test.

```bash
cd r-code
Rscript cfa_synthetic_data_by_sector.R
```

**Outputs:**

| File | Description |
|------|-------------|
| `cfa_likert_mapping_loadings_plot.png` | Standardized loadings bar chart |
| `cfa_likert_mapping_path_diagram.png` | Two-factor SEM path diagram |
| `cfa_likert_mapping_single_factor_path_diagram.png` | Single-factor alternative path diagram |
| `cfa_likert_mapping_factor_scatter.png` | Factor scores: RiskPosture vs SecurityInvestment by sector |
| `cfa_likert_mapping_loadings.csv` | Standardized loadings, SE, z, p-value |
| `cfa_likert_mapping_fit_indices.csv` | CFI, TLI, RMSEA, SRMR, χ², df, p |
| `cfa_likert_mapping_structural_path.csv` | Structural path estimate (SecurityInvestment → RiskPosture) |
| `cfa_likert_mapping_factor_scores.csv` | Per-organization latent factor scores |
| `cfa_likert_mapping_model_comparison.csv` | Fit indices for both models side-by-side |
| `cfa_likert_mapping_model_comparison_chisq_test.csv` | Chi-square difference test result |

### CFA results

**Standardized loadings** — indicator strength per latent factor:

![CFA loadings plot](cfa_likert_mapping_loadings_plot.png)

**Two-factor path diagram** — SEM structure with standardized path coefficients:

![CFA path diagram](cfa_likert_mapping_path_diagram.png)

**Single-factor path diagram** — alternative model for comparison:

![CFA single-factor path diagram](cfa_likert_mapping_single_factor_path_diagram.png)

**Factor scores by sector** — SecurityInvestment vs RiskPosture latent scores:

![CFA factor scatter](cfa_likert_mapping_factor_scatter.png)

---

## Workbook path

Both R scripts default to `../Industry_Benchmarks.xlsx` (one directory above `r-code/`). If you move the workbook, update the `workbook_path` variable near the top of each script:

```r
workbook_path <- "../Industry_Benchmarks.xlsx"
```
