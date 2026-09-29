# =============================================================================
# Standard PCA on pre-computed Likert scores (centered and scaled)
# Workbook: Industry_Benchmarks.xlsx
# Worksheet: Likert Mapping
#
# Every dimension in this sheet is already a 1-7 Likert score produced by
# Calculate_Likert.py, oriented so a higher score always means a stronger
# security posture. No skew-correcting transform or direction flip is applied
# here (or needed) -- only centering/scaling, so dimensions with different
# spreads contribute comparably to the PCA.
# =============================================================================
# Outputs:
#   1. pca_likert_mapping_scree_plot.png
#   2. pca_likert_mapping_scatter_by_sector.png
#   3. pca_likert_mapping_loadings.csv
#   4. pca_likert_mapping_scores.csv
#   5. pca_likert_mapping_variance_explained.csv
#   6. pca_likert_mapping_normalization_check.csv
# =============================================================================

required_packages <- c(
  "readxl", "dplyr", "janitor", "ggplot2", "ggrepel", "tibble"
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
  library(janitor)
  library(ggplot2)
  library(ggrepel)
  library(tibble)
})

# ---- 1. File settings ---------------------------------------------------------
# The default assumes this script and Industry_Benchmarks.xlsx are in the same directory.
workbook_path <- "../QoCSIndustry_Benchmarks.xlsx"
worksheet_name <- "Likert Mapping"
output_directory <- "."
label_organizations <- FALSE

if (!file.exists(workbook_path)) {
  stop(
    "Workbook not found: ", normalizePath(workbook_path, mustWork = FALSE),
    "\nPlace this script in the same directory as Industry_Benchmarks.xlsx, or edit workbook_path."
  )
}

dir.create(output_directory, recursive = TRUE, showWarnings = FALSE)
output_file <- function(filename) file.path(output_directory, filename)

# ---- 2. Read and validate the worksheet --------------------------------------
raw_data <- read_excel(
  workbook_path,
  sheet = worksheet_name,
  guess_max = 10000
) |>
  clean_names()

identifier_columns <- c("organization", "sector", "maturity")

# Matches Calculate_Likert.py's FIELDS_TO_SCORE, in the same order, after
# janitor::clean_names() (e.g. "Cybersecurity % of IT Budget" -> "cybersecurity_percent_of_it_budget").
data_columns <- c(
  "mttd_hours",
  "mttr_hours",
  "residual_risk",
  "vulnerability",
  "pen_test_remaining_issues",
  "cybersecurity_percent_of_it_budget",
  "cybersecurity_percent_of_total_revenue",
  "cyber_training_frequency_months",
  "multiple_frameworks_percent",
  "privacy_framework_percent"
)

required_columns <- c(identifier_columns, data_columns)
missing_columns <- setdiff(required_columns, names(raw_data))

if (length(missing_columns) > 0) {
  stop(
    "The following required columns were not found: ",
    paste(missing_columns, collapse = ", "),
    "\n\nAvailable columns are:\n  ",
    paste(names(raw_data), collapse = "\n  ")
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

# ---- 3. Prepare predictors ----------------------------------------------------
# All ten dimensions are already numeric Likert scores (1-7, higher = better),
# so no text-label -> ordinal-score mapping is needed here.
analysis_data <- raw_data |>
  transmute(
    organization = as.character(organization),
    sector = as.factor(sector),
    maturity_level = as.factor(maturity),
    mttd_hours = to_numeric(mttd_hours),
    mttr_hours = to_numeric(mttr_hours),
    residual_risk = to_numeric(residual_risk),
    vulnerability = to_numeric(vulnerability),
    pen_test_remaining_issues = to_numeric(pen_test_remaining_issues),
    cybersecurity_percent_of_it_budget = to_numeric(cybersecurity_percent_of_it_budget),
    cybersecurity_percent_of_total_revenue = to_numeric(cybersecurity_percent_of_total_revenue),
    cyber_training_frequency_months = to_numeric(cyber_training_frequency_months),
    multiple_frameworks_percent = to_numeric(multiple_frameworks_percent),
    privacy_framework_percent = to_numeric(privacy_framework_percent)
  )

predictor_names <- data_columns

complete_rows <- complete.cases(analysis_data[, predictor_names])
removed_rows <- sum(!complete_rows)
analysis_complete <- analysis_data[complete_rows, ]

if (removed_rows > 0) {
  warning(removed_rows, " rows were removed because one or more predictors were missing.")
}

if (nrow(analysis_complete) < 3) {
  stop("Too few complete observations are available for PCA.")
}

pca_input_raw <- analysis_complete |>
  select(all_of(predictor_names))

# Remove constant predictors before centering/scaling.
variable_sds <- vapply(pca_input_raw, sd, numeric(1), na.rm = TRUE)
zero_variance <- names(variable_sds)[!is.finite(variable_sds) | variable_sds == 0]

if (length(zero_variance) > 0) {
  warning(
    "Removing zero-variance variables: ",
    paste(zero_variance, collapse = ", ")
  )
  pca_input_raw <- pca_input_raw |>
    select(-all_of(zero_variance))
}

if (ncol(pca_input_raw) < 2) {
  stop("PCA requires at least two non-constant numeric variables.")
}

# ---- 4. Center and scale --------------------------------------------------------
# Centers each Likert dimension to mean 0 and scales it to standard deviation 1,
# so dimensions with different spreads contribute comparably to the PCA.
pca_input <- as.data.frame(scale(pca_input_raw, center = TRUE, scale = TRUE))

semantic_names <- c(
  "mttd_hours" = "faster_detection",
  "mttr_hours" = "faster_response",
  "residual_risk" = "lower_residual_risk",
  "vulnerability" = "fewer_vulnerability_issues",
  "pen_test_remaining_issues" = "fewer_pen_test_issues",
  "cybersecurity_percent_of_it_budget" = "cyber_it_budget",
  "cybersecurity_percent_of_total_revenue" = "cyber_revenue_investment",
  "cyber_training_frequency_months" = "more_frequent_training",
  "multiple_frameworks_percent" = "multiple_frameworks",
  "privacy_framework_percent" = "privacy_framework"
)

names(pca_input) <- unname(semantic_names[names(pca_input)])

# Verify that scaling worked. Means should be approximately 0 and sample
# standard deviations should be approximately 1.
normalization_check <- data.frame(
  variable = names(pca_input),
  mean_after_preprocessing = vapply(pca_input, mean, numeric(1)),
  sd_after_preprocessing = vapply(pca_input, sd, numeric(1)),
  minimum = vapply(pca_input, min, numeric(1)),
  maximum = vapply(pca_input, max, numeric(1))
)

write.csv(
  normalization_check,
  output_file("pca_likert_mapping_normalization_check.csv"),
  row.names = FALSE
)

normalization_tolerance <- 1e-6
if (any(abs(normalization_check$mean_after_preprocessing) > normalization_tolerance)) {
  warning("At least one normalized predictor has a mean materially different from zero.")
}
if (any(abs(normalization_check$sd_after_preprocessing - 1) > normalization_tolerance)) {
  warning("At least one normalized predictor has a standard deviation materially different from one.")
}

# ---- 5. Run PCA ---------------------------------------------------------------
# Do not center or scale again: scale() has already done both.
pca_fit <- prcomp(
  pca_input,
  center = FALSE,
  scale. = FALSE
)

# Orient PC1 so positive scores generally indicate stronger posture.
if (mean(pca_fit$rotation[, 1], na.rm = TRUE) < 0) {
  pca_fit$rotation[, 1] <- -pca_fit$rotation[, 1]
  pca_fit$x[, 1] <- -pca_fit$x[, 1]
}

# ---- 6. Variance explained and scree plot ------------------------------------
eigenvalues <- pca_fit$sdev^2
proportion_variance <- eigenvalues / sum(eigenvalues)
cumulative_variance <- cumsum(proportion_variance)

variance_table <- data.frame(
  component = paste0("PC", seq_along(eigenvalues)),
  eigenvalue = eigenvalues,
  variance_percent = 100 * proportion_variance,
  cumulative_percent = 100 * cumulative_variance
)

write.csv(
  variance_table,
  output_file("pca_likert_mapping_variance_explained.csv"),
  row.names = FALSE
)

scree_plot <- ggplot(
  variance_table,
  aes(x = seq_along(eigenvalue), y = variance_percent)
) +
  geom_col(width = 0.72) +
  geom_line(aes(group = 1), linewidth = 0.7) +
  geom_point(size = 2.2) +
  scale_x_continuous(
    breaks = seq_along(eigenvalues),
    labels = variance_table$component
  ) +
  labs(
    title = "Scree Plot: PCA of Likert-Mapped Benchmark Dimensions",
    subtitle = "Centered and scaled 1-7 Likert scores",
    x = "Principal component",
    y = "Variance explained (%)"
  ) +
  theme_minimal(base_size = 12) +
  theme(
    panel.grid.minor = element_blank(),
    axis.text.x = element_text(angle = 45, hjust = 1)
  )

ggsave(
  output_file("pca_likert_mapping_scree_plot.png"),
  scree_plot,
  width = 9,
  height = 6,
  dpi = 300
)

# ---- 7. Scores, loadings, and sector scatter plot -----------------------------
score_data <- bind_cols(
  analysis_complete |>
    select(organization, sector, maturity_level),
  as.data.frame(pca_fit$x)
)

loadings_table <- as.data.frame(pca_fit$rotation) |>
  rownames_to_column("variable")

write.csv(
  loadings_table,
  output_file("pca_likert_mapping_loadings.csv"),
  row.names = FALSE
)

write.csv(
  score_data,
  output_file("pca_likert_mapping_scores.csv"),
  row.names = FALSE
)

pc1_percent <- round(100 * proportion_variance[1], 1)
pc2_percent <- round(100 * proportion_variance[2], 1)

scatter_plot <- ggplot(
  score_data,
  aes(x = PC1, y = PC2, colour = maturity_level)
) +
  geom_hline(yintercept = 0, linewidth = 0.35, linetype = "dashed") +
  geom_vline(xintercept = 0, linewidth = 0.35, linetype = "dashed") +
  geom_point(alpha = 0.72, size = 1.8) +
  facet_wrap(~ sector, scales = "fixed") +
  labs(
    title = "PCA Scores by Sector",
    subtitle = "From Industry_Benchmarks.xlsx 'Likert Mapping' sheet; centered and scaled",
    x = paste0("PC1: overall posture dimension (", pc1_percent, "% variance)"),
    y = paste0("PC2: secondary posture dimension (", pc2_percent, "% variance)"),
    colour = "Maturity level"
  ) +
  theme_minimal(base_size = 11) +
  theme(
    panel.grid.minor = element_blank(),
    legend.position = "bottom",
    strip.text = element_text(face = "bold")
  )

if (label_organizations) {
  scatter_plot <- scatter_plot +
    geom_text_repel(
      aes(label = organization),
      size = 2.3,
      max.overlaps = 30,
      show.legend = FALSE
    )
}

ggsave(
  output_file("pca_likert_mapping_scatter_by_sector.png"),
  scatter_plot,
  width = 13,
  height = 9,
  dpi = 300
)

# ---- 8. Console output --------------------------------------------------------
cat("\nPCA completed successfully.\n")
cat("Rows read:", nrow(raw_data), "\n")
cat("Complete observations used:", nrow(pca_input), "\n")
cat("Rows removed for missing values:", removed_rows, "\n")
cat("Variables used:", ncol(pca_input), "\n\n")

cat("Normalization check (means should be 0; SDs should be 1):\n")
print(normalization_check, row.names = FALSE)

cat("\nVariance explained:\n")
print(variance_table, row.names = FALSE)

cat("\nLoadings on PC1 and PC2:\n")
print(round(loadings_table[, c("PC1", "PC2")], 3))

cat("\nFiles created:\n")
cat("  pca_likert_mapping_scree_plot.png\n")
cat("  pca_likert_mapping_scatter_by_sector.png\n")
cat("  pca_likert_mapping_loadings.csv\n")
cat("  pca_likert_mapping_scores.csv\n")
cat("  pca_likert_mapping_variance_explained.csv\n")
cat("  pca_likert_mapping_normalization_check.csv\n")

