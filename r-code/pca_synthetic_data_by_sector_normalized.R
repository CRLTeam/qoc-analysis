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
# Outputs (always):
#   1. pca_likert_mapping_scree_plot.png
#   2. pca_likert_mapping_scatter_by_sector.png
#   3. pca_likert_mapping_security_by_sector_violin.png
#   4. pca_likert_mapping_security_heatmap.png
#   5. pca_likert_mapping_loadings.csv
#   6. pca_likert_mapping_scores.csv
#   7. pca_likert_mapping_variance_explained.csv
#   8. pca_likert_mapping_normalization_check.csv
# Outputs (when highlight_org is set):
#   9. pca_likert_mapping_org_radar.png
#  10. pca_likert_mapping_org_gap_chart.png
#  11. pca_likert_mapping_org_sector_rank.png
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
workbook_path <- "../Industry_Benchmarks.xlsx"
worksheet_name <- "Likert Mapping"
output_directory <- "."
label_organizations <- FALSE

# Set to the exact organization name to highlight it in the scatter plot,
# or leave as NA to highlight nothing.
highlight_org <- NA   # e.g. "Apex Capital"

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
    maturity_level = factor(maturity, levels = c("Low", "Medium", "Mature")),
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

# Orient PC1 and PC2 so positive scores generally indicate stronger posture
# (better security → right on x-axis, up on y-axis).
if (mean(pca_fit$rotation[, 1], na.rm = TRUE) < 0) {
  pca_fit$rotation[, 1] <- -pca_fit$rotation[, 1]
  pca_fit$x[, 1] <- -pca_fit$x[, 1]
}
if (mean(pca_fit$rotation[, 2], na.rm = TRUE) < 0) {
  pca_fit$rotation[, 2] <- -pca_fit$rotation[, 2]
  pca_fit$x[, 2] <- -pca_fit$x[, 2]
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
  theme_minimal(base_size = 13) +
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
  stat_ellipse(aes(group = maturity_level), type = "norm", level = 0.68,
               linewidth = 0.8, show.legend = FALSE) +
  facet_wrap(~ sector, scales = "fixed") +
  labs(
    title = "PCA Scores by Sector",
    subtitle = paste("From Industry_Benchmarks.xlsx 'Likert Mapping' sheet; highlighting", highlight_org),
    x = paste0("PC1: overall posture dimension (", pc1_percent, "% variance)"),
    y = paste0("PC2: secondary posture dimension (", pc2_percent, "% variance)"),
    colour = "Maturity level"
  ) +
  theme_minimal(base_size = 15) +
  theme(
    panel.grid.minor = element_blank(),
    legend.position = "bottom",
    strip.text = element_text(face = "bold", size = 14)
  )

if (label_organizations) {
  scatter_plot <- scatter_plot +
    geom_text_repel(
      aes(label = organization),
      size = 3.3,
      max.overlaps = 30,
      show.legend = FALSE
    )
}

if (!is.na(highlight_org)) {
  highlight_data <- score_data[score_data$organization == highlight_org, ]
  if (nrow(highlight_data) == 0) {
    warning("highlight_org '", highlight_org, "' was not found in the data.")
  } else {
    org_sector   <- as.character(highlight_data$sector[1])
    org_maturity <- as.character(highlight_data$maturity_level[1])

    # Peers within the same sector and maturity level (excluding highlighted org)
    peers_idx <- which(
      as.character(score_data$sector)         == org_sector   &
      as.character(score_data$maturity_level) == org_maturity &
      score_data$organization                 != highlight_org
    )

    if (length(peers_idx) > 0) {
      # Target: top-quartile peers by combined PC1 + PC2 (upper-right of cluster)
      peer_combined <- score_data$PC1[peers_idx] + score_data$PC2[peers_idx]
      if (length(peers_idx) >= 4) {
        q75          <- quantile(peer_combined, 0.75, na.rm = TRUE)
        top_peer_idx <- peers_idx[peer_combined >= q75]
      } else {
        top_peer_idx <- peers_idx
      }

      target_pc1 <- mean(score_data$PC1[top_peer_idx], na.rm = TRUE)
      target_pc2 <- mean(score_data$PC2[top_peer_idx], na.rm = TRUE)
      org_pc1    <- highlight_data$PC1[1]
      org_pc2    <- highlight_data$PC2[1]

      dx          <- target_pc1 - org_pc1
      dy          <- target_pc2 - org_pc2
      dist_target <- sqrt(dx^2 + dy^2)

      if (dist_target > 0.05) {
        dir_vec <- c(dx, dy) / dist_target

        # --- Gap analysis in original Likert space ---
        avail_dims <- names(pca_input_raw)
        org_row    <- which(analysis_complete$organization == highlight_org)[1]
        org_likert <- as.numeric(pca_input_raw[org_row, avail_dims])
        names(org_likert) <- avail_dims

        peer_likert <- colMeans(
          pca_input_raw[top_peer_idx, avail_dims, drop = FALSE], na.rm = TRUE
        )

        # Positive gap = room for improvement toward the peer target
        gap <- peer_likert - org_likert

        # Projection of each dimension's PC1/PC2 loading onto the target direction
        projection <- vapply(avail_dims, function(d) {
          sem <- semantic_names[d]
          if (sem %in% rownames(pca_fit$rotation))
            sum(pca_fit$rotation[sem, 1:2] * dir_vec)
          else
            0
        }, numeric(1))
        names(projection) <- avail_dims

        # Impact: gap × projection — large positive value = most leverage
        impact   <- gap * projection
        pos_imp  <- sort(impact[impact > 0], decreasing = TRUE)
        top_dims <- names(pos_imp)[seq_len(min(3, length(pos_imp)))]

        dim_display <- c(
          "mttd_hours"                             = "MTTD",
          "mttr_hours"                             = "MTTR",
          "residual_risk"                          = "Residual Risk",
          "vulnerability"                          = "Vulnerability",
          "pen_test_remaining_issues"              = "Pen Test Issues",
          "cybersecurity_percent_of_it_budget"     = "Cyber IT Budget",
          "cybersecurity_percent_of_total_revenue" = "Cyber Revenue %",
          "cyber_training_frequency_months"        = "Training Frequency",
          "multiple_frameworks_percent"            = "Frameworks",
          "privacy_framework_percent"              = "Privacy Framework"
        )

        improve_text <- paste0(
          highlight_org, " — Improve:\n",
          paste(unname(dim_display[top_dims]), collapse = ", ")
        )

        # Arrow stops just short of the target point
        shrink <- min(0.15, dist_target * 0.1)
        arrow_df <- data.frame(
          x      = org_pc1,
          y      = org_pc2,
          xend   = target_pc1 - shrink * dir_vec[1],
          yend   = target_pc2 - shrink * dir_vec[2],
          sector = highlight_data$sector[1]
        )

        # Annotation pinned to the bottom of the panel, centred horizontally
        annot_df <- data.frame(
          x      = 0,
          y      = -Inf,
          label  = improve_text,
          sector = highlight_data$sector[1]
        )

        scatter_plot <- scatter_plot +
          geom_segment(
            data = arrow_df,
            aes(x = x, y = y, xend = xend, yend = yend),
            arrow = arrow(length = unit(0.25, "cm"), type = "closed"),
            colour = "black", linewidth = 0.9,
            inherit.aes = FALSE
          ) +
          geom_label(
            data = annot_df,
            aes(x = x, y = y, label = label),
            fill = "lightyellow", colour = "black",
            size = 3.5, fontface = "italic",
            label.padding = unit(0.3, "lines"),
            vjust = 0, hjust = 0.5,
            inherit.aes = FALSE
          )
      }
    }

    # Highlighted point and org name label
    scatter_plot <- scatter_plot +
      geom_point(
        data = highlight_data,
        colour = "black", fill = "yellow", shape = 21,
        size = 4, stroke = 1.2,
        show.legend = FALSE
      ) +
      geom_label_repel(
        data = highlight_data,
        aes(label = organization),
        colour = "black", fill = "yellow",
        fontface = "bold", size = 4.5,
        box.padding = 0.5, point.padding = 0.4,
        show.legend = FALSE
      )
  }
}

ggsave(
  output_file("pca_likert_mapping_scatter_by_sector.png"),
  scatter_plot,
  width = 13,
  height = 9,
  dpi = 300
)

# ---- 8. Security posture by sector: violin + box plot -------------------------
# Sectors ordered weakest to strongest by median PC1 so the chart reads left-to-right.
sector_order <- score_data |>
  group_by(sector) |>
  summarise(median_pc1 = median(PC1, na.rm = TRUE), .groups = "drop") |>
  arrange(median_pc1) |>
  pull(sector) |>
  as.character()

violin_data <- score_data |>
  mutate(sector = factor(as.character(sector), levels = sector_order))

violin_plot <- ggplot(violin_data, aes(x = sector, y = PC1, fill = sector)) +
  geom_violin(trim = FALSE, alpha = 0.55, show.legend = FALSE) +
  geom_boxplot(width = 0.12, outlier.size = 1.2, alpha = 0.85, show.legend = FALSE) +
  geom_hline(yintercept = 0, linewidth = 0.4, linetype = "dashed", colour = "grey40") +
  labs(
    title = "Security Posture Distribution by Sector",
    subtitle = paste0("PC1 scores (", pc1_percent, "% variance); higher = stronger posture; ordered by median"),
    x = NULL,
    y = paste0("PC1 (", pc1_percent, "% variance explained)")
  ) +
  theme_minimal(base_size = 15) +
  theme(
    panel.grid.minor = element_blank(),
    axis.text.x = element_text(angle = 35, hjust = 1)
  )

ggsave(
  output_file("pca_likert_mapping_security_by_sector_violin.png"),
  violin_plot,
  width = 11,
  height = 7,
  dpi = 300
)

# ---- 9. Security heat map: sectors x dimensions --------------------------------
dim_labels_heatmap <- c(
  "mttd_hours"                             = "MTTD",
  "mttr_hours"                             = "MTTR",
  "residual_risk"                          = "Residual Risk",
  "vulnerability"                          = "Vulnerability",
  "pen_test_remaining_issues"              = "Pen Test Issues",
  "cybersecurity_percent_of_it_budget"     = "Cyber IT Budget",
  "cybersecurity_percent_of_total_revenue" = "Cyber Revenue %",
  "cyber_training_frequency_months"        = "Training Frequency",
  "multiple_frameworks_percent"            = "Frameworks",
  "privacy_framework_percent"              = "Privacy Framework"
)

avail_heatmap_dims <- intersect(names(dim_labels_heatmap), names(pca_input_raw))

# Build long format without an extra package dependency
heatmap_long <- do.call(rbind, lapply(avail_heatmap_dims, function(d) {
  data.frame(
    sector    = as.character(analysis_complete$sector),
    dimension = unname(dim_labels_heatmap[d]),
    score     = as.numeric(pca_input_raw[[d]]),
    stringsAsFactors = FALSE
  )
}))

heatmap_summary <- heatmap_long |>
  group_by(sector, dimension) |>
  summarise(mean_score = mean(score, na.rm = TRUE), .groups = "drop") |>
  mutate(
    sector    = factor(sector, levels = sector_order),
    dimension = factor(
      dimension,
      levels = rev(unname(dim_labels_heatmap[avail_heatmap_dims]))
    ),
    text_col = ifelse(abs(mean_score - 4.5) > 1.5, "white", "grey10")
  )

heatmap_plot <- ggplot(heatmap_summary, aes(x = sector, y = dimension, fill = mean_score)) +
  geom_tile(colour = "white", linewidth = 0.6) +
  geom_text(
    aes(label = sprintf("%.1f", mean_score), colour = text_col),
    size = 3.5, fontface = "bold"
  ) +
  scale_colour_identity() +
  scale_fill_gradient2(
    low      = "#d73027",
    mid      = "#fee08b",
    high     = "#1a9850",
    midpoint = 4.5,
    limits   = c(2, 7),
    name     = "Mean\nLikert\nscore"
  ) +
  labs(
    title    = "Mean Security Score by Sector and Dimension",
    subtitle = "1–7 scale; higher = stronger posture; sectors ordered by overall PC1 median",
    x        = NULL,
    y        = NULL
  ) +
  theme_minimal(base_size = 15) +
  theme(
    panel.grid      = element_blank(),
    axis.text.x     = element_text(angle = 35, hjust = 1),
    legend.position = "right"
  )

ggsave(
  output_file("pca_likert_mapping_security_heatmap.png"),
  heatmap_plot,
  width = 13,
  height = 7,
  dpi = 300
)

# ---- 10. Single-organisation comparison charts --------------------------------
# Generated only when highlight_org is set and found in the data.
if (!is.na(highlight_org) && highlight_org %in% analysis_complete$organization) {

  org_comp_sector  <- as.character(
    analysis_complete$sector[analysis_complete$organization == highlight_org][1]
  )
  org_comp_row     <- which(analysis_complete$organization == highlight_org)[1]
  sector_comp_rows <- which(as.character(analysis_complete$sector) == org_comp_sector)

  n_comp_dims    <- length(avail_heatmap_dims)
  comp_dim_names <- unname(dim_labels_heatmap[avail_heatmap_dims])

  org_comp_scores   <- as.numeric(pca_input_raw[org_comp_row,  avail_heatmap_dims])
  sector_comp_means <- colMeans(
    pca_input_raw[sector_comp_rows, avail_heatmap_dims, drop = FALSE], na.rm = TRUE
  )
  sector_comp_q25   <- apply(
    pca_input_raw[sector_comp_rows, avail_heatmap_dims, drop = FALSE], 2,
    quantile, 0.25, na.rm = TRUE
  )
  sector_comp_q75   <- apply(
    pca_input_raw[sector_comp_rows, avail_heatmap_dims, drop = FALSE], 2,
    quantile, 0.75, na.rm = TRUE
  )

  # --- 10a. Radar chart: org vs sector ------------------------------------------
  theta_comp <- seq(pi / 2, pi / 2 - 2 * pi, length.out = n_comp_dims + 1)[-(n_comp_dims + 1)]

  to_radar_xy  <- function(scores) {
    data.frame(x = scores * cos(theta_comp), y = scores * sin(theta_comp))
  }
  close_radar  <- function(df) rbind(df, df[1, ])

  org_rxy   <- close_radar(to_radar_xy(org_comp_scores))
  mean_rxy  <- close_radar(to_radar_xy(sector_comp_means))
  q75_rxy   <- close_radar(to_radar_xy(sector_comp_q75))
  q25_rxy   <- close_radar(to_radar_xy(sector_comp_q25))

  radar_grid_ang  <- seq(0, 2 * pi, length.out = 200)
  radar_grid_circ <- do.call(rbind, lapply(c(2, 4, 6), function(r) {
    data.frame(
      x = r * cos(radar_grid_ang),
      y = r * sin(radar_grid_ang),
      r = as.character(r)
    )
  }))

  label_r_radar  <- 7.8
  radar_spoke_df <- data.frame(
    xend  = 7 * cos(theta_comp),
    yend  = 7 * sin(theta_comp),
    lx    = label_r_radar * cos(theta_comp),
    ly    = label_r_radar * sin(theta_comp),
    label = comp_dim_names,
    hjust = ifelse(cos(theta_comp) >  0.1, 0, ifelse(cos(theta_comp) < -0.1, 1, 0.5)),
    vjust = ifelse(sin(theta_comp) >  0.1, 0, ifelse(sin(theta_comp) < -0.1, 1, 0.5)),
    stringsAsFactors = FALSE
  )

  score_ref_comp <- data.frame(
    x     = c(2, 4, 6) * cos(theta_comp[1]),
    y     = c(2, 4, 6) * sin(theta_comp[1]),
    label = c("2", "4", "6")
  )

  radar_plot <- ggplot() +
    geom_path(data = radar_grid_circ,
              aes(x = x, y = y, group = r), colour = "grey85", linewidth = 0.3) +
    geom_segment(data = radar_spoke_df,
                 aes(x = 0, y = 0, xend = xend, yend = yend),
                 colour = "grey80", linewidth = 0.3) +
    geom_polygon(data = q75_rxy, aes(x = x, y = y), fill = "steelblue", alpha = 0.18) +
    geom_path(data    = q25_rxy, aes(x = x, y = y),
              colour = "steelblue", linewidth = 0.5, linetype = "dotted") +
    geom_path(data    = mean_rxy, aes(x = x, y = y),
              colour = "steelblue", linewidth = 1.0, linetype = "dashed") +
    geom_point(data   = mean_rxy[-nrow(mean_rxy), ], aes(x = x, y = y),
               colour = "steelblue", size = 1.8) +
    geom_polygon(data = org_rxy, aes(x = x, y = y), fill = "#e6550d", alpha = 0.15) +
    geom_path(data    = org_rxy, aes(x = x, y = y), colour = "#e6550d", linewidth = 1.3) +
    geom_point(data   = org_rxy[-nrow(org_rxy), ], aes(x = x, y = y),
               colour = "#e6550d", size = 2.5) +
    geom_text(data = radar_spoke_df,
              aes(x = lx, y = ly, label = label, hjust = hjust, vjust = vjust),
              size = 3.5) +
    geom_text(data = score_ref_comp, aes(x = x, y = y, label = label),
              colour = "grey50", size = 2.8, hjust = -0.3) +
    coord_equal(
      xlim = c(-label_r_radar * 1.4, label_r_radar * 1.4),
      ylim = c(-label_r_radar * 1.4, label_r_radar * 1.4)
    ) +
    labs(
      title    = paste0(highlight_org, ": Security Posture vs ", org_comp_sector, " Sector"),
      subtitle = paste0(
        highlight_org, " (orange)  |  Sector mean (blue dashed)  |  ",
        "Shaded = within sector 75th percentile  |  Dotted = 25th percentile"
      )
    ) +
    theme_void(base_size = 15) +
    theme(
      plot.title    = element_text(face = "bold", hjust = 0.5, size = 16),
      plot.subtitle = element_text(hjust = 0.5, colour = "grey40", size = 11),
      plot.margin   = margin(10, 10, 10, 10)
    )

  ggsave(
    output_file("pca_likert_mapping_org_radar.png"),
    radar_plot,
    width  = 10,
    height = 10,
    dpi    = 300
  )

  # --- 10b. Diverging bar chart: gap vs sector mean ----------------------------
  gap_df <- data.frame(
    dimension = comp_dim_names,
    gap       = org_comp_scores - sector_comp_means,
    stringsAsFactors = FALSE
  )
  gap_df$dimension <- factor(gap_df$dimension,
                              levels = gap_df$dimension[order(gap_df$gap)])
  gap_df$direction <- ifelse(gap_df$gap >= 0, "Above sector mean", "Below sector mean")

  gap_plot <- ggplot(gap_df, aes(x = dimension, y = gap, fill = direction)) +
    geom_col(width = 0.65, show.legend = TRUE) +
    geom_hline(yintercept = 0, linewidth = 0.6, colour = "grey30") +
    geom_text(
      aes(label = sprintf("%+.2f", gap),
          hjust = ifelse(gap >= 0, -0.15, 1.15)),
      size = 3.5, colour = "grey20"
    ) +
    coord_flip(clip = "off") +
    scale_fill_manual(
      values = c("Above sector mean" = "#1a9850", "Below sector mean" = "#d73027"),
      name   = NULL
    ) +
    scale_y_continuous(expand = expansion(mult = c(0.25, 0.25))) +
    labs(
      title    = paste0(highlight_org, ": Score Gap vs ", org_comp_sector, " Sector Mean"),
      subtitle = "Positive = above sector average; negative = below; sorted by gap",
      x        = NULL,
      y        = "Score difference (1–7 Likert scale)"
    ) +
    theme_minimal(base_size = 15) +
    theme(
      panel.grid.minor   = element_blank(),
      panel.grid.major.y = element_blank(),
      legend.position    = "bottom"
    )

  ggsave(
    output_file("pca_likert_mapping_org_gap_chart.png"),
    gap_plot,
    width  = 10,
    height = 7,
    dpi    = 300
  )

  # --- 10c. Ranked position chart -----------------------------------------------
  sector_rank_data <- score_data[as.character(score_data$sector) == org_comp_sector, ] |>
    arrange(PC1) |>
    mutate(
      rank         = seq_len(n()),
      is_highlight = organization == highlight_org
    )

  org_rank_pos   <- sector_rank_data$rank[sector_rank_data$is_highlight]
  n_sector_orgs  <- nrow(sector_rank_data)
  org_percentile <- round(100 * (org_rank_pos - 1) / max(n_sector_orgs - 1, 1))

  rank_plot <- ggplot(sector_rank_data, aes(x = rank, y = PC1)) +
    geom_segment(
      aes(xend = rank, y = min(PC1) - 0.3, yend = PC1),
      colour = "grey75", linewidth = 0.5
    ) +
    geom_point(aes(colour = is_highlight, size = is_highlight), show.legend = FALSE) +
    geom_text(
      data  = sector_rank_data[sector_rank_data$is_highlight, ],
      aes(label = paste0(organization, "\n(", org_percentile, "th percentile)")),
      hjust = -0.1, vjust = 0.5, size = 3.5, fontface = "bold", colour = "#e6550d"
    ) +
    scale_colour_manual(values = c("FALSE" = "steelblue", "TRUE" = "#e6550d")) +
    scale_size_manual(values   = c("FALSE" = 2.0,         "TRUE" = 4.5)) +
    scale_x_continuous(breaks  = seq_len(n_sector_orgs)) +
    coord_flip(clip = "off") +
    labs(
      title    = paste0(highlight_org, ": Overall Security Rank in ", org_comp_sector, " Sector"),
      subtitle = paste0("Ranked by PC1 (", pc1_percent, "% variance); ",
                        n_sector_orgs, " organisations in sector"),
      x        = "Rank (1 = lowest posture)",
      y        = paste0("PC1 (", pc1_percent, "% variance explained)")
    ) +
    theme_minimal(base_size = 15) +
    theme(
      panel.grid.minor   = element_blank(),
      panel.grid.major.y = element_blank()
    )

  ggsave(
    output_file("pca_likert_mapping_org_sector_rank.png"),
    rank_plot,
    width  = 10,
    height = min(40, max(5, 0.25 * n_sector_orgs + 2)),
    dpi    = 300
  )
}

# ---- 11. Console output -------------------------------------------------------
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
cat("  pca_likert_mapping_security_by_sector_violin.png\n")
cat("  pca_likert_mapping_security_heatmap.png\n")
cat("  pca_likert_mapping_loadings.csv\n")
cat("  pca_likert_mapping_scores.csv\n")
cat("  pca_likert_mapping_variance_explained.csv\n")
cat("  pca_likert_mapping_normalization_check.csv\n")
if (!is.na(highlight_org) && highlight_org %in% analysis_complete$organization) {
  cat("  pca_likert_mapping_org_radar.png\n")
  cat("  pca_likert_mapping_org_gap_chart.png\n")
  cat("  pca_likert_mapping_org_sector_rank.png\n")
}

