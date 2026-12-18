# Changelog

## OccurrenceCleaner 0.4.0

- The dataset rounding test computes its lagged covariances in the same
  arithmetic as [`stats::cov()`](https://rdrr.io/r/stats/cor.html) on
  every build of R: in long double, or in double where R was configured
  without long double. On such a build the two differed in the last
  digits.
- The reference in the package description has the form
  `authors (year) <doi:...>`.

## OccurrenceCleaner 0.3.0

CRAN release: 2026-12-17

- The institution test uses 24,365 points: CoordinateCleaner’s 9,773 and
  14,592 confirmed points from other sources. A named sub-unit on its
  parent institution’s grounds counts as an institution site when the
  relationship and location are confirmed. The final review confirms 18
  parent-site candidates and 3 generic names tied to specific places;
  Bongil Bongil Garden’s match to the national park is rejected. All
  10,210 unconfirmed points are excluded because the Google Maps,
  OpenStreetMap, imagery and nearby-feature reviews found no accepted
  independent confirmation.
- The default land layer is Natural Earth 1:10 million, an addition for
  coastal and island records. It is bundled with the 1:50 million and
  1:110 million layers, so flagging needs no download and writes no
  cache; `download_reference()` is removed. Polygon coordinates are
  stored as successive differences, which the package restores exactly
  on first use. In the 12,439,653-record, 25-species comparison it flags
  329,317 records as at sea; the 1:110 million layer flags 574,465.
  `reference = "CoordinateCleaner"` defaults to 1:110 million, matching
  [`cc_sea()`](https://ropensci.github.io/CoordinateCleaner/reference/cc_sea.html).
  An explicit `land_scale` selects either reference’s layer. Natural
  Earth’s fictitious Null Island at the origin is flagged by `zero`.
- The named cleaning rules in the articles exclude `issue_rounded`.
  GBIF’s `COORDINATE_ROUNDED` records rounding to six decimal places
  during processing; the issue remains available as a diagnostic. It is
  present on 559,053,689 records in the saved whole-snapshot tally.
- The default duplicate key is species and exact coordinates. It flags
  7,573,378 records in the 25-species comparison. `duplicate_by` adds
  fields such as `eventDate`; `duplicate_cell` selects a grid resolution
  explicitly.
- Reference-data builds reuse a complete set of cached OpenStreetMap
  child tiles when their parent tile is absent.
- Under R CMD check with `_R_CHECK_LIMIT_CORES_` set, `n_threads` is
  limited to two threads.
- `inst/COPYRIGHTS` lists the third-party sources of the bundled
  reference data and their licences or terms.

## OccurrenceCleaner 0.2.4

- The institution test uses 14,569 points of other sources (from
  14,456), 24,342 points in all. The new confirmations come from the
  OpenStreetMap test applied to every named feature within 300 m of the
  points the imagery reading left unclear, or placed within about 200 m
  without finding the institution: 138 points lie within 200 m of a
  feature of their name, and the names of each pair were read by hand.
  The 112 points whose feature is the same institution are added to
  `data-raw/institution_checks.csv`; two points whose feature is another
  institution (Botanical Survey of India, Forest Survey of India) are
  added to `data-raw/institution_rejections.csv`; sub-units matched to
  their parent’s grounds and generic names stay unconfirmed. The table
  contains 10,233 unconfirmed points (from 10,346).

## OccurrenceCleaner 0.2.3

- The institution test uses 14,456 points of other sources (from
  11,899), 24,229 points in all. The new confirmations come from
  satellite imagery with place labels, read together with the named
  OpenStreetMap features within 1 km, of the points no other check
  confirmed: 2,317 points read as on the institution, and 240 points
  read as within about 200 m that were moved to the institution’s
  building or grounds as read off the image and then read as on the
  institution (the source’s coordinates are kept in `evidence`). They
  are listed in `data-raw/institution_imagery.csv`. The table contains
  10,346 unconfirmed points (from 12,903).

## OccurrenceCleaner 0.2.2

- The institution test uses CoordinateCleaner’s 9,773 institution points
  and 11,899 points of other sources that a check beyond their own
  source confirms (21,672 points, from 12,559). The new confirmations
  come from a Google Maps and OpenStreetMap check of the points that
  were unconfirmed. When the two names share only words of place names,
  they must also name the same kind of institution (university, museum,
  garden, zoo, herbarium, institute), so University of Oxford does not
  confirm Oxford Zoo. The table contains 12,903 unconfirmed points (from
  22,133).
- The capital extension keeps 22 Natural Earth capitals: those that lie
  more than 20 km from every Factbook capital (The Hague, Cape Town,
  Hong Kong). Of the others, 212 placed a Factbook capital a second
  time, within 20 km of it, and widened its buffer beyond 10 km, and 9
  were capitals of regions within a country whose country code has its
  own Factbook capital (Edinburgh, Cardiff, Belfast, Funchal, Ponta
  Delgada, Banja Luka, Batumi, Sukhumi, Novi Sad).
- Requires vectra 0.14.1. Its appends no longer leave the previous index
  of row groups in the file, so a file built from many appends is the
  size of its rows; under vectra 0.13.4 the flagged rows of the
  duplicate step took 386 GB on the GBIF snapshot. Flag files are
  written in the storage format of vectra 0.14, which earlier versions
  cannot read.

## OccurrenceCleaner 0.2.1

- The group stage of a streamed run has a waste collector, so its
  scratch space in `out/.group` stays near the size of the rows still to
  be decided. The rows of a bucket are removed once a checkpoint records
  the bucket as decided, the flagged rows are held until there are about
  5,000 per file before they are appended, and they are rewritten in one
  write at the end of each step. A resumed run first removes what an
  interruption left behind (files of unfinished writes, count tables of
  other checkpoints, splits of a bucket being decided) and says how much
  it freed. Every append to a `.vtr` file adds an index of its row
  groups, so files built from many small appends grew to many times
  their rows: on the GBIF snapshot the flagged rows of the duplicate
  step took 386 GB on disk.
- `flag_occurrences(workers = )` runs the record pass of streamed input
  with more than one file in several R processes.
- The group stage keeps its per-species and per-dataset counts in C++
  tables, so a chunk takes time in proportion to its own rows; the cell
  statistics of raster-approximated species are computed in one threaded
  call per batch of species, and the exact outlier distances once per
  distinct coordinate.
- The progress estimate scales each step by the measured speed of the
  steps of the same kind (reading the input, threaded computation, the
  record pass) and sizes the duplicate and outlier steps from the first
  pass; a streamed run writes the time of each step to
  `out/progress_steps.csv`.
- Each moved institution point records the source of its new position;
  the hand-placed points follow the same bar for a move as the others.
- Requires vectra 0.13.4, which appends the rows of a data frame without
  a temporary file.

## OccurrenceCleaner 0.2.0

- `flag_occurrences(n_threads = )` runs the exact outlier test and the
  proximity and point-in-polygon queries on several threads (OpenMP).
  The flags do not depend on the number of threads.
- A streamed run reports its progress and an estimate of the time left,
  for the current step and for the whole run, in `out/progress.txt` and,
  with `verbose`, on the console every minute.
- The issue tests read the issue column of a chunk in one vectorised
  pass.
- [`keep_unflagged()`](https://gillescolling.com/OccurrenceCleaner/reference/keep_unflagged.md)
  returns the records of a flagged data frame that no test of a rule
  flagged, by default every test that ran, keeping the flag columns and
  attributes.
- Each test has a cleaning function, `clean_<test>()`
  ([`clean_capital()`](https://gillescolling.com/OccurrenceCleaner/reference/test_capital.md),
  [`clean_outlier()`](https://gillescolling.com/OccurrenceCleaner/reference/test_outlier.md),
  …), that runs the test and returns the rows of a data frame it does
  not flag, so tests can be chained in a pipe. Its arguments are the
  test’s buffer or options with their defaults, and it is documented on
  the test’s help page. The functions are generated from the test
  registry and run
  [`flag_occurrences()`](https://gillescolling.com/OccurrenceCleaner/reference/flag_occurrences.md);
  a chain applies each test to the records the previous steps kept.
- Without `tests`,
  [`flag_occurrences()`](https://gillescolling.com/OccurrenceCleaner/reference/flag_occurrences.md)
  runs every test whose inputs are available: the columns each test
  reads, and range polygons for `range`. Running a test only adds flags;
  which records to exclude stays a cleaning rule chosen afterwards.
  `default_tests()` is removed; name CoordinateCleaner’s set explicitly
  when it is wanted.
- [`test_plan()`](https://gillescolling.com/OccurrenceCleaner/reference/test_plan.md)
  lists, for an input, the tests that would run and why each other test
  would not, and for flag output the tests that ran and why the others
  did not. Flagged data frames (attribute `occ_test_plan`) and on-disk
  output (`flags_meta.rds`) record it, and
  [`print()`](https://rdrr.io/r/base/print.html) names the tests that
  could not run.
- `gentiana`: the 33,025 GBIF records of the genus *Gentiana* in Austria
  under CC0 or CC BY 4.0 from the snapshot of 2026-10-01, for examples
  and the case study of the package paper.
- [`print()`](https://rdrr.io/r/base/print.html) methods for `occ_flags`
  (a header and the first records, with the tests each failed),
  `occ_tally` (records removed and kept per rule) and `occ_columns`;
  `occ_flagged` prints its reference on one line.
  [`summary()`](https://rdrr.io/r/base/summary.html) stays the full
  per-test report.
- [`has_flag()`](https://gillescolling.com/OccurrenceCleaner/reference/flag_mask.md)
  takes a flagged data frame as well as the flag words.
- [`flag_reference()`](https://gillescolling.com/OccurrenceCleaner/reference/flag_reference.md)
  returns the reference label recorded with a set of flags, in memory or
  on disk.
- A rule that names a test the flags were not computed with is an error
  in
  [`has_flag()`](https://gillescolling.com/OccurrenceCleaner/reference/flag_mask.md)
  on a flagged data frame,
  [`tally_flags()`](https://gillescolling.com/OccurrenceCleaner/reference/tally_flags.md),
  [`summary()`](https://rdrr.io/r/base/summary.html) and
  [`plot()`](https://rdrr.io/r/graphics/plot.default.html), instead of
  removing nothing for that test.
- Points of a user gazetteer with missing or out-of-range coordinates
  give a warning that says how many are not used.
- [`plot()`](https://rdrr.io/r/graphics/plot.default.html) keeps a label
  on every bar however many tests a rule holds; the map takes `xlim` and
  `ylim`.
- The institution test uses CoordinateCleaner’s 9,773 institution points
  and 2,786 points of other sources that a check beyond their own source
  confirms (12,559 points, from 18,245). Of CoordinateCleaner’s points,
  573 are moved: 565 to the Google Maps place of the institution, where
  the place lies within 25 km of the city of CoordinateCleaner’s record
  and CoordinateCleaner’s point more than 25 km from both, 7 whose
  Google Maps search gave no place to the site Wikipedia or
  OpenStreetMap gives, and the SCAR Expert Group on Birds and Marine
  Mammals to the SCAR secretariat. `reference_points("institution")`
  gives each point a `status` (“cc”, “override”, “confirmed”,
  “unconfirmed”) and `evidence`, and keeps CoordinateCleaner’s
  coordinates of a moved point in `cc_lon` and `cc_lat`. A point of
  another source is confirmed by a Google Maps place of the
  institution’s name within 300 m or the OpenStreetMap feature of that
  name within 200 m.
- The table also contains 22,133 unconfirmed points, which the test
  leaves out unless they are passed through `gazetteers`. They come from
  GRSciColl, Wikidata, Wikipedia’s lists of natural history museums,
  GeoNames, BGCI, the 1,062 herbaria of Index Herbariorum that GRSciColl
  does not place, the 2,468 publishing organisations of the GBIF
  registry with coordinates, OpenStreetMap features (Overpass API,
  retrieved 2026-10-13) and searches for CoordinateCleaner’s
  institutions by name (Wikidata, Nominatim, GeoNames).

### Streamed input

- `duplicate` compares each record with every record before it in the
  whole input, on disk as in a data frame: streamed input gets the same
  flags as the same records in one data frame, in file and row order.
  Earlier versions compared records within one chunk at a time, so
  copies in different chunks or files were missed. `duplicate` is now a
  grouped test: it buckets a 124-bit hash of each record’s key on disk
  and needs a path rather than a single-run `vectra_node`.
- A streamed run records its configuration in `out/flags_config.rds`
  before writing any output (tests, columns, `keep`, reference, buffers,
  settings, duplicate options, package version, and each input file’s
  size and modification time); a later call into the same `out` must
  match it, or it stops and names what differs. Earlier versions checked
  only the tests, layout and reference, and only after a run had
  finished.
- The group stage checkpoints its state in `out/.group` after a file or
  a bucket once five minutes have passed and at the end of each pass, so
  an interrupted run resumes from the last checkpoint. Its hits are
  stored on disk by file and block of rows, and the record pass reads
  one block at a time; the bucket count grows with the input, and a
  bucket too large for memory is split further.
- Files on disk are read with only the columns the tests, `keep` and
  `duplicate_by` use, in the record pass and in the group pass.
- The group pass counts species with summed per-chunk tables, tallies
  large species with one split per chunk, holds bucket rows in memory
  and writes them in batches, and computes the exact outlier distances
  once per pair. On three GBIF snapshot files (1.9 million records) the
  group pass takes 101 s instead of 344 s.
- A `vectra_node` given as input runs once, so the grouped tests, which
  read the input more than once, stop with a message asking for the path
  instead.
- `dataset_rounded` no longer warns when a dataset has no regular
  spacing between 0.01 and 2 degrees.
- [`print()`](https://rdrr.io/r/base/print.html) and
  [`summary()`](https://rdrr.io/r/base/summary.html) of a flagged data
  frame or tally subset to other columns fall back to the data frame
  methods.

## OccurrenceCleaner 0.1.0

Initial release.

### Flagging

- [`flag_occurrences()`](https://gillescolling.com/OccurrenceCleaner/reference/flag_occurrences.md):
  one verb for a data frame or an on-disk table (Parquet directory,
  `.vtr`, delimited file, or any `vectra_node`). Thirty tests, one bit
  each in an integer flag word; nothing is dropped.
- Twelve tests reproduce CoordinateCleaner’s record tests with its
  default buffers (`invalid`, `zero`, `equal`, `capital`, `centroid`,
  `institution`, `gbif_headquarters`, `sea`, `urban`,
  `country_mismatch`, `duplicate`, and the fossil age test `age_equal`,
  as
  [`cf_equal()`](https://ropensci.github.io/CoordinateCleaner/reference/cf_equal.html));
  eight more are CoordinateCleaner’s grouped and reference tests:
  `outlier`
  ([`cc_outl()`](https://ropensci.github.io/CoordinateCleaner/reference/cc_outl.html)),
  `age_outlier`
  ([`cf_age()`](https://ropensci.github.io/CoordinateCleaner/reference/cf_age.html)),
  `spatiotemporal_outlier`
  ([`cf_outl()`](https://ropensci.github.io/CoordinateCleaner/reference/cf_outl.html)),
  `age_range_outlier`
  ([`cf_range()`](https://ropensci.github.io/CoordinateCleaner/reference/cf_range.html)),
  `dataset_ddmm`
  ([`cd_ddmm()`](https://ropensci.github.io/CoordinateCleaner/reference/cd_ddmm.html)),
  `dataset_rounded`
  ([`cd_round()`](https://ropensci.github.io/CoordinateCleaner/reference/cd_round.html)),
  `range`
  ([`cc_iucn()`](https://ropensci.github.io/CoordinateCleaner/reference/cc_iucn.html),
  with user range polygons) and `aohi`
  ([`cc_aohi()`](https://ropensci.github.io/CoordinateCleaner/reference/cc_aohi.html));
  eight read GBIF fields (`issue_coordinate`, `issue_taxon`,
  `issue_date`, `issue_rounded`, `basis_fossil`, `basis_living`,
  `establishment_introduced`, `establishment_managed`); two set the land
  test against the habitat of the record’s genus (`sea_nonmarine`,
  `land_marine`). Tests read from a record field carry that field as a
  prefix.
- Proximity tests run as kd-tree candidate searches on the unit sphere
  decided by WGS84 geodesic distance; polygon tests as grid-indexed
  point-in-polygon with exact boundary cells. Both in C++ with no
  external library.
- Streamed input is processed per file, written as `.vtr` parts with the
  kept columns, and resumable.
- The grouped tests (`outlier`, the fossil outlier tests, the dataset
  tests) run in a group pass over the whole input before the record
  tests; on streamed input it reads every file, buckets small groups on
  disk and keeps its result for a resumed run. Their options, with
  CoordinateCleaner’s defaults, go in `settings`. `outlier` flags the
  records of outlier cells on the raster approximation for large
  species, where CoordinateCleaner 3.0.1 flags none; the fossil tests
  seed their age draws per taxon.

### Rules and tallies

- [`tally_flags()`](https://gillescolling.com/OccurrenceCleaner/reference/tally_flags.md):
  loss tables by grouping columns, with numeric bins and named rules,
  over a data frame or the on-disk output. Per rule it also counts the
  records each test is the sole reason for.
- [`summary()`](https://rdrr.io/r/base/summary.html) on flagged records,
  on-disk output or a tally gives the percentage of records each test
  and rule removes, with the sole-reason share;
  [`plot()`](https://rdrr.io/r/graphics/plot.default.html) draws it as
  bars or, by group, as a grid, and maps kept and removed records with
  `type = "map"`.
- [`has_flag()`](https://gillescolling.com/OccurrenceCleaner/reference/flag_mask.md),
  [`flag_mask()`](https://gillescolling.com/OccurrenceCleaner/reference/flag_mask.md),
  [`flag_tests()`](https://gillescolling.com/OccurrenceCleaner/reference/flag_tests.md),
  `default_tests()`.
- [`as_spatialvalid()`](https://gillescolling.com/OccurrenceCleaner/reference/as_spatialvalid.md)
  writes flagged records, in memory or on disk, in the layout of
  CoordinateCleaner’s `spatialvalid` object (`.cap`, `.zer`, …,
  `.summary`, `TRUE` for pass), so code and methods written for it run
  unchanged;
  [`flag_tests()`](https://gillescolling.com/OccurrenceCleaner/reference/flag_tests.md)
  gives the column name per test.

### Reference data

- Own gazetteers rebuilt from Natural Earth (province centroids, land at
  1:110 million and 1:50 million, urban areas, countries), the CIA World
  Factbook (capitals: 232 points, of which CoordinateCleaner’s capitals
  are a rounding for 221 of 225, plus 243 Natural Earth capitals,
  alternative capitals and dependent-territory capitals marked
  `extension`), the thematicmapping.org World Borders Dataset 0.3 and
  the GEOLocate service (country centroids: 1,069 points from the three
  sources of CoordinateCleaner’s table, which hold 645 of its 660
  country centroids exactly, plus 516 Natural Earth polygon centroids
  and label points marked `extension`), GBIF GRSciColl, Wikidata,
  GeoNames and BGCI (institutions: 6,080 GRSciColl entries without the
  five the `zero` test flags; 7,810 Wikidata botanical gardens, natural
  history museums, zoos, aquaria and herbaria; 700 museums of
  Wikipedia’s lists of natural history museums (English and six other
  language editions) placed by the town or institution the list names;
  the three GeoNames places of CoordinateCleaner’s table; 3,652 gardens
  of BGCI GardenSearch with BGCI’s own coordinates; column `extension`
  marks the 7,665 points from sources CoordinateCleaner’s table does not
  draw on), each pinned by version and SHA-256 in
  [`reference_info()`](https://gillescolling.com/OccurrenceCleaner/reference/reference_info.md);
  the 1:10 million land layer is fetched on demand by
  `download_reference()`.
- The Artificial Hotspot Occurrence Inventory (Park et al. 2023) is
  built from its Dryad deposit (CC0) for the `aohi` test and returned by
  `reference_points("aohi")`.
- `reference = "CoordinateCleaner"` reads that package’s tables at run
  time and reproduces its flags; the equivalence suite documents every
  difference.
- `gazetteers` in
  [`flag_occurrences()`](https://gillescolling.com/OccurrenceCleaner/reference/flag_occurrences.md)
  replaces the reference layer of single tests with user points (data
  frame) or polygons (`sf`/`sfc`), as the `ref` arguments of
  CoordinateCleaner’s functions; the layer’s size and MD5 checksum are
  recorded in the reference label.
- [`export_pyrate()`](https://gillescolling.com/OccurrenceCleaner/reference/export_pyrate.md)
  writes fossil records as PyRate input files, the layout of
  CoordinateCleaner’s
  [`write_pyrate()`](https://ropensci.github.io/CoordinateCleaner/reference/write_pyrate.html).
- The outlier test’s sampling correction
  (`settings$outlier$sampling_thresh`) reads records per country from
  `gazetteers = list(sampling = ...)` instead of querying GBIF at run
  time.
- [`reference_points()`](https://gillescolling.com/OccurrenceCleaner/reference/reference_points.md)
  returns the points of a proximity test with their attributes, to
  inspect, filter or extend.
- Genus habitats for `sea_nonmarine` and `land_marine` are built from
  the Interim Register of Marine and Nonmarine Genera (Darwin Core
  archive of 2026-10-06, CC BY 4.0) and returned by
  [`reference_habitat()`](https://gillescolling.com/OccurrenceCleaner/reference/reference_habitat.md);
  `gazetteers = list(habitat = ...)` replaces them.
