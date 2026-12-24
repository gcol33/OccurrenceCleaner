# Streamed flagging of on-disk tables through vectra.

# Turn the input into a list of units, each with a function returning a
# vectra node and a name for its output. A file can be opened again for every
# pass; a vectra_node given by the user runs once (`reopen` FALSE).
stream_units <- function(x) {
  if (inherits(x, "vectra_node")) {
    return(list(list(name = "stream", open = function() x, reopen = FALSE)))
  }
  if (!is.character(x) || length(x) < 1L) stop("`x` must be a data frame, a vectra_node or a path")
  files <- unlist(lapply(x, function(p) {
    if (!file.exists(p)) stop("path not found: ", p)
    if (!dir.exists(p)) return(p)
    fs <- list.files(p, full.names = TRUE, recursive = TRUE)
    fs <- fs[!grepl("^[._]", basename(fs)) & !dir.exists(fs)]
    sort(fs)
  }))
  if (!length(files)) stop("no files found under ", paste(x, collapse = ", "))
  Map(path_unit, files, unit_names(files), USE.NAMES = FALSE)
}

# A unit is named after its file. Files that share a name are named by their
# path below the deepest directory that holds them all, so the files of a
# partitioned table carry their partition (year=2020-part-0). Names still
# equal after that (one directory, different extensions) get a number, in
# input order, so each unit has its own parts and marker. Names that differ
# only in case count as the same name: their parts would be one file on a file
# system that ignores case. A path of more than 150 bytes is left out of the
# name, since file systems limit the length of a file name to 255.
unit_names <- function(files) {
  name <- tools::file_path_sans_ext(basename(files))
  shared <- tolower(name) %in% tolower(name)[duplicated(tolower(name))]
  if (any(shared)) {
    long <- paste0(dir_prefix(files[shared]), name[shared])
    name[shared] <- ifelse(nchar(long, "bytes") > 150, name[shared], long)
  }
  numbered <- make.unique(tolower(name), sep = "-")
  paste0(name, substring(numbered, nchar(name) + 1L))
}

# The directories of each file below the deepest directory common to all
# `files`, each followed by a hyphen. Empty where the files have no directory
# in common (different drives).
dir_prefix <- function(files) {
  dirs <- strsplit(normalizePath(dirname(files), "/", mustWork = FALSE), "/", fixed = TRUE)
  heads <- do.call(rbind, lapply(dirs, utils::head, min(lengths(dirs))))
  common <- sum(cumprod(apply(heads, 2, function(d) all(d == d[1]))))
  if (common == 0) return(rep("", length(files)))
  vapply(dirs, function(d) paste(c(d[-seq_len(common)], ""), collapse = "-"), "")
}

# The units under the names recorded in `out`, where the recorded names number
# the same files: each is the base name of its file, with a number only where
# files share that name. Units keep their own names when the
# recorded ones do not fit the files or would share a marker in `out`.
recorded_names <- function(units, recorded, out) {
  if (length(recorded) != length(units) || any(vapply(units, function(u) is.null(u$path), TRUE))) return(units)
  base <- tools::file_path_sans_ext(basename(vapply(units, `[[`, "", "path")))
  shared <- tolower(base) %in% tolower(base)[duplicated(tolower(base))]
  rest <- substring(recorded, nchar(base) + 1L)
  fits <- startsWith(recorded, base) & (rest == "" | shared & grepl("^-[0-9]+$", rest))
  marker <- if (ignores_case(out)) tolower(recorded) else recorded
  if (!all(fits) || anyDuplicated(marker)) return(units)
  Map(function(u, name) { u$name <- name; u }, units, recorded, USE.NAMES = FALSE)
}

# Whether the file system of an existing directory ignores the case of names.
ignores_case <- function(dir) {
  f <- tempfile("case", dir)
  file.create(f)
  on.exit(unlink(f))
  file.exists(file.path(dir, toupper(basename(f))))
}

# The unit of one input file.
path_unit <- function(f, name) {
  force(f)
  list(name = name, path = normalizePath(f), open = function() open_table(f), reopen = TRUE)
}

# The part files of unit `name` in `out`: part-<name>-<number>.vtr. The name is
# compared as text, so a unit whose name starts with another unit's name and
# a hyphen keeps its parts.
unit_parts <- function(out, name) {
  files <- list.files(out, "^part-.*-[0-9]+[.]vtr$")
  file.path(out, files[sub("-[0-9]+[.]vtr$", "", files) == paste0("part-", name)])
}

# Whether the rows of a unit are read from the table metadata rather than
# counted by a scan.
counted_rows <- function(u) isTRUE(u$reopen) && !tolower(tools::file_ext(u$path)) %in% c("csv", "gz", "tsv", "txt")

# Bytes of the unit files; a vectra_node given by the user counts as 0.
unit_bytes <- function(units) vapply(units, function(u) if (is.null(u$path)) 0 else file.size(u$path), 0)

# Column names of an on-disk table, read from its first row.
table_names <- function(node) names(vectra::collect(vectra::slice_head(node, n = 1)))

# The node reduced to the named columns, so each chunk reads only the columns
# the tests use.
project <- function(node, cols) do.call(vectra::select, c(list(node), lapply(unique(cols), as.name)))

# The delimiter of a delimited text file, from its extension without a
# trailing .gz: a tab for .tsv and .txt, a comma otherwise.
text_delim <- function(f) {
  ext <- tolower(tools::file_ext(sub("[.]gz$", "", f, ignore.case = TRUE)))
  if (ext %in% c("tsv", "txt")) "\t" else ","
}

# A .vtr file, a delimited text file (optionally gzip-compressed) or a
# Parquet file as a vectra node. vectra recognises gzip by a lower-case .gz.
open_table <- function(f) {
  ext <- tolower(tools::file_ext(f))
  if (ext == "vtr") return(vectra::tbl(f))
  if (ext == "gz" && !endsWith(f, ".gz"))
    stop("gzip-compressed input needs a lower-case .gz extension: ", f, call. = FALSE)
  if (ext %in% c("csv", "tsv", "txt", "gz")) return(vectra::tbl_csv(f, delim = text_delim(f)))
  vectra::tbl_parquet(f)
}

flag_stream <- function(x, cfg, out, keep, part_rows, resume, verbose, workers = 1L, checkpoint_secs = 300) {
  if (is.null(out) || !is.character(out) || length(out) != 1L) stop("`out` (an output directory) is required for streamed input")
  dir.create(out, showWarnings = FALSE, recursive = TRUE)
  units <- stream_units(x)
  config <- file.path(out, "flags_config.rds")
  if (!resume) clear_output(out)
  else if (file.exists(config)) units <- recorded_names(units, readRDS(config)$inputs$unit, out)
  # Without `tests`, the tests follow the columns of the first unit; a
  # single-run node is planned on its first chunk instead.
  if (is.null(cfg$tests) && units[[1]]$reopen)
    cfg <- apply_plan(cfg, plan_tests(table_names(units[[1]]$open()), cfg$columns, cfg$has_range))
  if (!is.null(cfg$tests)) check_config(out, config_record(cfg, keep, units))
  if (verbose && length(cfg$tests)) message(plan_message(cfg$plan))
  done_markers <- file.path(out, paste0(vapply(units, `[[`, "", "name"), ".done"))
  gdir <- file.path(out, ".group")
  group <- NULL
  run_group <- any(cfg$tests %in% .group_tests) && !all(file.exists(done_markers))
  rows <- if (run_group || all(vapply(units, counted_rows, TRUE))) vapply(units, unit_rows, 0)
  progress <- new_progress(c(if (run_group) group_steps(cfg), if (is.null(rows)) "record_bytes" else "record"),
                           file = file.path(out, "progress.txt"), steps_file = file.path(out, "progress_steps.csv"),
                           verbose = verbose)
  progress_size(progress, if (is.null(rows)) "record_bytes" else "record",
                if (is.null(rows)) sum(unit_bytes(units)) else sum(rows))
  if (any(cfg$tests %in% .group_tests)) {
    if (!all(vapply(units, `[[`, TRUE, "reopen")))
      stop("the grouped tests (", paste(intersect(cfg$tests, .group_tests), collapse = ", "),
           ") read the input more than once, and a vectra_node runs once; pass the file or directory path instead")
    if (!all(file.exists(done_markers))) {
      avail <- table_names(units[[1]]$open())
      check_stream_columns(avail, keep, cfg$duplicate_by)
      cols0 <- resolve_test_columns(cfg$columns, avail, cfg$tests)
      t0 <- Sys.time()
      group <- group_pass(units, cfg, cols0, dir = gdir, checkpoint_secs = checkpoint_secs, verbose = verbose,
                          rows = rows, progress = progress)
      if (verbose) message("group tests: done [", format(round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1)), " s]")
    }
  }
  progress_start(progress, if (is.null(rows)) "record_bytes" else "record")
  todo <- integer()
  for (ui in seq_along(units)) {
    if (resume && file.exists(done_markers[ui])) {
      info <- readRDS(done_markers[ui])
      progress_credit(progress, if (is.null(rows)) unit_bytes(units[ui]) else info$n)
      if (verbose) message(units[[ui]]$name, ": done (", format_count(info$n), " rows), skipped")
    } else {
      todo <- c(todo, ui)
    }
  }
  # Units count as items of the record step when their rows are not counted.
  tick_unit <- function(ui, info) {
    if (is.null(rows)) progress_tick(progress, unit_bytes(units[ui]))
    if (verbose) message(units[[ui]]$name, ": ", format_count(info$n), " rows in ", length(info$parts), " part(s) [",
                         format(round(info$secs, 1)), " s]")
  }
  if (workers > 1L && length(todo) > 1L && all(vapply(units, `[[`, TRUE, "reopen"))) {
    record_pass_workers(units, todo, cfg, out, keep, part_rows, group, workers, tick_unit, progress, rows)
  } else {
    for (ui in todo) {
      info <- flag_unit(units[[ui]], ui, cfg, out, keep, part_rows, group, verbose,
                        tick = if (!is.null(rows)) function(n) progress_tick(progress, n), units = units)
      cfg <- info$cfg
      tick_unit(ui, info)
    }
  }
  if (is.null(cfg$tests)) cfg <- c(cfg[setdiff(names(cfg), c("tests", "plan"))],
                                   readRDS(file.path(out, "flags_config.rds"))[c("tests", "plan")])
  done <- lapply(done_markers, readRDS)
  total <- sum(vapply(done, `[[`, 0, "n"))
  parts <- unlist(lapply(done, `[[`, "parts"))
  progress_end(progress)
  unlink(gdir, recursive = TRUE)
  meta <- list(out = normalizePath(out), tests = cfg$tests, test_plan = cfg$plan,
               layout_version = cfg$layout_version,
               reference = cfg$reference_label, columns = unclass(cfg$columns), keep = keep,
               buffers = cfg$buffers, duplicate_by = cfg$duplicate_by,
               duplicate_cell = cfg$duplicate_cell,
               n = total, parts = parts, units = vapply(units, `[[`, "", "name"),
               package_version = as.character(utils::packageVersion("OccurrenceCleaner")),
               finished = Sys.time())
  save_atomic(meta, file.path(out, "flags_meta.rds"))
  structure(meta, class = "occ_flagged")
}

# The record pass over unit u, the ui-th unit of the run: its parts, then
# its .done marker. `tick(n)` is called with the rows of each chunk. A
# single-run node fixes the tests on its first chunk and records the
# configuration of `units` then. Returns the rows, the parts, the seconds
# taken and the configuration.
flag_unit <- function(u, ui, cfg, out, keep, part_rows, group, verbose, tick = NULL, units = list(u)) {
  unlink(unit_parts(out, u$name))
  t0 <- Sys.time()
  resolve <- function(avail, cfg) {
    check_stream_columns(avail, keep, cfg$duplicate_by)
    list(cols = resolve_test_columns(cfg$columns, avail, cfg$tests),
         id = resolve_columns(cfg$columns, avail, "id", optional = "id")$id)
  }
  # A reopenable unit is read with only the columns the tests and keep use;
  # a single-run node is resolved on its first chunk.
  if (u$reopen) {
    rc <- resolve(table_names(u$open()), cfg)
    node <- project(u$open(), c(unlist(rc$cols), rc$id, keep))
  } else {
    rc <- list(cols = NULL, id = NULL)
    node <- u$open()
  }
  reader <- hits_reader(group$hits)
  acc <- vectra::collect_chunked(node, function(acc, chunk) {
    if (is.null(acc$cols)) {
      if (is.null(acc$cfg$tests)) {
        acc$cfg <- apply_plan(acc$cfg, plan_tests(names(chunk), acc$cfg$columns, acc$cfg$has_range,
                                                  reopen = FALSE))
        check_config(out, config_record(acc$cfg, keep, units))
        if (verbose) message(plan_message(acc$cfg$plan))
      }
      rc <- resolve(names(chunk), acc$cfg)
      acc$cols <- rc$cols
      acc$id <- rc$id
    }
    r <- flag_chunk(chunk, acc$cfg, acc$cols)
    if (!is.null(group)) r$flags <- bitwOr(r$flags, group_bits(group, chunk, ui, acc$n + 1, acc$cols, reader))
    o <- chunk[, unique(c(acc$id, keep)), drop = FALSE]
    o$flags <- r$flags
    acc$buf[[length(acc$buf) + 1L]] <- o
    acc$n_buf <- acc$n_buf + nrow(o)
    acc$n <- acc$n + nrow(o)
    if (acc$n_buf >= part_rows) acc <- flush_part(acc, out, u$name)
    if (!is.null(tick)) tick(nrow(o))
    acc
  }, .init = list(buf = list(), n_buf = 0, n = 0, k = 0L, parts = character(), cols = rc$cols, id = rc$id,
                  cfg = cfg))
  if (is.null(acc$cfg$tests)) stop("the input has no rows, so no test could be chosen; name them with `tests`")
  if (acc$n_buf > 0 || acc$k == 0L) acc <- flush_part(acc, out, u$name)
  save_atomic(list(n = acc$n, parts = acc$parts), file.path(out, paste0(u$name, ".done")))
  list(n = acc$n, parts = acc$parts, secs = as.numeric(difftime(Sys.time(), t0, units = "secs")),
       cfg = acc$cfg)
}

# The record pass over the units in `todo` on `workers` R processes. Each
# unit is flagged by flag_unit() as in the serial pass, so its parts and
# marker are the same whichever process wrote them. Units are handed out in
# batches of eight per worker, and progress advances between batches.
record_pass_workers <- function(units, todo, cfg, out, keep, part_rows, group, workers, tick_unit,
                                progress, rows) {
  pkg <- find.package("OccurrenceCleaner")
  if (!file.exists(file.path(pkg, "Meta", "package.rds")))
    stop("`workers` above 1 needs OccurrenceCleaner installed: the worker processes load the installed package")
  workers <- min(workers, length(todo))
  # The threads of the run are shared out over the workers.
  ctx <- list(cfg = utils::modifyList(cfg, list(custom = NULL, n_threads = max(1L, cfg$n_threads %/% workers))),
              out = out, keep = keep, part_rows = part_rows, group = group, layers = reference_layers(cfg))
  cl <- parallel::makePSOCKcluster(workers)
  on.exit(parallel::stopCluster(cl), add = TRUE)
  # The workers load the package from the library this session loaded it from,
  # before any function of its namespace reaches them.
  load_pkg <- function(libs) {
    .libPaths(libs)
    loadNamespace("OccurrenceCleaner", lib.loc = libs[1])
    invisible(TRUE)
  }
  environment(load_pkg) <- globalenv()
  parallel::clusterCall(cl, load_pkg, unique(c(dirname(pkg), .libPaths())))
  parallel::clusterCall(cl, worker_setup, ctx)
  batch <- workers * 8L
  for (b in split(todo, ceiling(seq_along(todo) / batch))) {
    res <- parallel::clusterApplyLB(cl, lapply(b, function(ui) list(path = units[[ui]]$path, name = units[[ui]]$name, ui = ui)), worker_unit)
    for (i in seq_along(b)) {
      if (!is.null(rows)) progress_tick(progress, res[[i]]$n)
      tick_unit(b[i], res[[i]])
    }
  }
  invisible()
}

# Run in a worker process: the context of the record pass, with the
# reference layers of the main process in the session cache and the user's
# layers indexed again.
worker_setup <- function(ctx) {
  for (k in names(ctx$layers)) .occ_cache[[k]] <- ctx$layers[[k]]
  ctx$cfg$custom <- prepare_gazetteers(ctx$cfg$gazetteers, ctx$cfg$columns)$index
  ctx$layers <- NULL
  .occ_cache$worker <- ctx
  invisible(TRUE)
}

# Run in a worker process: one input file, the ui-th unit of the run.
worker_unit <- function(task) {
  ctx <- .occ_cache$worker
  info <- flag_unit(path_unit(task$path, task$name), task$ui, ctx$cfg, ctx$out, ctx$keep, ctx$part_rows, ctx$group,
                    verbose = FALSE)
  info$cfg <- NULL
  info
}

check_stream_columns <- function(avail, keep, duplicate_by) {
  missing <- setdiff(c(keep, duplicate_by), avail)
  if (length(missing)) stop("`keep` or `duplicate_by` column(s) not in the input: ",
                            paste(missing, collapse = ", "))
  invisible()
}

# Everything that decides the flags of a run: the settings, the package
# version and the input files in order, each with its size and modification
# time. These detect a replaced, grown or touched file; they are not a hash of
# the file contents.
config_record <- function(cfg, keep, units) {
  inputs <- data.frame(unit = vapply(units, `[[`, "", "name"),
                       path = vapply(units, function(u) u$path %||% NA_character_, ""),
                       stringsAsFactors = FALSE)
  info <- file.info(inputs$path[!is.na(inputs$path)])
  inputs$size <- NA_real_
  inputs$mtime <- NA_real_
  inputs$size[!is.na(inputs$path)] <- info$size
  inputs$mtime[!is.na(inputs$path)] <- as.numeric(info$mtime)
  list(tests = cfg$tests, plan = cfg$plan, columns = unclass(cfg$columns), keep = keep,
       reference = cfg$reference_label, land_scale = cfg$land_scale, buffers = cfg$buffers,
       settings = cfg$settings, duplicate_by = cfg$duplicate_by, duplicate_cell = cfg$duplicate_cell,
       layout_version = cfg$layout_version,
       package_version = as.character(utils::packageVersion("OccurrenceCleaner")),
       inputs = inputs)
}

# The configuration of an output directory is recorded before its first
# output; a later call into the same directory must match it.
check_config <- function(out, rec) {
  p <- file.path(out, "flags_config.rds")
  if (!file.exists(p)) {
    if (length(list.files(out, "^part-|[.]done$|^flags_meta[.]rds$")) || dir.exists(file.path(out, ".group")))
      stop("`out` holds flags without a record of their configuration; use a new directory or resume = FALSE", call. = FALSE)
    save_atomic(rec, p)
    return(invisible())
  }
  old <- readRDS(p)
  fields <- setdiff(names(rec), c("inputs", "plan"))
  differ <- fields[!vapply(fields, function(f) identical(old[[f]], rec[[f]]), TRUE)]
  a <- old$inputs; b <- rec$inputs
  if (!identical(a$unit, b$unit)) {
    differ <- c(differ, "input files")
  } else {
    same <- mapply(identical, a$size, b$size) & mapply(identical, a$mtime, b$mtime)
    changed <- a$unit[!same]
    if (length(changed)) differ <- c(differ, paste0("input file(s) changed: ", paste(changed, collapse = ", ")))
  }
  if (length(differ))
    stop("`out` holds flags from a different configuration (", paste(differ, collapse = "; "),
         "); use a new directory or resume = FALSE", call. = FALSE)
  invisible()
}

# Remove the output of an earlier run from `out`.
clear_output <- function(out) {
  unlink(list.files(out, "^part-.*[.]vtr$|[.]done$|^flags_(meta|config)[.]rds$|^progress([.]txt|_steps[.]csv)$", full.names = TRUE))
  unlink(file.path(out, ".group"), recursive = TRUE)
  invisible()
}

# Recompute the duplicate bit of finished streamed output over the whole
# input: a group stage over the same input files, in the same order, then
# each part rewritten with the bit cleared and set again from that stage.
# Rewriting a part is idempotent, and finished units are marked in
# out/.repair, so an interrupted repair is resumed by calling it again.
repair_duplicates <- function(out, x, checkpoint_secs = 300, verbose = TRUE) {
  m <- read_flagged(out)
  if (!"duplicate" %in% m$tests) stop("the flags in `out` have no duplicate test")
  units <- recorded_names(stream_units(x), m$units, out)
  if (!identical(vapply(units, `[[`, "", "name"), m$units))
    stop("the input files are not the units of `out`, in the same order")
  cfg <- flag_config(tests = "duplicate", columns = structure(m$columns, class = "occ_columns"),
                     duplicate_by = m$duplicate_by, duplicate_cell = m$duplicate_cell)
  rdir <- file.path(out, ".repair")
  dir.create(rdir, showWarnings = FALSE)
  avail <- table_names(units[[1]]$open())
  check_stream_columns(avail, NULL, cfg$duplicate_by)
  cols <- resolve_test_columns(cfg$columns, avail, cfg$tests)
  rows <- vapply(units, unit_rows, 0)
  progress <- new_progress(c(group_steps(cfg), "repair"), file = file.path(rdir, "progress.txt"),
                           steps_file = file.path(rdir, "progress_steps.csv"), verbose = verbose)
  progress_size(progress, "repair", sum(rows))
  g <- group_pass(units, cfg, cols, dir = file.path(rdir, "group"), checkpoint_secs = checkpoint_secs,
                  verbose = verbose, rows = rows, progress = progress)
  progress_start(progress, "repair")
  mask <- flag_mask("duplicate")
  for (ui in seq_along(units)) {
    name <- units[[ui]]$name
    marker <- file.path(rdir, paste0(name, ".fixed"))
    if (file.exists(marker)) {
      progress_credit(progress, rows[ui])
      next
    }
    info <- readRDS(file.path(out, paste0(name, ".done")))
    n_in <- rows[ui]
    if (info$n != n_in) stop("unit ", name, " has ", format_count(n_in), " input rows but ", format_count(info$n), " flagged rows")
    reader <- hits_reader(g$hits)
    first <- 1
    for (p in file.path(out, info$parts)) {
      d <- as.data.frame(vectra::collect(vectra::tbl(p)))
      bits <- hits_lookup(reader, ui, first, nrow(d))
      d$flags <- bitwOr(bitwAnd(d$flags, bitwNot(mask)), bits)
      tmp <- paste0(p, ".tmp")
      vectra::write_vtr(d, tmp, col_types = c(flags = "int32"))
      if (!file.rename(tmp, p)) stop("could not replace ", p)
      first <- first + nrow(d)
      progress_tick(progress, nrow(d))
    }
    save_atomic(TRUE, marker)
    if (verbose) message(name, ": duplicate bit recomputed")
  }
  progress_end(progress)
  m$duplicate_repair <- list(package_version = as.character(utils::packageVersion("OccurrenceCleaner")),
                             finished = Sys.time())
  m$out <- NULL
  save_atomic(unclass(m), file.path(out, "flags_meta.rds"))
  unlink(rdir, recursive = TRUE)
  read_flagged(out)
}

flush_part <- function(acc, out, name) {
  acc$k <- acc$k + 1L
  part <- file.path(out, sprintf("part-%s-%04d.vtr", name, acc$k))
  d <- if (length(acc$buf)) do.call(rbind, acc$buf) else data.frame(flags = integer())
  vectra::write_vtr(d, part, col_types = c(flags = "int32"))
  acc$parts <- c(acc$parts, basename(part))
  acc$buf <- list()
  acc$n_buf <- 0
  acc
}

#' @export
print.occ_flagged <- function(x, ...) {
  cat("<occ_flagged> ", format_count(x$n), " records in ", length(x$parts), " part(s)\n", sep = "")
  cat("  out:       ", x$out, "\n", sep = "")
  cat("  tests:     ", paste(x$tests, collapse = ", "), "\n", sep = "")
  absent <- unavailable_summary(x$test_plan)
  if (!is.null(absent)) cat("  not run:   missing input: ", absent, "; test_plan() lists them\n", sep = "")
  cat("  layout:    v", x$layout_version, "\n", sep = "")
  cat("  reference: ", reference_short(x$reference), "\n", sep = "")
  if (length(x$keep)) cat("  keep:      ", paste(x$keep, collapse = ", "), "\n", sep = "")
  invisible(x)
}

#' Read flag output written by flag_occurrences()
#'
#' @param x An `occ_flagged` object or the output directory it describes.
#' @return The `occ_flagged` metadata (`read_flagged()`), or a `vectra_node`
#'   over all parts (`flagged_table()`), to be used with [vectra](https://gillescolling.com/vectra/) verbs and
#'   `vectra::collect()`.
#' @examples
#' x <- data.frame(gbifID = 1:4, kingdom = c("Plantae", "Plantae", "Animalia", "Animalia"),
#'                 decimalLongitude = c(12.58, 0, 16.37, 2.35),
#'                 decimalLatitude = c(55.67, 0, 48.21, 48.85))
#' input <- file.path(tempdir(), "occurrence.csv")
#' utils::write.csv(x, input, row.names = FALSE)
#' out <- file.path(tempdir(), "flags")
#' flag_occurrences(input, tests = c("zero", "capital"), out = out, keep = "kingdom",
#'                  verbose = FALSE)
#' f <- read_flagged(out)
#' f
#' vectra::collect(flagged_table(f))
#' unlink(c(input, out), recursive = TRUE)
#' @export
read_flagged <- function(x) {
  if (inherits(x, "occ_flagged")) return(x)
  if (!is.character(x) || length(x) != 1L) stop("`x` must be an occ_flagged object or a directory")
  p <- file.path(x, "flags_meta.rds")
  if (!file.exists(p)) stop("no flags_meta.rds in ", x)
  m <- readRDS(p)
  m$out <- normalizePath(x)
  structure(m, class = "occ_flagged")
}

#' @rdname read_flagged
#' @export
flagged_table <- function(x) {
  m <- read_flagged(x)
  nodes <- lapply(file.path(m$out, m$parts), vectra::tbl)
  if (length(nodes) == 1L) return(nodes[[1]])
  do.call(vectra::bind_rows, nodes)
}
