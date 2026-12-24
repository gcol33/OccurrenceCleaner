make_table <- function(n, seed) {
  set.seed(seed)
  data.frame(gbifid = as.character(seq_len(n) + seed * 1e6), species = sample(c("a", "b", "c"), n, TRUE),
             kingdom = sample(c("Animalia", "Plantae"), n, TRUE), year = sample(1900:2020, n, TRUE),
             decimallongitude = c(runif(n - 5, -180, 180), 0, 12.58, 2.35, NA, 16.37),
             decimallatitude = c(runif(n - 5, -90, 90), 0, 55.67, 48.85, 1, 48.21), stringsAsFactors = FALSE)
}

test_that("streamed flags equal in-memory flags, resume skips done units, tally matches", {
  skip_if_not_installed("vectra")
  src <- tempfile("src"); dir.create(src)
  d1 <- make_table(300, 1); d2 <- make_table(250, 2)
  vectra::write_vtr(d1, file.path(src, "a.vtr"))
  vectra::write_vtr(d2, file.path(src, "b.vtr"))
  out <- tempfile("out")
  tests <- c("invalid", "zero", "gbif_headquarters", "capital", "sea", "duplicate")
  res <- flag_occurrences(src, tests = tests, out = out, keep = c("kingdom", "year"), part_rows = 100, verbose = FALSE)
  expect_s3_class(res, "occ_flagged")
  expect_identical(res$n, 550)
  # each unit arrives as one vectra batch, so one part per unit
  expect_length(res$parts, 2L)
  expect_identical(res$tests, tests)
  expect_true(file.exists(file.path(out, "flags_meta.rds")))
  expect_output(print(res), "550 records in 2 part")

  got <- vectra::collect(flagged_table(out))
  want <- flag_occurrences(rbind(d1, d2), tests = tests)
  expect_identical(names(got), c("gbifid", "kingdom", "year", "flags"))
  expect_identical(got$gbifid, want$gbifid)
  expect_identical(got$flags, want$flags)

  # resume: a second run touches nothing and reports the same counts
  res2 <- flag_occurrences(src, tests = tests, out = out, keep = c("kingdom", "year"), part_rows = 100, verbose = FALSE)
  expect_identical(res2$n, 550)
  expect_identical(res2$parts, res$parts)
  expect_message(flag_occurrences(src, tests = tests, out = out, keep = c("kingdom", "year"), part_rows = 100), "skipped")
  # different tests into the same directory is refused
  expect_error(flag_occurrences(src, tests = "invalid", out = out, keep = c("kingdom", "year"), verbose = FALSE),
               "different configuration \\(tests\\)")

  # tally on disk equals tally in memory
  rules <- list(strict = c("zero", "gbif_headquarters", "capital", "sea"))
  t_disk <- tally_flags(out, by = "kingdom", rules = rules, bins = list(year = c(1950, 2000)))
  t_mem <- tally_flags(want, by = "kingdom", rules = rules, bins = list(year = c(1950, 2000)))
  expect_equal(t_disk, t_mem, ignore_attr = TRUE)
  expect_error(tally_flags(out, by = "species"), "not kept")

  # a vectra node as input, and a single file as input
  res3 <- flag_occurrences(vectra::tbl(file.path(src, "a.vtr")), tests = "zero", out = tempfile(), verbose = FALSE)
  expect_identical(res3$n, 300)
  expect_identical(res3$units, "stream")
  res4 <- flag_occurrences(file.path(src, "b.vtr"), tests = "zero", out = tempfile(), verbose = FALSE)
  expect_identical(res4$units, "b")
  expect_error(flag_occurrences(vectra::tbl(file.path(src, "a.vtr")), tests = c("zero", "outlier"),
                                out = tempfile(), verbose = FALSE), "pass the file or directory path")
  expect_error(flag_occurrences(file.path(src, "b.vtr"), tests = "duplicate", duplicate_by = "nope",
                                out = tempfile(), verbose = FALSE), "duplicate_by")
  expect_error(flag_occurrences(src, tests = "zero"), "`out`")
  expect_error(flag_occurrences(src, tests = "zero", out = tempfile(), keep = "nope", verbose = FALSE), "keep")
  expect_error(flag_occurrences(tempfile(), tests = "zero", out = tempfile()), "not found")
})

test_that("worker processes write the same parts and markers as one process", {
  skip_if_not_installed("vectra")
  skip_on_cran()
  skip_if_not(file.exists(file.path(find.package("OccurrenceCleaner"), "Meta", "package.rds")),
              "workers load the installed package")
  src <- tempfile("wsrc"); dir.create(src)
  for (i in 1:5) {
    d <- make_table(400, i)
    d$species[1:40] <- make_table(400, 1)$species[1:40]
    d[1:40, c("decimallongitude", "decimallatitude")] <- make_table(400, 1)[1:40, c("decimallongitude", "decimallatitude")]
    d$countrycode <- sample(c("AT", "FR", "BR", ""), 400, TRUE)
    vectra::write_vtr(d, file.path(src, sprintf("p%d.vtr", i)), batch_size = 150)
  }
  tests <- c("invalid", "zero", "capital", "institution", "sea", "urban", "country_mismatch", "duplicate",
             "outlier")
  run <- function(out, workers) flag_occurrences(src, tests = tests, out = out, keep = c("kingdom", "year"),
                                                 part_rows = 200, verbose = FALSE, workers = workers)
  one <- run(tempfile("w1"), 1)
  two <- run(tempfile("w2"), 2)
  files <- function(o) sort(list.files(o$out, "^part-|[.]done$"))
  expect_identical(files(two), files(one))
  md5 <- function(o) unname(tools::md5sum(file.path(o$out, files(o))))
  expect_identical(md5(two), md5(one))
  drop <- c("out", "finished")
  expect_identical(unclass(two)[setdiff(names(two), drop)], unclass(one)[setdiff(names(one), drop)])
  expect_true(any(has_flag(vectra::collect(flagged_table(one))$flags, "duplicate")))

  # a resumed run hands only the files without a marker to the workers
  unlink(file.path(two$out, c("p2.done", "p4.done")))
  three <- run(two$out, 2)
  expect_identical(md5(three), md5(one))
  expect_error(flag_occurrences(src, tests = "zero", out = tempfile(), workers = 0), "at least 1")
})

test_that("duplicates are found across chunks and files, as in the whole table", {
  skip_if_not_installed("vectra")
  set.seed(3)
  x <- data.frame(gbifid = as.character(1:400), species = sample(c("a", "b"), 400, TRUE),
                  decimallongitude = sample(1:20, 400, TRUE) + 0.5, decimallatitude = sample(1:5, 400, TRUE) + 0.5,
                  eventdate = sample(c("2001", "2002"), 400, TRUE), stringsAsFactors = FALSE)
  src <- tempfile("dsrc"); dir.create(src)
  vectra::write_vtr(x[1:200, ], file.path(src, "p1.vtr"), batch_size = 37)
  vectra::write_vtr(x[201:400, ], file.path(src, "p2.vtr"), batch_size = 37)
  chunks <- vectra::collect_chunked(vectra::tbl(file.path(src, "p1.vtr")), function(acc, ch) acc + 1L, .init = 0L)
  expect_gt(chunks, 1L)
  for (args in list(list(), list(duplicate_by = "eventdate"), list(duplicate_cell = 2))) {
    whole <- do.call(flag_occurrences, c(list(x, tests = c("invalid", "duplicate")), args))
    # copies of a record from another chunk of the same file, and from the other file
    expect_gt(sum(whole$flag_duplicate[38:200]), 0)
    expect_gt(sum(whole$flag_duplicate[201:400]), 0)
    o <- do.call(flag_occurrences, c(list(src, tests = c("invalid", "duplicate"), out = tempfile(),
                                          verbose = FALSE), args))
    got <- vectra::collect(flagged_table(o))
    expect_identical(got$gbifid, x$gbifid)
    expect_identical(got$flags, whole$flags)
  }
  expect_message(flag_occurrences(src, tests = "duplicate", out = tempfile()), "duplicate: [0-9]+ bucket")
})

test_that("repair_duplicates replaces chunk-local duplicate bits with whole-input ones", {
  skip_if_not_installed("vectra")
  set.seed(5)
  x <- data.frame(gbifid = as.character(1:300), species = sample(c("a", "b"), 300, TRUE),
                  decimallongitude = sample(1:15, 300, TRUE) + 0.5, decimallatitude = sample(1:4, 300, TRUE) + 0.5,
                  stringsAsFactors = FALSE)
  src <- tempfile("rsrc"); dir.create(src)
  vectra::write_vtr(x[1:150, ], file.path(src, "p1.vtr"), batch_size = 40)
  vectra::write_vtr(x[151:300, ], file.path(src, "p2.vtr"), batch_size = 40)
  tests <- c("invalid", "zero", "duplicate")
  out <- tempfile("rout")
  o <- flag_occurrences(src, tests = tests, out = out, part_rows = 60, verbose = FALSE)
  whole <- flag_occurrences(x, tests = tests)
  # the bits a chunk-local test leaves: duplicates only within each chunk of 40
  local <- unlist(lapply(split(x, (seq_len(300) - 1) %/% 40), function(d)
    duplicated(d[, c("decimallongitude", "decimallatitude", "species")])))
  expect_false(identical(local, whole$flag_duplicate))
  for (p in file.path(out, o$parts)) {
    d <- as.data.frame(vectra::collect(vectra::tbl(p)))
    i <- match(d$gbifid, x$gbifid)
    d$flags <- bitwOr(bitwAnd(d$flags, bitwNot(flag_mask("duplicate"))),
                      ifelse(local[i], flag_mask("duplicate"), 0L))
    vectra::write_vtr(d, p, col_types = c(flags = "int32"))
  }
  r <- repair_duplicates(out, src, verbose = FALSE)
  got <- vectra::collect(flagged_table(r))
  expect_identical(got$flags, whole$flags)
  expect_false(dir.exists(file.path(out, ".repair")))
  expect_false(is.null(r$duplicate_repair))
  # a second repair changes nothing
  r <- repair_duplicates(out, src, verbose = FALSE)
  expect_identical(vectra::collect(flagged_table(r))$flags, whole$flags)
})

test_that("an output directory refuses a rerun with other settings or changed input", {
  skip_if_not_installed("vectra")
  src <- tempfile("csrc"); dir.create(src)
  vectra::write_vtr(make_table(100, 1), file.path(src, "a.vtr"))
  vectra::write_vtr(make_table(100, 2), file.path(src, "b.vtr"))
  out <- tempfile("cout")
  run <- function(...) flag_occurrences(src, tests = c("zero", "capital"), out = out, keep = "kingdom",
                                        verbose = FALSE, ...)
  run()
  expect_true(file.exists(file.path(out, "flags_config.rds")))
  expect_error(flag_occurrences(src, tests = c("zero", "capital"), out = out, keep = "year", verbose = FALSE),
               "different configuration \\(keep\\)")
  expect_error(run(buffers = list(capital = 5000)), "different configuration \\(buffers\\)")
  expect_error(run(columns = occ_columns(id = "kingdom")), "different configuration \\(columns\\)")
  Sys.setFileTime(file.path(src, "b.vtr"), Sys.time() + 60)
  expect_error(run(), "input file\\(s\\) changed: b")
  vectra::write_vtr(make_table(10, 3), file.path(src, "c.vtr"))
  expect_error(run(), "input files")
  # resume = FALSE starts the directory over with the new input
  expect_identical(run(resume = FALSE)$n, 210)
  expect_identical(run()$n, 210)

  # the record is written before the first output, so an interrupted first run is checked too
  out2 <- tempfile("cout2")
  with_mocked_bindings(
    expect_error(flag_occurrences(src, tests = "zero", out = out2, verbose = FALSE), "interrupted"),
    flush_part = function(...) stop("interrupted"))
  expect_true(file.exists(file.path(out2, "flags_config.rds")))
  expect_error(flag_occurrences(src, tests = "capital", out = out2, verbose = FALSE), "different configuration")
  expect_identical(flag_occurrences(src, tests = "zero", out = out2, verbose = FALSE)$n, 210)
})

test_that("a slice of the GBIF snapshot streams through tbl_parquet", {
  skip_if_not_installed("vectra")
  snap <- Sys.getenv("OCC_GBIF_SNAPSHOT", "E:/research/raw/occurrences/gbif_snapshot/2026-10-01/occurrence.parquet")
  skip_if_not(dir.exists(snap), "GBIF snapshot not available")
  parts <- head(sort(list.files(snap, full.names = TRUE)), 3)
  out <- tempfile("gbif")
  res <- flag_occurrences(parts, tests = c(cc_default, "country_mismatch", "issue_rounded", "basis_fossil"), out = out,
                          keep = c("kingdom", "year", "coordinateuncertaintyinmeters"), verbose = FALSE)
  expect_gt(res$n, 0)
  got <- vectra::collect(flagged_table(res))
  expect_identical(nrow(got), as.integer(res$n))
  expect_true("gbifid" %in% names(got))
  # in-memory flags on the first part agree
  d <- vectra::collect(vectra::tbl_parquet(parts[1]))
  want <- flag_occurrences(d, tests = res$tests)
  expect_identical(got$flags[seq_len(nrow(d))], want$flags)
  t <- tally_flags(res, by = "kingdom", bins = list(coordinateuncertaintyinmeters = c(10, 100, 1000)),
                   rules = list(cc = c("zero", "equal", "capital", "centroid", "institution", "gbif_headquarters", "sea")))
  expect_identical(sum(t$n), as.integer(res$n))
})

test_that("input files of the same name, or with a shared name prefix, keep their own parts", {
  skip_if_not_installed("vectra")
  d1 <- make_table(40, 1); d2 <- make_table(30, 2); d3 <- make_table(20, 3)
  # the same file name in two directories
  src <- tempfile("src"); dir.create(file.path(src, "a"), recursive = TRUE); dir.create(file.path(src, "b"))
  vectra::write_vtr(d1, file.path(src, "a", "part.vtr"))
  vectra::write_vtr(d2, file.path(src, "b", "part.vtr"))
  res <- flag_occurrences(src, tests = c("invalid", "zero"), out = tempfile("out"), verbose = FALSE)
  expect_identical(res$units, c("a-part", "b-part"))
  expect_identical(res$parts, c("part-a-part-0001.vtr", "part-b-part-0001.vtr"))
  expect_identical(res$n, 70)
  got <- vectra::collect(flagged_table(res))
  want <- flag_occurrences(rbind(d1, d2), tests = c("invalid", "zero"))
  expect_identical(got$gbifid, want$gbifid)
  expect_identical(got$flags, want$flags)
  # names that differ only in case
  src <- tempfile("src"); dir.create(file.path(src, "a"), recursive = TRUE); dir.create(file.path(src, "b"))
  vectra::write_vtr(d1, file.path(src, "a", "Part.vtr"))
  vectra::write_vtr(d2, file.path(src, "b", "part.vtr"))
  res <- flag_occurrences(src, tests = c("invalid", "zero"), out = tempfile("out"), verbose = FALSE)
  expect_identical(res$units, c("a-Part", "b-part"))
  expect_identical(vectra::collect(flagged_table(res))$gbifid, c(d1$gbifid, d2$gbifid))
  src <- tempfile("src"); dir.create(src)
  vectra::write_vtr(d1, file.path(src, "x-2.vtr"))
  vectra::write_vtr(d2, file.path(src, "x.vtr"))
  vectra::write_vtr(d3, file.path(src, "x-2-0001.vtr"))
  out <- tempfile("out")
  res <- flag_occurrences(src, tests = c("invalid", "zero"), out = out, verbose = FALSE)
  expect_true(all(file.exists(file.path(out, res$parts))))
  got <- vectra::collect(flagged_table(res))
  want <- flag_occurrences(rbind(d3, d1, d2), tests = c("invalid", "zero"))
  expect_identical(got$gbifid, want$gbifid)
  expect_identical(got$flags, want$flags)
})

test_that("files that share a name are named by their path below their common directory", {
  src <- tempfile("src")
  named <- function(files) {
    files <- file.path(src, files)
    for (d in unique(dirname(files))) dir.create(d, showWarnings = FALSE, recursive = TRUE)
    unit_names(files)
  }
  # the partitions of a hive-partitioned table, below the directory they share
  expect_identical(named(c("t/year=2020/month=1/part-0.parquet", "t/year=2020/month=2/part-0.parquet",
                           "t/year=2021/month=1/part-0.parquet", "t/year=2021/month=1/part-1.parquet")),
                   c("year=2020-month=1-part-0", "year=2020-month=2-part-0", "year=2021-month=1-part-0", "part-1"))
  # a file next to the directory of its namesake, and names that differ in case
  expect_identical(named(c("x.vtr", "a/X.csv", "y.vtr")), c("x", "a-X", "y"))
  # one directory, or paths that read the same once joined
  expect_identical(named(c("a/x.csv", "a/x.vtr", "a/x-1.vtr")), c("x", "x-2", "x-1"))
  expect_identical(named(c("a/b-c/x.vtr", "a-b/c/x.vtr", "a-b-c-x.vtr")), c("a-b-c-x", "a-b-c-x-1", "a-b-c-x-2"))
  # a path too long for a file name
  expect_identical(named(file.path(c(strrep("d", 151), "a"), "x.vtr")), c("x", "a-x"))
  skip_on_os(c("mac", "linux", "solaris"))
  expect_identical(unit_names(c("Y:/a/x.vtr", "Z:/b/x.vtr")), c("x", "x-1"))
})

test_that("an output directory with numbered units keeps its names", {
  skip_if_not_installed("vectra")
  src <- tempfile("src"); dir.create(file.path(src, "a"), recursive = TRUE); dir.create(file.path(src, "b"))
  vectra::write_vtr(make_table(40, 1), file.path(src, "a", "Part.vtr"))
  vectra::write_vtr(make_table(30, 2), file.path(src, "b", "part.vtr"))
  out <- tempfile("out")
  run <- function() flag_occurrences(src, tests = c("zero", "duplicate"), out = out, verbose = FALSE)
  res <- run()
  flags <- vectra::collect(flagged_table(res))
  # the units under the names `new`, in the files and in the records
  rename_units <- function(new) {
    cfg <- readRDS(file.path(out, "flags_config.rds"))
    m <- readRDS(file.path(out, "flags_meta.rds"))
    old <- m$units
    m$parts <- character()
    for (i in which(old != new)) {
      done <- readRDS(file.path(out, paste0(old[i], ".done")))
      parts <- sub(paste0("part-", old[i], "-"), paste0("part-", new[i], "-"), done$parts, fixed = TRUE)
      file.rename(file.path(out, done$parts), file.path(out, parts))
      done$parts <- parts
      unlink(file.path(out, paste0(old[i], ".done")))
      saveRDS(done, file.path(out, paste0(new[i], ".done")))
    }
    for (u in new) m$parts <- c(m$parts, readRDS(file.path(out, paste0(u, ".done")))$parts)
    cfg$inputs$unit <- m$units <- new
    saveRDS(cfg, file.path(out, "flags_config.rds"))
    saveRDS(m, file.path(out, "flags_meta.rds"))
  }
  expect_identical(res$units, c("a-Part", "b-part"))
  for (second in c("part-1", "part-7", if (!ignores_case(out)) "part")) {
    rename_units(c("Part", second))
    again <- run()
    expect_identical(again$units, c("Part", second))
    expect_identical(vectra::collect(flagged_table(again)), flags)
    fixed <- repair_duplicates(out, src, verbose = FALSE)
    expect_identical(fixed$units, c("Part", second))
    expect_identical(vectra::collect(flagged_table(fixed)), flags)
  }
  # an interrupted run finishes under the recorded names
  unlink(file.path(out, c(paste0(second, ".done"), "flags_meta.rds")))
  again <- run()
  expect_identical(again$units, c("Part", second))
  expect_identical(vectra::collect(flagged_table(again)), flags)
  # names that are not a numbering of the files
  rename_units(c("Part", "other"))
  expect_error(run(), "input files")
  expect_error(repair_duplicates(out, src, verbose = FALSE), "not the units")

  dir <- tempfile("names"); dir.create(dir)
  named <- function(files, recorded, ignore = FALSE) {
    files <- file.path(src, files)
    with_mocked_bindings(
      vapply(recorded_names(Map(function(f, n) list(name = n, path = f), files, unit_names(files), USE.NAMES = FALSE),
                            recorded, dir), `[[`, "", "name"),
      ignores_case = function(dir) ignore)
  }
  # names in different case are one file where case is ignored
  own <- c("a-Part", "b-part")
  expect_identical(named(c("a/Part.vtr", "b/part.vtr"), c("Part", "part")), c("Part", "part"))
  expect_identical(named(c("a/Part.vtr", "b/part.vtr"), c("Part", "part"), TRUE), own)
  expect_identical(named(c("a/Part.vtr", "b/part.vtr"), own), own)
  expect_identical(named(c("a/x.vtr", "b/x.vtr"), c("x", "x")), c("a-x", "b-x"))
  # a number belongs to files that share a name
  expect_identical(named("x.vtr", "x-1"), "x")
  expect_identical(named(c("x.vtr", "y.vtr"), "x"), c("x", "y"))
  expect_length(list.files(dir), 0L)
})

test_that("a keep column that is also the id column is written once", {
  skip_if_not_installed("vectra")
  src <- tempfile(fileext = ".vtr")
  vectra::write_vtr(make_table(30, 1), src)
  res <- flag_occurrences(src, tests = "zero", out = tempfile("out"), keep = c("gbifid", "kingdom"),
                          columns = occ_columns(id = "gbifid"), verbose = FALSE)
  expect_identical(names(vectra::collect(flagged_table(res))), c("gbifid", "kingdom", "flags"))
})

test_that("delimited text is read by its extension, with and without gzip", {
  skip_if_not_installed("vectra")
  x <- data.frame(gbifID = 1:3, decimalLongitude = c(0, 12.58, 16.37), decimalLatitude = c(0, 55.67, 48.21))
  dir <- tempfile("txt"); dir.create(dir)
  write_text <- function(name, sep) {
    path <- file.path(dir, name)
    con <- if (grepl("[.]gz$", name)) gzfile(path, "w") else file(path, "w")
    utils::write.table(x, con, sep = sep, row.names = FALSE, quote = FALSE)
    close(con)
    path
  }
  files <- c(write_text("a.txt", "\t"), write_text("b.txt.gz", "\t"), write_text("c.tsv", "\t"),
             write_text("d.tsv.gz", "\t"), write_text("E.TSV", "\t"), write_text("f.csv", ","),
             write_text("g.csv.gz", ","))
  for (f in files) expect_identical(table_names(open_table(f)), names(x), info = basename(f))
  expect_identical(text_delim("x.TXT.gz"), "\t")
  expect_identical(text_delim("x.csv"), ",")
  res <- flag_occurrences(files[2], tests = "zero", out = tempfile("out"), verbose = FALSE)
  expect_identical(has_flag(vectra::collect(flagged_table(res))$flags, "zero"), c(TRUE, FALSE, FALSE))
  upper <- file.path(dir, "h.TXT.GZ")
  file.copy(files[2], upper)
  expect_error(open_table(upper), "lower-case .gz")
})

test_that("row counts are written in full", {
  skip_if_not_installed("vectra")
  src <- tempfile(fileext = ".vtr")
  vectra::write_vtr(data.frame(gbifid = as.character(1:100000), decimallongitude = 1, decimallatitude = 1), src)
  out <- tempfile("out")
  expect_message(res <- flag_occurrences(src, tests = "zero", out = out), "100,000 rows in")
  expect_output(print(res), "100,000 records")
  expect_message(flag_occurrences(src, tests = "zero", out = out), "done \\(100,000 rows\\)")
})
