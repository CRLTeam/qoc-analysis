# =============================================================================
# Confirmatory Factor Analysis of pre-computed Likert scores
# Workbook: Industry_Benchmarks.xlsx
# Worksheet: Likert Mapping
#
# Every dimension in this sheet is already a 1-7 Likert score produced by
# Calculate_Likert.py, oriented so a higher score always means a stronger
# security posture (lower MTTD/MTTR/Residual Risk/Vulnerability/Pen Test
# counts are already mapped to HIGHER scores).
#
# Model: two latent factors, fit with lavaan::cfa().
#   RiskPosture         =~ MTTD, MTTR, Residual Risk, Vulnerability, Pen Test
#   SecurityInvestment  =~ IT Budget %, Revenue %, Training Frequency,
#                          Multiple Frameworks, Privacy Framework
#   RiskPosture ~ SecurityInvestment   (structural path: does more investment
#                                        predict a stronger risk posture?)
#
# Because Synthetic_Data.py draws every dimension's value from a range keyed
# to a single per-record Maturity level, the ten indicators may be highly
# cross-correlated by construction. To check whether they really separate
# into two distinct factors (rather than one overall "maturity" factor), this
# script also fits a single-factor alternative (all ten indicators on one
# SecurityMaturity factor, no structural path) and compares the two via a
# chi-square difference test plus AIC/BIC.
#
# Column headers are read verbatim (no janitor::clean_names() guessing) and
# must match Calculate_Likert.py's IDENTIFIER_FIELDS/FIELDS_TO_SCORE exactly.
# =============================================================================
# Outputs:
#   1. cfa_likert_mapping_loadings_plot.png
#   2. cfa_likert_mapping_path_diagram.png
#   3. cfa_likert_mapping_single_factor_path_diagram.png
#   4. cfa_likert_mapping_factor_scatter.png
#   5. cfa_likert_mapping_loadings.csv
#   6. cfa_likert_mapping_fit_indices.csv
#   7. cfa_likert_mapping_structural_path.csv
#   8. cfa_likert_mapping_factor_scores.csv
#   9. cfa_likert_mapping_model_comparison.csv
#   10. cfa_likert_mapping_model_comparison_chisq_test.csv
# =============================================================================

required_packages <- c(
  "readxl", "dplyr", "lavaan", "ggplot2", "tibble", "semPlot"
)
missing_packages <- required_packages[
  !vapply(required_packages, requireNamespace, logical(1), quietly = TRUE)
]

if (length(missing_packages) > 0) {
  install.packages(missing_packages, dependencies = TRUE)
}

suppressPackageStartupMessages({
  library(readxl)
  library(dplyr)
  library(lavaan)
  library(ggplot2)
  library(tibble)
  library(semPlot)
})

# ---- 1. File settings ---------------------------------------------------------
# The default assumes this script and Industry_Benchmarks.xlsx are in the same directory.
workbook_path <- "../Industry_Benchmarks.xlsx"
worksheet_name <- "Likert Mapping"
output_directory <- "."

if (!file.exists(workbook_path)) {
  stop(
    "Workbook not found: ", normalizePath(workbook_path, mustWork = FALSE),
    "\nPlace this script in the same directory as Industry_Benchmarks.xlsx, or edit workbook_path."
  )
}

dir.create(output_directory, recursive = TRUE, showWarnings = FALSE)
output_file <- function(filename) file.path(output_directory, filename)

# ---- 2. Read and validate the worksheet --------------------------------------
# Headers are used exactly as Calculate_Likert.py writes them -- IDENTIFIER_COLUMNS
# matches its IDENTIFIER_FIELDS. RISK_INDICATOR_COLUMNS and INVESTMENT_INDICATOR_COLUMNS
# together match its FIELDS_TO_SCORE keys, split into the two CFA factors described
# above. Do not clean/rename these on read; the rest of this script relies on the
# literal header text to select the right columns.
IDENTIFIER_COLUMNS <- c("Organization", "Sector", "Maturity")

RISK_INDICATOR_COLUMNS <- c(
  "MTTD (hours)",
  "MTTR (hours)",
  "Residual Risk",
  "Vulnerability",
  "Pen Test Remaining Issues"
)

INVESTMENT_INDICATOR_COLUMNS <- c(
  "Cybersecurity % of IT Budget",
  "Cybersecurity % of Total Revenue",
  "Cyber Training Frequency (months)",
  "Multiple Frameworks (%)",
  "Privacy Framework (%)"
)

DIMENSION_COLUMNS <- c(RISK_INDICATOR_COLUMNS, INVESTMENT_INDICATOR_COLUMNS)

raw_data <- read_excel(
  workbook_path,
  sheet = worksheet_name,
  guess_max = 10000
)

required_columns <- c(IDENTIFIER_COLUMNS, DIMENSION_COLUMNS)
missing_columns <- setdiff(required_columns, names(raw_data))

if (length(missing_columns) > 0) {
  stop(
    "The following required columns were not found: ",
    paste(missing_columns, collapse = ", "),
    "\n\nAvailable columns are:\n  ",
    paste(names(raw_data), collapse = "\n  "),
    "\n\nIf Calculate_Likert.py's column names changed, update RISK_INDICATOR_COLUMNS/",
    "INVESTMENT_INDICATOR_COLUMNS above to match."
  )
}

# Convert numeric-looking text cells to numeric values explicitly. Every
# dimension column should already be a plain 1-7 integer, but this guards
# against stray text formatting the same way the rest of the pipeline does.
to_numeric <- function(x) {
  converted <- suppressWarnings(as.numeric(trimws(as.character(x))))
  bad_values <- !is.na(x) & trimws(as.character(x)) != "" & is.na(converted)
  if (any(bad_values)) {
    warning(
      "Some values could not be converted to numeric: ",
      paste(unique(as.character(x[bad_values]))[1:min(5, sum(bad_values))], collapse = ", ")
    )
  }
  converted
}

# ---- 3. Prepare indicators ------------------------------------------------------
# All ten dimensions are already numeric Likert scores (1-7, higher = better),
# so no text-label -> ordinal-score mapping is needed here.
analysis_data <- raw_data |>
  select(all_of(required_columns)) |>
  mutate(
    Organization = as.character(Organization),
    Sector = as.factor(Sector),
    Maturity = factor(Maturity, levels = c("Low", "Medium", "Mature")),
    across(all_of(DIMENSION_COLUMNS), to_numeric)
  )

complete_rows <- complete.cases(analysis_data[, DIMENSION_COLUMNS])
removed_rows <- sum(!complete_rows)
analysis_complete <- analysis_data[complete_rows, ]

if (removed_rows > 0) {
  warning(removed_rows, " rows were removed because one or more indicators were missing.")
}

if (nrow(analysis_complete) < length(DIMENSION_COLUMNS) * 5) {
  stop("Too few complete observations are available for a stable CFA fit.")
}

variable_sds <- vapply(analysis_complete[, DIMENSION_COLUMNS], sd, numeric(1), na.rm = TRUE)
zero_variance <- names(variable_sds)[!is.finite(variable_sds) | variable_sds == 0]

if (length(zero_variance) > 0) {
  stop(
    "The following indicators have zero variance and cannot be used in a CFA: ",
    paste(zero_variance, collapse = ", ")
  )
}

# Short, lavaan-friendly indicator names for the model syntax below. Selection
# and validation above always use the literal Calculate_Likert.py column headers.
indicator_names <- c(
  "MTTD (hours)" = "mttd",
  "MTTR (hours)" = "mttr",
  "Residual Risk" = "residual_risk",
  "Vulnerability" = "vulnerability",
  "Pen Test Remaining Issues" = "pen_test",
  "Cybersecurity % of IT Budget" = "it_budget_pct",
  "Cybersecurity % of Total Revenue" = "revenue_pct",
  "Cyber Training Frequency (months)" = "training_frequency",
  "Multiple Frameworks (%)" = "multiple_frameworks",
  "Privacy Framework (%)" = "privacy_framework"
)

cfa_data <- analysis_complete |>
  select(all_of(DIMENSION_COLUMNS))
names(cfa_data) <- unname(indicator_names[names(cfa_data)])

# ---- 4. Fit the CFA -------------------------------------------------------------
# std.lv = TRUE fixes each latent factor's variance to 1 (instead of fixing the
# first indicator's loading to 1), which keeps loadings on all five indicators
# per factor directly comparable.
cfa_model <- '
  RiskPosture        =~ mttd + mttr + residual_risk + vulnerability + pen_test
  SecurityInvestment =~ it_budget_pct + revenue_pct + training_frequency + multiple_frameworks + privacy_framework
  RiskPosture ~ SecurityInvestment
'

cfa_fit <- cfa(cfa_model, data = cfa_data, std.lv = TRUE, check.gradient = FALSE)

if (!lavInspect(cfa_fit, "converged")) {
  stop("The CFA model did not converge. Inspect cfa_data and cfa_model before proceeding.")
}

# ---- 5. Fit indices --------------------------------------------------------------
fit_indices <- fitMeasures(
  cfa_fit,
  c("chisq", "df", "pvalue", "cfi", "tli", "rmsea", "rmsea.ci.lower", "rmsea.ci.upper", "srmr")
)

fit_table <- data.frame(
  measure = names(fit_indices),
  value = as.numeric(fit_indices)
)

write.csv(
  fit_table,
  output_file("cfa_likert_mapping_fit_indices.csv"),
  row.names = FALSE
)

# ---- 6. Standardized loadings and loadings plot ----------------------------------
standardized <- standardizedSolution(cfa_fit)

loadings_table <- standardized |>
  filter(op == "=~") |>
  transmute(
    factor = lhs,
    indicator = rhs,
    std_loading = est.std,
    se = se,
    z = z,
    p_value = pvalue
  )

write.csv(
  loadings_table,
  output_file("cfa_likert_mapping_loadings.csv"),
  row.names = FALSE
)

loadings_plot <- ggplot(
  loadings_table,
  aes(x = reorder(indicator, std_loading), y = std_loading, fill = factor)
) +
  geom_col() +
  coord_flip() +
  labs(
    title = "CFA Standardized Loadings",
    subtitle = "RiskPosture and SecurityInvestment indicators",
    x = "Indicator",
    y = "Standardized loading",
    fill = "Factor"
  ) +
  theme_minimal(base_size = 12) +
  theme(panel.grid.minor = element_blank())

ggsave(
  output_file("cfa_likert_mapping_loadings_plot.png"),
  loadings_plot,
  width = 8,
  height = 6,
  dpi = 300
)

# ---- 7. Structural path: does SecurityInvestment predict RiskPosture? -----------
structural_path <- standardized |>
  filter(op == "~", lhs == "RiskPosture", rhs == "SecurityInvestment") |>
  transmute(
    from = rhs,
    to = lhs,
    std_estimate = est.std,
    se = se,
    z = z,
    p_value = pvalue
  )

write.csv(
  structural_path,
  output_file("cfa_likert_mapping_structural_path.csv"),
  row.names = FALSE
)

# ---- 8. Path diagram --------------------------------------------------------------
# Latent factors as circles, indicators as boxes, edges labeled with standardized
# loadings/paths -- a quick visual check for near-collinear factors (e.g. a
# RiskPosture ~ SecurityInvestment path close to +/-1).
semPaths(
  cfa_fit,
  what = "std",
  whatLabels = "std",
  style = "lisrel",
  layout = "tree2",
  rotation = 2,
  nCharNodes = 0,
  sizeMan = 8,
  sizeMan2 = 5,
  sizeLat = 10,
  edge.label.cex = 0.9,
  residuals = TRUE,
  filetype = "png",
  filename = output_file("cfa_likert_mapping_path_diagram"),
  width = 10,
  height = 7
)

# ---- 9. Factor scores and scatter plot -------------------------------------------
factor_scores <- as.data.frame(lavPredict(cfa_fit))

score_data <- bind_cols(
  analysis_complete |>
    select(all_of(IDENTIFIER_COLUMNS)),
  factor_scores
)

write.csv(
  score_data,
  output_file("cfa_likert_mapping_factor_scores.csv"),
  row.names = FALSE
)

factor_scatter <- ggplot(
  score_data,
  aes(x = SecurityInvestment, y = RiskPosture, colour = Maturity)
) +
  geom_hline(yintercept = 0, linewidth = 0.35, linetype = "dashed") +
  geom_vline(xintercept = 0, linewidth = 0.35, linetype = "dashed") +
  geom_point(alpha = 0.72, size = 1.8) +
  geom_smooth(method = "lm", se = FALSE, colour = "black", linewidth = 0.6) +
  facet_wrap(~ Sector, scales = "fixed") +
  labs(
    title = "CFA Factor Scores by Sector",
    subtitle = "From Industry_Benchmarks.xlsx 'Likert Mapping' sheet",
    x = "SecurityInvestment (latent factor score)",
    y = "RiskPosture (latent factor score)",
    colour = "Maturity level"
  ) +
  theme_minimal(base_size = 11) +
  theme(
    panel.grid.minor = element_blank(),
    legend.position = "bottom",
    strip.text = element_text(face = "bold")
  )

ggsave(
  output_file("cfa_likert_mapping_factor_scatter.png"),
  factor_scatter,
  width = 13,
  height = 9,
  dpi = 300
)

# ---- 10. Compare against a single-factor alternative ------------------------------
# Merging RiskPosture and SecurityInvestment into one SecurityMaturity factor is
# equivalent to fixing their correlation to 1 in the two-factor model above, so
# the single-factor model is nested within it and a chi-square difference test
# applies directly.
single_factor_model <- '
  SecurityMaturity =~ mttd + mttr + residual_risk + vulnerability + pen_test +
                       it_budget_pct + revenue_pct + training_frequency +
                       multiple_frameworks + privacy_framework
'

single_factor_fit <- cfa(single_factor_model, data = cfa_data, std.lv = TRUE, check.gradient = FALSE)

if (!lavInspect(single_factor_fit, "converged")) {
  warning("The single-factor comparison model did not converge; comparison results may be unreliable.")
}

# Path diagram for the single-factor alternative, same style as the two-factor
# diagram above, for a like-for-like visual comparison.
semPaths(
  single_factor_fit,
  what = "std",
  whatLabels = "std",
  style = "lisrel",
  layout = "tree2",
  rotation = 2,
  nCharNodes = 0,
  sizeMan = 8,
  sizeMan2 = 5,
  sizeLat = 10,
  edge.label.cex = 0.9,
  residuals = TRUE,
  filetype = "png",
  filename = output_file("cfa_likert_mapping_single_factor_path_diagram"),
  width = 10,
  height = 7
)

comparison_measures <- c("chisq", "df", "pvalue", "cfi", "tli", "rmsea", "srmr", "aic", "bic")

model_comparison <- data.frame(
  model = c("Two-factor (RiskPosture + SecurityInvestment)", "Single-factor (SecurityMaturity)"),
  rbind(
    fitMeasures(cfa_fit, comparison_measures),
    fitMeasures(single_factor_fit, comparison_measures)
  ),
  row.names = NULL
)

write.csv(
  model_comparison,
  output_file("cfa_likert_mapping_model_comparison.csv"),
  row.names = FALSE
)

chi_sq_diff_test <- tryCatch(
  as.data.frame(anova(single_factor_fit, cfa_fit)),
  error = function(e) {
    warning("Chi-square difference test failed: ", conditionMessage(e))
    NULL
  }
)

if (!is.null(chi_sq_diff_test)) {
  write.csv(
    chi_sq_diff_test,
    output_file("cfa_likert_mapping_model_comparison_chisq_test.csv"),
    row.names = TRUE
  )
}

# ---- 11. Console output --------------------------------------------------------
cat("\nCFA completed successfully.\n")
cat("Rows read:", nrow(raw_data), "\n")
cat("Complete observations used:", nrow(cfa_data), "\n")
cat("Rows removed for missing values:", removed_rows, "\n\n")

cat("Fit indices:\n")
print(fit_table, row.names = FALSE)

cat("\nStandardized loadings:\n")
print(loadings_table, row.names = FALSE)

cat("\nStructural path (SecurityInvestment -> RiskPosture):\n")
print(structural_path, row.names = FALSE)

cat("\nModel comparison (two-factor vs single-factor):\n")
print(model_comparison, row.names = FALSE)

if (!is.null(chi_sq_diff_test)) {
  cat("\nChi-square difference test (single-factor vs two-factor):\n")
  print(chi_sq_diff_test)
} else {
  cat("\nChi-square difference test unavailable (see warning above).\n")
}

cat("\nFiles created:\n")
cat("  cfa_likert_mapping_loadings_plot.png\n")
cat("  cfa_likert_mapping_path_diagram.png\n")
cat("  cfa_likert_mapping_single_factor_path_diagram.png\n")
cat("  cfa_likert_mapping_factor_scatter.png\n")
cat("  cfa_likert_mapping_loadings.csv\n")
cat("  cfa_likert_mapping_fit_indices.csv\n")
cat("  cfa_likert_mapping_structural_path.csv\n")
cat("  cfa_likert_mapping_factor_scores.csv\n")
cat("  cfa_likert_mapping_model_comparison.csv\n")
if (!is.null(chi_sq_diff_test)) {
  cat("  cfa_likert_mapping_model_comparison_chisq_test.csv\n")
}
