square <- function(x0, y0, w, crs = 4326) {
  m <- matrix(c(x0, y0, x0 + w, y0, x0 + w, y0 + w, x0, y0 + w, x0, y0), ncol = 2, byrow = TRUE)
  structure(list(m), class = c("XY", "POLYGON", "sfg"))
}
as_sfc <- function(polys, epsg = 4326) {
  structure(polys, class = c("sfc_POLYGON", "sfc"), crs = list(epsg = epsg))
}

test_that("a point gazetteer replaces the reference points of one test", {
  g <- data.frame(Longitude = 10, Latitude = 50)
  x <- data.frame(decimalLongitude = c(10, 10.05, 16.37), decimalLatitude = c(50, 50, 48.21))
  f <- flag_occurrences(x, tests = c("capital", "centroid"), gazetteers = list(capital = g))
  # 10.05 E is about 3.6 km east of the custom point at 50 N
  expect_identical(f$flag_capital, c(TRUE, TRUE, FALSE))
  expect_match(attr(f, "occ_reference"), "custom: capital 1 points md5 [0-9a-f]{32}")
  f2 <- flag_occurrences(x, tests = "capital", gazetteers = list(capital = g), buffers = list(capital = 1000))
  expect_identical(f2$flag_capital, c(TRUE, FALSE, FALSE))
})

test_that("polygon gazetteers replace land, urban areas and countries", {
  land <- as_sfc(list(square(0, 0, 10)))
  x <- data.frame(decimalLongitude = c(5, 15, -5), decimalLatitude = c(5, 5, 5), code = c("XA", "XA", "XB"))
  f <- flag_occurrences(x, tests = c("sea", "urban"), gazetteers = list(sea = land, urban = land))
  expect_identical(f$flag_sea, c(FALSE, TRUE, TRUE))
  expect_identical(f$flag_urban, c(TRUE, FALSE, FALSE))

  countries <- structure(data.frame(Code = c("XA", "XB")), class = c("sf", "data.frame"), sf_column = "geometry")
  countries$geometry <- as_sfc(list(square(0, 0, 10), square(-10, 0, 10)))
  f <- flag_occurrences(x, tests = "country_mismatch", columns = occ_columns(country = "code"),
                        gazetteers = list(country_mismatch = countries))
  expect_identical(f$flag_country_mismatch, c(FALSE, TRUE, FALSE))
})

test_that("gazetteers are validated", {
  x <- data.frame(decimalLongitude = 1, decimalLatitude = 1)
  expect_error(flag_occurrences(x, tests = "capital", gazetteers = data.frame(lon = 1, lat = 1)), "named list")
  expect_error(flag_occurrences(x, tests = "zero", gazetteers = list(zero = data.frame(lon = 1, lat = 1))),
               "no reference layer")
  expect_error(flag_occurrences(x, tests = "capital", gazetteers = list(capital = data.frame(a = 1))),
               "longitude and latitude")
  expect_error(flag_occurrences(x, tests = "sea", gazetteers = list(sea = data.frame(lon = 1, lat = 1))),
               "sf or sfc")
  expect_error(flag_occurrences(x, tests = "sea", gazetteers = list(sea = as_sfc(list(square(0, 0, 1)), 3035))),
               "EPSG:4326")
  # a projected layer whose CRS has no EPSG code
  metres <- structure(list(square(0, 4e6, 2e6)), class = c("sfc_POLYGON", "sfc"), crs = list(epsg = NA_integer_))
  expect_error(flag_occurrences(x, tests = "sea", gazetteers = list(sea = metres)), "outside \\[-180, 180\\]")
  expect_error(flag_occurrences(x, tests = "sea", gazetteers = list(sea = as_sfc(list(square(0, 80, 20))))),
               "outside \\[-180, 180\\]")
  expect_error(flag_occurrences(x, tests = "country_mismatch", columns = occ_columns(country = "decimalLongitude"),
                                gazetteers = list(country_mismatch = as_sfc(list(square(0, 0, 1))))),
               "code column")
})

test_that("streamed output refuses a different custom gazetteer", {
  src <- tempfile("src"); dir.create(src)
  vectra::write_vtr(data.frame(decimalLongitude = c(10, 20), decimalLatitude = c(50, 50)), file.path(src, "a.vtr"))
  out <- tempfile("out")
  f <- flag_occurrences(src, tests = "capital", out = out, verbose = FALSE,
                        gazetteers = list(capital = data.frame(lon = 10, lat = 50)))
  expect_match(f$reference, "custom: capital")
  expect_error(flag_occurrences(src, tests = "capital", out = out, verbose = FALSE,
                                gazetteers = list(capital = data.frame(lon = 20, lat = 50))),
               "different configuration \\(reference")
})

test_that("custom gazetteers give CoordinateCleaner's flags with the same ref", {
  skip_if_not_installed("CoordinateCleaner")
  skip_if_not_installed("geosphere")
  skip_if_not_installed("sf")
  cc <- function(fn, x, ...) !suppressWarnings(suppressMessages(fn(x, value = "flagged", verbose = FALSE, ...)))
  set.seed(11)
  ref <- data.frame(lon = runif(30, -20, 40), lat = runif(30, 30, 60))
  i <- sample(30, 1500, TRUE)
  p <- geosphere::destPoint(as.matrix(ref[i, ]), runif(1500, 0, 360), runif(1500, 0, 2000))
  x <- data.frame(species = "a", decimalLongitude = p[, 1], decimalLatitude = p[, 2])
  ours <- flag_occurrences(x, tests = "institution", gazetteers = list(institution = ref),
                           buffers = list(institution = 1000))$flag_institution
  theirs <- cc(CoordinateCleaner::cc_inst, x, buffer = 1000,
               ref = data.frame(decimalLongitude = ref$lon, decimalLatitude = ref$lat))
  expect_true(all(ours[theirs]))
  extra <- which(ours & !theirs)
  d <- apply(geosphere::distm(cbind(x$decimalLongitude[extra], x$decimalLatitude[extra]), as.matrix(ref)), 1, min)
  expect_true(all(d >= 1000 * cos(pi / 40) * (1 - 1e-6)))

  land <- sf::st_sf(geometry = sf::st_sfc(sf::st_polygon(list(rbind(c(0, 0), c(20, 0), c(20, 10), c(0, 0)))),
                                          crs = 4326))
  y <- data.frame(species = "a", decimalLongitude = runif(800, -5, 25), decimalLatitude = runif(800, -5, 15))
  expect_identical(flag_occurrences(y, tests = "sea", gazetteers = list(sea = land))$flag_sea,
                   cc(CoordinateCleaner::cc_sea, y, ref = land))
})

test_that("the institution test uses CoordinateCleaner's points, the overrides and the confirmed points", {
  inst <- reference_points("institution")
  expect_setequal(unique(inst$status), c("cc", "override", "confirmed", "unconfirmed"))
  ov <- inst[inst$status == "override", ]
  expect_true(all(is.finite(ov$cc_lon) & is.finite(ov$cc_lat) & !is.na(ov$evidence)))
  expect_true(all(is.na(inst$cc_lon[inst$status != "override"])))
  expect_true(all(!is.na(inst$evidence[inst$status == "confirmed"])))
  used <- inst[inst$status != "unconfirmed", ]
  far <- inst[inst$status == "unconfirmed", ]
  d <- vapply(seq_len(min(200, nrow(far))), function(i)
    min(abs(used$lon - far$lon[i]) + abs(used$lat - far$lat[i])), numeric(1))
  u <- far[which(d > 0.05)[1:2], ]
  x <- data.frame(decimalLongitude = c(u$lon, used$lon[1:2]), decimalLatitude = c(u$lat, used$lat[1:2]))
  expect_identical(flag_occurrences(x, tests = "institution")$flag_institution, c(FALSE, FALSE, TRUE, TRUE))
})

test_that("CoordinateCleaner's institution points ship at its coordinates unless overridden", {
  skip_if_not_installed("CoordinateCleaner")
  e <- new.env()
  utils::data("institutions", package = "CoordinateCleaner", envir = e)
  cc <- as.data.frame(e$institutions)
  cc$key <- paste0("cc:", seq_len(nrow(cc)))
  cc <- cc[is.finite(cc$decimalLongitude) & is.finite(cc$decimalLatitude), ]
  inst <- reference_points("institution")
  ours <- inst[inst$status %in% c("cc", "override"), ]
  expect_setequal(ours$key, cc$key)
  m <- match(ours$key, cc$key)
  lon <- ifelse(ours$status == "override", ours$cc_lon, ours$lon)
  lat <- ifelse(ours$status == "override", ours$cc_lat, ours$lat)
  expect_equal(lon, cc$decimalLongitude[m])
  expect_equal(lat, cc$decimalLatitude[m])
})

test_that("no shipped institution lies at coordinates the zero test flags", {
  inst <- reference_points("institution")
  f <- flag_occurrences(data.frame(decimalLongitude = inst$lon, decimalLatitude = inst$lat), tests = "zero")
  expect_false(any(f$flag_zero))
})

test_that("a record in the overlap of two range polygons of its species is inside the range", {
  skip_if_not_installed("sf")
  sq <- function(x0, x1) sf::st_polygon(list(rbind(c(x0, 40), c(x1, 40), c(x1, 50), c(x0, 50), c(x0, 40))))
  rg <- sf::st_sf(species = c("a", "a", "b"), geometry = sf::st_sfc(sq(0, 10), sq(5, 15), sq(0, 10), crs = 4326))
  x <- data.frame(species = c("a", "a", "a", "a", "b", "b"), decimalLongitude = c(2, 7, 12, 20, 7, 12),
                  decimalLatitude = 45)
  f <- flag_occurrences(x, tests = "range", gazetteers = list(range = rg))
  expect_identical(f$flag_range, c(FALSE, FALSE, FALSE, TRUE, FALSE, TRUE))
  # overlapping land polygons given for the sea test
  land <- sf::st_sfc(sq(0, 9.5), sq(5, 15), crs = 4326)
  y <- data.frame(decimalLongitude = c(2, 7, 9.4, 9.8, 12, 16), decimalLatitude = 45)
  expect_identical(flag_occurrences(y, tests = "sea", gazetteers = list(sea = land))$flag_sea,
                   c(FALSE, FALSE, FALSE, FALSE, FALSE, TRUE))
})

test_that("a buffer around a polygon edge reaches across the antimeridian", {
  # land from 179.95 W to 179 W; at 0.5 N its western edge is 4.5 km east of 179.99 E
  land <- as_sfc(list(structure(list(rbind(c(-179.95, 0), c(-179, 0), c(-179, 1), c(-179.95, 1), c(-179.95, 0))),
                                class = c("XY", "POLYGON", "sfg"))))
  idx <- cpp_polygon_index(c(-179.95, -179, -179, -179.95), c(0, 0, 1, 1), c(0L, 4L), 1L, 0.5)
  lon <- c(179.99, -179.99, 179.99, 179.5, 179.99)
  lat <- c(0.5, 0.5, 0.5, 0.5, 3)
  expect_identical(cpp_polygon_near(idx, lon, lat, 20000), c(TRUE, TRUE, TRUE, FALSE, FALSE))
  expect_identical(cpp_polygon_near(idx, c(179.99, -179.99), c(0.5, 0.5), 3000), c(FALSE, FALSE))
  east <- cpp_polygon_index(c(179, 179.95, 179.95, 179), c(0, 0, 1, 1), c(0L, 4L), 1L, 0.5)
  expect_identical(cpp_polygon_near(east, c(-179.99, 179.99, -179.5), c(0.5, 0.5, 0.5), 20000), c(TRUE, TRUE, FALSE))

  x <- data.frame(genus = "Quercus", kingdom = "Plantae", species = "a",
                  decimalLongitude = c(179.99, -179.99, 179.5), decimalLatitude = 0.5)
  f <- flag_occurrences(x, tests = c("sea", "sea_nonmarine"), gazetteers = list(sea = land),
                        buffers = list(sea_nonmarine = 20000))
  expect_identical(f$flag_sea, c(TRUE, TRUE, TRUE))
  expect_identical(f$flag_sea_nonmarine, c(FALSE, FALSE, TRUE))
  rg <- structure(data.frame(species = "a"), class = c("sf", "data.frame"), sf_column = "geometry")
  rg$geometry <- land
  f <- flag_occurrences(x, tests = "range", gazetteers = list(range = rg), buffers = list(range = 20000))
  expect_identical(f$flag_range, c(FALSE, FALSE, TRUE))
})
