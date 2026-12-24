cc <- function(fn, x, ...) !suppressWarnings(suppressMessages(fn(x, value = "flagged", verbose = FALSE, ...)))

species_data <- function(seed = 3) {
  set.seed(seed)
  mk <- function(sp, n, lon, lat, sd) data.frame(species = sp, decimalLongitude = rnorm(n, lon, sd),
                                                 decimalLatitude = rnorm(n, lat, sd))
  rbind(mk("a", 300, 10, 50, 2), mk("b", 200, -60, -10, 3), mk("c", 5, 0, 0, 1),
        data.frame(species = c("a", "a", "b"), decimalLongitude = c(80, 100, 20), decimalLatitude = c(-20, 30, 40)))
}

fossil_data <- function(seed = 4) {
  set.seed(seed)
  f <- data.frame(accepted_name = rep(c("A", "B"), c(60, 40)), lng = runif(100, -10, 10), lat = runif(100, 40, 50))
  f$min_ma <- round(runif(100, 10, 30))
  f$max_ma <- f$min_ma + sample(c(1, 2, 3, 40), 100, TRUE, c(.4, .3, .25, .05))
  f
}
fossil_cols <- occ_columns(lon = "lng", lat = "lat", species = "accepted_name")

test_that("outlier matches cc_outl on the exact path for every method", {
  skip_if_not_installed("CoordinateCleaner")
  x <- species_data()
  for (m in c("quantile", "mad", "distance")) {
    ours <- flag_threads(x, tests = "outlier", settings = list(outlier = list(method = m)))$flag_outlier
    expect_identical(ours, cc(CoordinateCleaner::cc_outl, x, method = m), info = m)
  }
  # species with fewer than min_occs distinct points are not tested
  expect_false(any(flag_threads(x, tests = "outlier")$flag_outlier[x$species == "c"]))
})

test_that("the raster approximation flags the records of outlier cells", {
  set.seed(1)
  n <- 12000
  x <- data.frame(species = "a", decimalLongitude = c(runif(n - 20, 10, 20), runif(20, 120, 130)),
                  decimalLatitude = c(runif(n - 20, 40, 50), runif(20, -30, -20)))
  f <- flag_threads(x, tests = "outlier")$flag_outlier
  expect_identical(which(f), (n - 19):n)
  # CoordinateCleaner 3.0.1 computes the same cell statistics but its mapping
  # from flagged cells back to records returns no records.
  skip_if_not_installed("CoordinateCleaner")
  skip_on_cran()
  expect_false(any(cc(CoordinateCleaner::cc_outl, x)))
})

test_that("raster cell statistics follow the terra grid and geosphere distances", {
  skip_if_not_installed("terra")
  skip_if_not_installed("geosphere")
  x <- species_data()
  x <- x[x$species == "a", ]
  s <- check_settings(list(outlier = list(thinning = TRUE)))$outlier
  ext <- c(range(x$decimalLongitude), range(x$decimalLatitude))
  grid <- OccurrenceCleaner:::outlier_grid(ext, s$thinning_res)
  ras <- terra::rast(terra::ext(ext[1], ext[2], ext[3], ext[4]) + 2 * s$thinning_res, resolution = s$thinning_res)
  expect_equal(c(grid$nrow, grid$ncol), c(terra::nrow(ras), terra::ncol(ras)))
  cid <- OccurrenceCleaner:::grid_cell(grid, x$decimalLongitude, x$decimalLatitude)
  expect_identical(as.numeric(cid), as.numeric(terra::cellFromXY(ras, cbind(x$decimalLongitude, x$decimalLatitude))))
  tb <- table(cid)
  cells <- as.numeric(names(tb))
  xy <- terra::xyFromCell(ras, cells)
  d <- geosphere::distm(xy, fun = geosphere::distHaversine) / 1000
  d[d == 0] <- NA
  one <- c(0L, length(tb))
  expect_equal(OccurrenceCleaner:::cpp_cell_dist(xy[, 1], xy[, 2], as.numeric(tb), one, FALSE, 25)$mean,
               rowMeans(d, na.rm = TRUE))
  w <- outer(as.numeric(tb), as.numeric(tb))
  dw <- geosphere::distm(xy, fun = geosphere::distHaversine) / 1000
  dw[dw == 0] <- 100 * mean(terra::res(ras)) / 2
  expect_equal(OccurrenceCleaner:::cpp_cell_dist(xy[, 1], xy[, 2], as.numeric(tb), one, TRUE,
                                                 100 * mean(terra::res(ras)) / 2)$mean,
               rowSums(round(dw * w)) / rowSums(w))
})

test_that("grouped cell statistics equal one call per group on any number of threads", {
  set.seed(8)
  n <- c(40L, 1L, 300L, 25L)
  cx <- runif(sum(n), -170, 170); cy <- runif(sum(n), -60, 70)
  count <- as.numeric(sample(1:50, sum(n), TRUE))
  start <- c(0L, cumsum(n))
  for (weighted in c(TRUE, FALSE)) {
    whole <- OccurrenceCleaner:::cpp_cell_dist(cx, cy, count, start, weighted, 25, n_threads = 1)
    for (g in seq_along(n)) {
      i <- (start[g] + 1L):start[g + 1L]
      alone <- OccurrenceCleaner:::cpp_cell_dist(cx[i], cy[i], count[i], c(0L, n[g]), weighted, 25)
      expect_identical(whole$mean[i], alone$mean)
      expect_identical(whole$min[i], alone$min)
    }
    expect_identical(OccurrenceCleaner:::cpp_cell_dist(cx, cy, count, start, weighted, 25, n_threads = 2), whole)
  }
})

test_that("age_range_outlier matches cf_range at taxon level", {
  skip_if_not_installed("CoordinateCleaner")
  f <- fossil_data()
  for (m in c("quantile", "mad")) {
    ours <- flag_threads(f, tests = "age_range_outlier", columns = fossil_cols,
                             settings = list(age_range_outlier = list(method = m)))$flag_age_range_outlier
    expect_identical(ours, cc(CoordinateCleaner::cf_range, f, lon = "lng", lat = "lat", method = m), info = m)
  }
})

test_that("age_outlier and spatiotemporal_outlier match cf_age and cf_outl when no age is drawn", {
  skip_if_not_installed("CoordinateCleaner")
  f <- fossil_data()
  f$max_ma <- f$min_ma
  f$min_ma[1:3] <- f$max_ma[1:3] <- c(200, 210, 190)
  f$lng[4:5] <- 150
  expect_identical(flag_threads(f, tests = "age_outlier", columns = fossil_cols)$flag_age_outlier,
                   cc(CoordinateCleaner::cf_age, f, lon = "lng", lat = "lat"))
  expect_identical(flag_threads(f, tests = "spatiotemporal_outlier", columns = fossil_cols)$flag_spatiotemporal_outlier,
                   cc(CoordinateCleaner::cf_outl, f, lon = "lng", lat = "lat"))
})

test_that("random age draws are seeded per taxon and do not depend on the input order", {
  f <- fossil_data()
  f$occurrence_no <- seq_len(nrow(f))
  cols <- occ_columns(lon = "lng", lat = "lat", species = "accepted_name", id = "occurrence_no")
  tests <- c("age_outlier", "spatiotemporal_outlier")
  a <- flag_occurrences(f, tests = tests, columns = cols)
  b <- flag_occurrences(f, tests = tests, columns = cols)
  expect_identical(a$flags, b$flags)
  sh <- sample(nrow(f))
  c2 <- flag_occurrences(f[sh, ], tests = tests, columns = cols)
  expect_identical(c2$flags[order(c2$occurrence_no)], a$flags)
  set.seed(99); r1 <- runif(1)
  set.seed(99); invisible(flag_occurrences(f, tests = tests, columns = cols)); r2 <- runif(1)
  expect_identical(r1, r2)
  expect_true(any(a$flag_age_outlier))
})

test_that("dataset_ddmm and dataset_rounded match cd_ddmm and cd_round", {
  skip_on_cran()
  skip_if_not_installed("CoordinateCleaner")
  set.seed(2)
  y <- data.frame(datasetKey = rep(c("big", "ddmm", "grid"), c(400, 400, 400)),
                  decimalLongitude = c(runif(400, 0, 20), floor(runif(400, 0, 20)) + sample(0:59, 400, TRUE) / 100,
                                       round(runif(400, 0, 20) * 2) / 2 + 0.01),
                  decimalLatitude = c(runif(400, 0, 20), floor(runif(400, 0, 20)) + sample(0:59, 400, TRUE) / 100,
                                      round(runif(400, 30, 50) * 2) / 2 + 0.01))
  f <- flag_threads(y, tests = c("dataset_ddmm", "dataset_rounded"))
  expect_identical(f$flag_dataset_ddmm, cc(CoordinateCleaner::cd_ddmm, y, ds = "datasetKey"))
  expect_identical(f$flag_dataset_rounded, cc(CoordinateCleaner::cd_round, y, ds = "datasetKey", graphs = FALSE))
  expect_identical(c(tapply(f$flag_dataset_ddmm, y$datasetKey, all)), c(big = FALSE, ddmm = TRUE, grid = TRUE))
})

test_that("histogram counts equal graphics::hist", {
  set.seed(5)
  v <- abs(c(runif(500, 0, 30), round(runif(300, 0, 30), 1)))
  b <- OccurrenceCleaner:::act_breaks(range(v))
  expect_identical(OccurrenceCleaner:::bin_counts(v, b), graphics::hist(v, breaks = 3000, plot = FALSE)$counts)
})

test_that("rounding kernels equal stats::cov and the windowed quantile fence", {
  set.seed(6)
  f <- c(rpois(400, 3), rep(c(0L, 0L, 9L), 300))
  mr <- round(length(f) * 0.9)
  gam <- vapply(seq_len(mr), function(k) stats::cov(f[-(1:k)], f[-((length(f) - k + 1):length(f))]), 0)
  expect_identical(OccurrenceCleaner:::lag_cov(f, mr), gam)
  gam <- gam / stats::var(f[1:mr])
  hits <- numeric(0); at <- integer(0)
  for (k in seq_len(mr - 10)) {
    sub <- gam[k:(k + 10)]
    hits <- c(hits, sub > stats::quantile(sub, 0.75, names = FALSE) + stats::IQR(sub) * 3)
    at <- c(at, k:(k + 10))
  }
  expect_identical(OccurrenceCleaner:::cpp_window_outlier_counts(gam, 10L, 3),
                   as.integer(tapply(hits, at, sum)))
})

test_that("the lagged covariance without long double equals the covariance in double", {
  set.seed(7)
  f <- rpois(60, 3) + 0.1
  add <- function(v) Reduce(`+`, v, 0)
  mean2 <- function(v) {
    m <- add(v) / length(v)
    m + add(v - m) / length(v)
  }
  cov2 <- function(a, b) add((a - mean2(a)) * (b - mean2(b))) / (length(a) - 1)
  want <- vapply(1:50, function(k) cov2(f[-(1:k)], f[seq_len(length(f) - k)]), 0)
  # A fused multiply-add in compiled code rounds once where R rounds twice.
  expect_equal(OccurrenceCleaner:::cpp_lag_cov(f, 50L, FALSE), want, tolerance = 1e-12)
})

test_that("small datasets and records without a dataset are not flagged", {
  y <- data.frame(datasetKey = c(rep("small", 3), rep(NA, 5)), decimalLongitude = c(1.1, 2.2, 3.3, 1:5),
                  decimalLatitude = c(1.1, 2.2, 3.3, 1:5))
  f <- flag_threads(y, tests = c("dataset_ddmm", "dataset_rounded"))
  expect_false(any(f$flag_dataset_rounded))
  expect_false(any(f$flag_dataset_ddmm[is.na(y$datasetKey)]))
})

test_that("range matches cc_iucn, with and without a buffer", {
  skip_if_not_installed("CoordinateCleaner")
  skip_if_not_installed("sf")
  x <- species_data()
  rg <- sf::st_sf(species = c("a", "b"), geometry = sf::st_sfc(
    sf::st_polygon(list(rbind(c(5, 45), c(15, 45), c(15, 55), c(5, 55), c(5, 45)))),
    sf::st_polygon(list(rbind(c(-70, -20), c(-50, -20), c(-50, 0), c(-70, 0), c(-70, -20)))), crs = 4326))
  expect_identical(flag_threads(x, tests = "range", gazetteers = list(range = rg))$flag_range,
                   cc(CoordinateCleaner::cc_iucn, x, range = rg))
  expect_identical(flag_threads(x, tests = "range", gazetteers = list(range = rg),
                                    buffers = list(range = 100000))$flag_range,
                   cc(CoordinateCleaner::cc_iucn, x, range = rg, buffer = 100000))
  # species without a range polygon are not flagged
  expect_false(any(flag_threads(x, tests = "range", gazetteers = list(range = rg))$flag_range[x$species == "c"]))
  expect_error(flag_occurrences(x, tests = "range"), "range polygons")
})

test_that("aohi matches cc_aohi up to the 72-gon band", {
  skip_if_not_installed("CoordinateCleaner")
  skip_if_not_installed("geosphere")
  set.seed(6)
  a <- reference_points("aohi", "CoordinateCleaner")
  p <- geosphere::destPoint(as.matrix(a[sample(nrow(a), 400, TRUE), ]), runif(400, 0, 360), runif(400, 5000, 15000))
  z <- data.frame(species = "a", decimalLongitude = p[, 1], decimalLatitude = p[, 2])
  ours <- flag_threads(z, tests = "aohi", reference = "CoordinateCleaner")$flag_aohi
  theirs <- cc(CoordinateCleaner::cc_aohi, z)
  expect_true(all(ours[theirs]))
  extra <- which(ours & !theirs)
  if (length(extra)) {
    d <- apply(geosphere::distm(cbind(z$decimalLongitude[extra], z$decimalLatitude[extra]), as.matrix(a)), 1, min)
    expect_true(all(d >= 10000 * cos(pi / 72) * (1 - 1e-3)))
  }
  expect_gt(nrow(reference_points("aohi")), 300)
})

test_that("group tests give the same flags on streamed input as on a data frame", {
  x <- species_data()
  x$datasetKey <- sample(c("d1", "d2"), nrow(x), TRUE)
  x$min_ma <- round(runif(nrow(x), 10, 30))
  x$max_ma <- x$min_ma + sample(c(1, 2, 40), nrow(x), TRUE, c(.5, .45, .05))
  x$gbifID <- as.character(seq_len(nrow(x)))
  x <- x[sample(nrow(x)), ]
  x <- rbind(x, transform(x[sample(nrow(x), 50), ], gbifID = paste0("copy", 1:50)))
  tests <- c("invalid", "duplicate", "outlier", "age_outlier", "spatiotemporal_outlier", "age_range_outlier",
             "dataset_ddmm", "dataset_rounded")
  src <- tempfile(); dir.create(src)
  parts <- lapply(1:3, function(i) x[seq(i, nrow(x), 3), ])
  for (i in 1:3) vectra::write_vtr(parts[[i]], file.path(src, sprintf("p%d.vtr", i)), batch_size = 97)
  df <- flag_occurrences(do.call(rbind, parts), tests = tests)
  expect_gt(sum(df$flag_duplicate), 0)
  out <- tempfile()
  o <- flag_occurrences(src, tests = tests, out = out, verbose = FALSE)
  s <- as.data.frame(vectra::collect(flagged_table(o)))
  expect_identical(s$gbifID, df$gbifID)
  expect_identical(s$flags, df$flags)
  expect_false(dir.exists(file.path(out, ".group")))
})

test_that("an interrupted group stage resumes from its checkpoint with the same result", {
  skip_on_cran()
  x <- species_data()
  x$datasetKey <- sample(c("d1", "d2"), nrow(x), TRUE)
  x <- rbind(x, x[sample(nrow(x), 80), ])
  src <- tempfile(); dir.create(src)
  for (i in 1:3) vectra::write_vtr(x[seq(i, nrow(x), 3), ], file.path(src, sprintf("p%d.vtr", i)), batch_size = 61)
  units <- stream_units(src)
  bits <- function(res) unlist(lapply(seq_along(units), function(u)
    hits_lookup(hits_reader(res$hits), u, 1L, unit_rows(units[[u]]))))
  real <- each_chunk
  # The second configuration sends every species to the raster approximation,
  # whose cell counts are checkpointed beside the state.
  for (thin in c(FALSE, TRUE)) {
    cfg <- flag_config(tests = c("invalid", "duplicate", "outlier", "dataset_ddmm", "dataset_rounded"),
                       settings = list(outlier = list(thinning = thin)))
    cols <- resolve_test_columns(cfg$columns, table_names(units[[1]]$open()), cfg$tests)
    ref <- group_pass(units, cfg, cols, dir = tempfile(), checkpoint_secs = 0, flush_rows = 40)
    expect_gt(sum(has_flag(bits(ref), "duplicate")), 0)
    if (thin) expect_gt(length(ref$raster), 0)

    # Interrupt each pass after the first chunk of its second unit has been
    # bucketed, then resume from the same directory.
    for (stop_at in c(2L, 5L)) {
      dir <- tempfile()
      calls <- 0L
      with_mocked_bindings(
        expect_error(group_pass(units, cfg, cols, dir = dir, checkpoint_secs = 0, flush_rows = 40), "interrupted"),
        each_chunk = function(units, f, cols, which = seq_along(units)) {
          calls <<- calls + 1L
          if (calls != stop_at) return(real(units, f, cols, which))
          real(units, function(chunk, u, first) {
            f(chunk, u, first)
            stop("interrupted")
          }, cols, which)
        })
      expect_true(file.exists(file.path(dir, "state.rds")))
      res <- group_pass(units, cfg, cols, dir = dir, checkpoint_secs = 0, flush_rows = 40)
      expect_identical(bits(res), bits(ref))
      expect_identical(res$datasets, ref$datasets)
      expect_identical(res$raster, ref$raster)
    }
  }

  # A state written in the layout before the counts tables is not resumed.
  dir <- tempfile(); dir.create(dir)
  saveRDS(list(stage = "pass1", unit = 2L, cells = list()), file.path(dir, "state.rds"))
  expect_error(group_pass(units, cfg, cols, dir = dir), "earlier version")
  # Nor is a finished stage of another layout, whose decisions were made by
  # other rules.
  dir <- tempfile()
  group_pass(units, cfg, cols, dir = dir)
  expect_identical(group_pass(units, cfg, cols, dir = dir)$datasets, ref$datasets)
  st <- readRDS(file.path(dir, "state.rds"))
  expect_identical(st$stage, "done")
  st$format <- 2L
  saveRDS(st, file.path(dir, "state.rds"))
  expect_error(group_pass(units, cfg, cols, dir = dir), "earlier version")
})

test_that("decided buckets are removed once a checkpoint records them", {
  x <- species_data()
  x <- rbind(x, x[sample(nrow(x), 80), ])
  src <- tempfile(); dir.create(src)
  for (i in 1:3) vectra::write_vtr(x[seq(i, nrow(x), 3), ], file.path(src, sprintf("p%d.vtr", i)), batch_size = 61)
  units <- stream_units(src)
  bits <- function(res) unlist(lapply(seq_along(units), function(u)
    hits_lookup(hits_reader(res$hits), u, 1L, unit_rows(units[[u]]))))
  cfg <- flag_config(tests = c("invalid", "duplicate"))
  cols <- resolve_test_columns(cfg$columns, table_names(units[[1]]$open()), cfg$tests)
  ref <- group_pass(units, cfg, cols, dir = tempfile(), checkpoint_secs = 0, flush_rows = 40)

  dir <- tempfile()
  real <- parts_each
  calls <- 0L
  with_mocked_bindings(
    expect_error(group_pass(units, cfg, cols, dir = dir, checkpoint_secs = 0, flush_rows = 40), "interrupted"),
    parts_each = function(p, key, f) {
      calls <<- calls + 1L
      if (calls == 3L) stop("interrupted")
      real(p, key, f)
    })
  st <- readRDS(file.path(dir, "state.rds"))
  expect_identical(st$stage, "decide_duplicate")
  expect_identical(st$decided, 2L)
  keys <- as.character(sort(as.numeric(names(st$stores$dup))))
  left <- sub("^b-(.*)[.]vtr$", "\\1", list.files(file.path(dir, "duplicate")))
  expect_setequal(left, keys[-(1:2)])
  # Leftovers of interrupted writes are removed on resume.
  junk <- file.path(dir, c("state.rds.tmp", "cells-999.bin", "hits/h-1-0.vtr.tmp", "duplicate/sub-5/b-1.vtr"))
  dir.create(file.path(dir, "duplicate/sub-5"))
  for (f in junk) writeLines("x", f)
  res <- group_pass(units, cfg, cols, dir = dir, checkpoint_secs = 0, flush_rows = 40)
  expect_identical(bits(res), bits(ref))
  expect_false(any(file.exists(junk)))
})

test_that("compacting a store keeps its rows and their order", {
  p <- new_parts(tempfile(), "h", flush_rows = 5)
  for (i in 1:40) parts_add(p, data.frame(row = i, bits = i %% 3L), if (i %% 2L) "a" else "b")
  before <- lapply(parts_keys(p), function(k) parts_read(p, k))
  size <- sum(file.size(list.files(p$dir, full.names = TRUE)))
  parts_compact(p)
  expect_identical(lapply(parts_keys(p), function(k) parts_read(p, k)), before)
  expect_lte(sum(file.size(list.files(p$dir, full.names = TRUE))), size)
})

test_that("settings are validated", {
  x <- species_data()
  expect_error(flag_occurrences(x, tests = "outlier", settings = list(nope = list())), "no entry")
  expect_error(flag_occurrences(x, tests = "outlier", settings = list(outlier = list(meth = "mad"))), "no entry")
  expect_error(flag_occurrences(x, tests = "outlier", settings = list(outlier = list(method = "x"))), "must be one of")
  expect_error(flag_occurrences(x, tests = "outlier", settings = list(outlier = list(mltpl = "a"))), "single number")
})

test_that("the sampling correction keeps outliers only in well-sampled countries", {
  set.seed(1)
  x <- rbind(data.frame(species = "a", decimalLongitude = rnorm(200, 10, 1), decimalLatitude = rnorm(200, 50, 1)),
             data.frame(species = "a", decimalLongitude = c(2.35, 37.6), decimalLatitude = c(48.86, 55.75)))
  expect_identical(which(flag_occurrences(x, tests = "outlier")$flag_outlier), 201:202)
  tab <- data.frame(country = c("FR", "RU", "DE", "AT"), records = c(5e7, 1e5, 6e7, 1e7))
  f <- flag_occurrences(x, tests = "outlier", gazetteers = list(sampling = tab),
                        settings = list(outlier = list(sampling_thresh = 0.25)))
  expect_identical(which(f$flag_outlier), 201L)
  expect_match(attr(f, "occ_reference"), "sampling 4 countries")
  expect_error(flag_occurrences(x, tests = "outlier", settings = list(outlier = list(sampling_thresh = 0.25))),
               "records per country")
})

test_that("country areas are close to the surveyed areas", {
  a <- OccurrenceCleaner:::country_areas_km2(OccurrenceCleaner:::polygon_layer("country_mismatch", "OccurrenceCleaner", 110))
  expect_equal(unname(a["AT"]), 83879, tolerance = 0.01)
  expect_equal(unname(a["DE"]), 357022, tolerance = 0.01)
  expect_lt(unname(a["ZA"]), 1221037 * 1.01)
})

test_that("dataset_rounded tests datasets of min_unique_ds_size distinct coordinates above the default", {
  set.seed(2)
  y <- data.frame(datasetKey = rep(c("big", "grid"), c(400, 400)),
                  decimalLongitude = c(runif(400, 0, 20), round(runif(400, 0, 20) * 2) / 2 + 0.01),
                  decimalLatitude = c(runif(400, 0, 20), round(runif(400, 30, 50) * 2) / 2 + 0.01))
  flagged <- function(k) {
    f <- flag_occurrences(y, tests = "dataset_rounded", settings = list(dataset_rounded = list(min_unique_ds_size = k)))
    c(tapply(f$flag_dataset_rounded, y$datasetKey, all))
  }
  expect_identical(flagged(4), c(big = FALSE, grid = TRUE))
  expect_identical(flagged(10), c(big = FALSE, grid = TRUE))
  # the grid has 41 x 41 distinct coordinates at most
  expect_identical(flagged(5000), c(big = FALSE, grid = FALSE))
})

test_that("distinct coordinates of a dataset are held only until the minimum is reached", {
  set.seed(1)
  pool <- cbind(runif(500), runif(500))
  draws <- lapply(1:40, function(i) pool[sample(500, 60, TRUE), ])
  seen <- vapply(seq_along(draws), function(i) nrow(unique(do.call(rbind, draws[1:i]))), 0L)
  for (k in c(1, 4, 60.5, 300, seen[40], seen[40] + 1L, Inf)) {
    p <- NULL
    for (i in seq_along(draws)) {
      p <- points_add(p, draws[[i]][, 1], draws[[i]][, 2], k)
      expect_identical(points_reach(p, k), seen[i] >= k)
      expect_lte(length(p$z), 2 * seen[i])
      if (p$reached) expect_length(p$z, 0L)
    }
  }
  # in the group stage: none are held when no dataset can have that many, or
  # when only the other dataset test runs
  y <- data.frame(datasetKey = rep(c("a", "b"), 200), decimalLongitude = runif(400, 0, 20),
                  decimalLatitude = runif(400, 0, 20))
  asked <- list()
  real <- ds_pass0
  run <- function(tests, k) with_mocked_bindings(
    flag_occurrences(y, tests = tests, settings = list(dataset_rounded = list(min_unique_ds_size = k))),
    ds_pass0 = function(ds, key, lon, lat, ok, min_points) {
      asked[[length(asked) + 1L]] <<- min_points %||% "none"
      real(ds, key, lon, lat, ok, min_points)
    })
  run("dataset_rounded", 400); run("dataset_rounded", 401); run("dataset_rounded", Inf); run("dataset_ddmm", 4)
  expect_identical(asked, list(400, "none", "none", "none"))
})

test_that("records with an empty dataset key are not flagged by the dataset tests", {
  set.seed(2)
  y <- data.frame(datasetKey = rep(c("", "grid", NA), c(400, 400, 5)),
                  decimalLongitude = c(round(runif(400, 0, 20) * 2) / 2 + 0.01, round(runif(400, 0, 20) * 2) / 2 + 0.01, 1:5),
                  decimalLatitude = c(round(runif(400, 30, 50) * 2) / 2 + 0.01, round(runif(400, 30, 50) * 2) / 2 + 0.01, 1:5))
  f <- flag_occurrences(y, tests = c("dataset_ddmm", "dataset_rounded"))
  expect_identical(f$flag_dataset_rounded, y$datasetKey %in% "grid")
  expect_false(any(f$flag_dataset_ddmm[!y$datasetKey %in% "grid"]))
})

test_that("the grouped tests run on a data frame without rows", {
  x <- data.frame(species = character(), datasetKey = character(), decimalLongitude = numeric(),
                  decimalLatitude = numeric(), stringsAsFactors = FALSE)
  f <- flag_occurrences(x, tests = c("invalid", "duplicate", "outlier", "dataset_ddmm", "dataset_rounded"))
  expect_identical(nrow(f), 0L)
  expect_identical(f$flags, integer())
  expect_identical(f$flag_duplicate, logical())
})

test_that("rows beyond the integer range keep their group flags", {
  expect_identical(chunk_rows(2^31, 3L), 2^31 + 0:2)
  expect_type(chunk_rows(1L, 2L), "double")
  first <- NULL
  each_chunk(list(list(open = function() data.frame(a = 1:2))), function(chunk, u, f) first <<- f, cols = NULL)
  expect_type(first, "double")
  # in memory and through the .vtr files of a store on disk
  for (dir in list(NULL, tempfile("hits"))) {
    h <- new_parts(dir, "h")
    hits_add(h, 1, c(5, 2^31 + 5, 2^31 + 5, 2^33), c("duplicate"))
    hits_add(h, 1, 2^31 + 5, "outlier")
    reader <- hits_reader(h)
    expect_identical(hits_lookup(reader, 1, 2^31 + 1, 8L),
                     replace(integer(8), 5L, flag_mask(c("duplicate", "outlier"))))
    expect_identical(which(hits_lookup(reader, 1, 2^33 - 2, 4L) != 0L), 3L)
    expect_identical(which(hits_lookup(reader, 1, 1, 10L) != 0L), 5L)
    expect_identical(sum(hits_lookup(reader, 2, 2^31 + 1, 8L)), 0L)
  }
  # a bucket store returns the rows it was given
  p <- new_parts(tempfile("rows"), "b")
  parts_add(p, data.frame(unit = 1, row = c(7, 2^31 + 7, 2^40)), c(0, 0, 0))
  expect_identical(parts_keys(p), "0")
  expect_identical(parts_read(p, "0")$row, c(7, 2^31 + 7, 2^40))
})

test_that("a record with invalid coordinates takes no part in the spatiotemporal test", {
  set.seed(1)
  x <- data.frame(accepted_name = "A", lng = c(runif(20, 0, 5), 3), lat = c(runif(20, 40, 45), 42),
                  min_ma = 20, max_ma = 20)
  cols <- occ_columns(lon = "lng", lat = "lat", species = "accepted_name")
  run <- function(d) flag_occurrences(d, tests = c("invalid", "spatiotemporal_outlier"), columns = cols)
  base <- run(x[1:20, ])
  for (v in list(c(999, 42), c(200, 42), c(3, 95), c(NA, 42))) {
    y <- x
    y$lng[21] <- v[1]; y$lat[21] <- v[2]
    f <- run(y)
    expect_true(f$flag_invalid[21])
    expect_false(f$flag_spatiotemporal_outlier[21])
    expect_identical(f$flag_spatiotemporal_outlier[1:20], base$flag_spatiotemporal_outlier)
  }
  # a valid record at that distance is flagged
  y <- x
  y$lng[21] <- 120; y$lat[21] <- -30
  expect_true(run(y)$flag_spatiotemporal_outlier[21])
})
