## Update requested by CRAN

The CRAN team asked on 2026-12-18 for a correction before 2027-01-11 (mail from
Prof Brian Ripley, additional issue noLD), which is why this update follows
0.3.0 (published 2026-12-17) so closely.

* noLD: the failing test compares the lagged covariances of one compiled
  function with stats::cov(). The function accumulated in long double on every
  build of R, stats::cov() in double where R is configured with
  --disable-long-double. The function now uses the arithmetic of the running
  build of R, read from .Machine$sizeof.longdouble.
* The reference in the Description field has the form authors (year) <doi:...>,
  as asked for by Leonie Gamer when 0.3.0 was accepted.

## Test environments

* local Windows 11, R 4.6.1: R CMD check --as-cran
* win-builder: R-devel (2026-12-17 r91109 ucrt) and R-release (4.6.2)
* R-hub container nold (R-devel configured with --disable-long-double)
* GitHub Actions: ubuntu-latest (R-devel, R-release, R-oldrel-1), macos-latest
  (R-release, arm64), windows-latest (R-release)

## R CMD check results

0 errors | 0 warnings | 1 note

* Days since last update: 1. See above.

## Package size

The tarball is about 6 MB, of which R/sysdata.rda is 4.4 MB (xz). It holds the
reference data the tests read offline: Natural Earth land polygons at 1:10, 1:50
and 1:110 million scale (the 1:10 million layer is the default for the sea
test), country and urban-area polygons, about 35,000 biodiversity-institution
points and a register of 318,000 genera with their marine or non-marine habitat.
Polygon coordinates are stored as successive differences, which reduced the
1:10 million layer from 2.3 MB to 1.5 MB. The sources and their licences are
listed in inst/COPYRIGHTS and returned by reference_info().

## Threads

Compiled code uses OpenMP when the user sets `n_threads`; the default is one
thread. When `_R_CHECK_LIMIT_CORES_` is set, at most two threads are used.
Examples, tests and vignettes write only to tempdir().
