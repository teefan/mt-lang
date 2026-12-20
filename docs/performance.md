# Performance guide

How to keep the edit loop and CI fast on this compiler.  The numbers here were
measured on the 16-core i9-9900KF development host; treat them as expectations,
not contracts.  `docs/perf-research.md` records the raw measurements and the
reasoning behind the choices.

## TL;DR

| task | command | expected |
| --- | --- | --- |
| analyze one entry | `mtc check src/main.mt -I .` | 2.6 s (release driver), 6-9 s (debug driver) |
| analyze + lower | `mtc check --lower src/main.mt -I .` | 8.5 s / 21 s |
| compiler edit loop | `mtc build --split projects/mtc -I . --jobs 16 -o tmp/mtc-dev` | ~11 s warm (release driver), ~20 s warm (debug driver), ~37 s cold |
| self suite | `mtc test projects/mtc -I . --jobs 4` | ~36 s (128 s at `--jobs 1`) |
| language suite | `mtc test test/mt -I . --jobs 4` | ~11 s (25 s at `--jobs 1`) |
| format + lint sweep | `JOBS=4 tools/format_lint.sh` | ~1.5 min (4.7 min serial) |
| strict-types census | `tools/mtc-tools strict_types_census --self build/stage2/mtc -q --jobs 4` | ~1.5 min (4 min serial) |
| bootstrap | `tools/bootstrap.sh` | ~2.2 min (3 stage builds + fixed point + suite at 4 workers) |
| release build | `tools/release.sh` | split stage1+stage2; the single-TU release path was 2.7 min for one build |

## 1. The driver decides

`mtc` is a normal program: a compiler built with `-O0` analyses and lowers
2.5-3x slower than the shipped compiler.  `tools/bootstrap.sh` produces a
**debug** `build/stage2/mtc` by default, which is the right artifact for the
fixed-point proof but the wrong driver for a long edit session.

Build a release driver once per source change that matters, then use it for the
loop:

```sh
tools/bootstrap.sh --stage 2 --profile release --split --jobs 16
# build/stage2/mtc is now an optimized compiler (the release code path)
mtc build --split projects/mtc -I . --jobs 16 -o tmp/mtc-dev
```

`--split` cannot be combined with the fixed-point check (the proof compares
single-TU C); `--stage 2` has no verification step, and the three-stage
`tools/bootstrap.sh` run with no flags keeps the proof intact.  A release stage
build is also what `tools/release.sh` uses.

## 2. Edit loop

**Check the entry, not a directory.** `mtc check` treats every operand as its
own root: `mtc check projects/mtc` re-analyses the import closure 227 times
(~3.5 min), while `mtc check projects/mtc/src/mtc/main.mt` analyses the whole
graph once (~2.6 s with a release driver).  Directory check is a sweep tool;
`--jobs` there belongs to `tools/format_lint.sh` and the census.

**Native builds default to module objects.** A warm object rebuild is
front-end bound: on the debug driver, 20 s total was ~8.5 s analyze, ~12.7 s
lower, ~6 s emit/cache materialize and 1.1 s link.  There is nothing left to
win from the linker or from copying objects; the win is the optimized driver
and interface-level incremental analysis.

**Know what the warm number means.** Default `--split` builds read one key per
object and link cached objects; an unchanged fresh process loads dependency
declarations from `<cache root>/interfaces/<module>-<module-path-hash>.mti`
(authored when the module was built, revalidated by compiler identity, target
platform, resolved path, source hash, and direct dependency digests/source hashes)
instead of parsing and checking full dependency bodies.  Lowering still runs
independent per-module interface analysis and assembles the whole IR, but
modules already loaded from `.mti` reuse that interface analysis directly and
ordinary function bodies of unchanged modules are stubbed; generated per-module
C units are cached under `<cache root>/unit-sources/` keyed by module source
hash, path, all interface digests, build config (including sanitizer mode),
includes, and compiler identity.  A body-only edit lowers the changed module's
full body (unchanged modules use stubbed interface analyses), reuses cached
unit C for unchanged modules (after validating external symbol sets), and
recompiles only its object; cached object hits are materialized without writing
their `.c` files to the working tree.  A public signature/layout edit changes
interface digests, so affected modules fall back to full reload/lowering while
unchanged objects are still reused by the per-TU object cache; a new cross-module
specialization that would collide with a cached symbol triggers a validated
full rebuild.  Object keys include the target platform and a content
fingerprint of included local C headers, so platform switches and header edits
recompile the affected objects; warm object lookups trust a recorded
(size, mtime) stamp and fall back to content hashing when it changes.
`--single-file` stores the finished binary in the program cache, so an
unchanged program is instant (`[cached]`) but any source change recompiles one
large `-O3`/`-O0` translation unit; its key also includes the local-header
fingerprint.  Use `--no-cache` in benchmarks, not in the loop.

**Inspect the plan.** `mtc build --explain` prints one `plan:` line per emitted module unit showing `frontend=mti|source`, `lowering=interface|full`, `unit-c=hit|miss`, and `object=hit|miss`, plus the mode/kind/runtime/cache header, optional `--shared-runtime` object line, and object totals; single-file builds print `binary-cache=hit|miss|off`.  `mtc watch --explain` reports the same plan for each rebuild.  Use it to verify which cache layer reused work instead of inferring from object counts.  Units that pass a direct dynamic formatted-string argument to an imported function include direct-dependency source hashes in their unit key (the automatic non-retention decision consults that callee body even when its interface digest is stable); a root unit whose cached scratch-runtime surface disagrees with a lowered dependency triggers one full-source incremental retry and replaces the cached unit in place, so adding/removing scratch helpers never links against a stale runtime.

**Optional helper deduplication.** `--shared-runtime` moves shared runtime
helpers (core fatal/index/concat, string slice, format-string, async memory,
builtin, foreign-cstr, entry-argv, string equality, and parallel/task helpers)
into one runtime object instead of repeating them in every module unit; it
changes no cache semantics (the runtime object is keyed by its own generated
source like any other object, and cached unit metadata records any parallel
helper requirement).

**Object-cache bounds.** `build_cache.mt` keeps up to 512 objects and 512 MiB of
objects, plus the newest 8 base blobs.  A debug `projects/mtc` build is ~231 MB
(209 MB objects + 20 MB keys + 2.4 MB base); a release build is ~27 MB.  When
the base blob for a build has been evicted, that build recompiles every object —
that is a cache miss, not a regression.  `mtc cache status` reports the
population — program/binary entries, objects, persisted unit sources, and `.mti`
interfaces — plus total bytes; `mtc cache purge` clears it.  The program
(finished-binary) cache is not capped: on a long-lived checkout it can reach
gigabytes, so purge it occasionally.

## 3. Tests

`mtc test --jobs N` runs contiguous file shards in isolated compiler processes.
The parent discovers files, prints shard output in file order, sums the counts
and emits one TAP/JUnit document, so machine output and the human summary are
byte-identical to a sequential run.  Filters, compile-fail fixtures, death
tests, `--timeout` and `--mem` are applied inside each worker.

Each worker compiles one runner per test file in-process; the self suite's
largest worker peaks around 1.8 GiB, so `--jobs 4` is the practical ceiling on a
16 GiB machine and `--jobs 1` (the default) is the safe floor.  The two suites:

```sh
mtc test test/mt -I . --jobs 4            # language/compiler tests, ~11 s
mtc test projects/mtc -I . --jobs 4       # self-host suite, ~36 s
```

`--jobs` applies to directory runs.  A single-file operand always runs
sequentially.

## 4. Sweeps

`tools/format_lint.sh` runs the format check and the lint pass over contiguous
file chunks (`JOBS`, default 4, capped at 4 because a lint process can peak near
1 GiB).  Chunk output is captured and printed in order, so diagnostics and exit
codes match a serial run; on failure each chunk's tail is printed.

The strict-types census shards each target the same way:

```sh
tools/mtc-tools strict_types_census --self build/stage2/mtc -q --jobs 4
```

Both sweeps are dominated by `lint`/`check`, not by `format` (13.8 s for the
whole tree).  Raising `JOBS` above 4 trades memory for little wall time on a
4-core CI runner.

## 5. Bootstrap and release

`tools/bootstrap.sh` now builds three times, not six:

1. stage1 (seed → stage1),
2. stage2 (stage1 → stage2, emitting `stage2.c`),
3. stage3 (stage2 → stage3, emitting `stage3.c`), then diffs the C and runs the
   self suite at `--jobs N`.

The old `stage2-self` build was the same command as stage3 and is gone; the
`--keep-c` rebuilds existed only to emit C a second time and are gone (the C is
always kept on the single-TU path).

```sh
tools/bootstrap.sh                 # fixed point + suite (~2.2 min here)
tools/bootstrap.sh --fast          # fixed point only (~1.5 min)
tools/bootstrap.sh --stage 2 --profile release --split --jobs 16   # release/dev driver
```

`--jobs` defaults to the CPU count capped at 4 (test workers dominate memory).
The fixed-point proof is always single-TU; `tools/bootstrap.sh` passes
`--single-file` for its default stages, and `--split` requires `--no-verify`
for a stage-3 build.  `tools/release.sh` uses the split release path; two cold
split release builds of `projects/mtc` were byte-identical (`sha256` checked).

## 6. Profiling

- Wall/CPU/memory of one command: `/usr/bin/time -f '%e %U %S %M'`.
- Phases without changing the compiler: `mtc check` (analyze) and
  `mtc check --lower` (analyze + lower) bracket the front end; `mtc emit-c`
  adds single-TU codegen; a warm `--split` build's link can be replayed from
  `--keep-c DIR` with `cc DIR/obj/*.o`.
- CPU hotspots: `perf record -g -- mtc build ...` then `perf report`.  The
  compiler is built with debug info, so frames are useful.
- Memory: `valgrind --tool=massif` (without `--pages-as-heap`) for the live
  heap; `tools/peak_rss.py -- <cmd>` for the process peak.
- Compiler-internal profiles: `mtc lint --timings`, `mtc format --timings`.
  `mtc build --timings` is accepted for compatibility and ignored.
- CI timings: `gh run view <id> --json jobs` gives per-step boundaries.

## 7. CI layout

The bootstrap job produces `stage2`; four jobs then run in parallel:

| job | work | measured on run 49095150174 |
| --- | --- | --- |
| Bootstrap | 3 stage builds, C diff, self suite at 4 workers | job 3m58; bootstrap step **1m52** (was 6m37) |
| Tests | `test/mt --jobs 4`, strict census `--jobs 4`, conformance, guard | 3m23 |
| Builds | split gate (compiler + both suites at 4 workers), watch, oracles, LSP, bindings, docs | 4m10 |
| Examples | full `examples` area at `JOBS=4`, incl. the split raygui smoke | 5m08 (critical path) |
| Release | split release build, determinism, container smoke | 3m26 |

The run took **9m13 total**, down from the 13m18 baseline.  The critical path is
bootstrap → the longest downstream job; the examples job is now the limit.
Keep the bootstrap step under the downstream maximum; if a change pushes it
over, split the stage build from the suite (the suite needs only stage2) rather
than letting the suite serialize the artifact upload.

## 8. Overhaul regression benchmarks

Measured on the 16-core Linux x86_64 development host with GCC 16.2.1 and
Clang 23.1.7.  Both drivers were built with `--profile release --no-cache`
from the baseline revision (`/tmp/mtc-bench-before`) and the final overhauled
tree (`/tmp/mtc-bench-after`); each scenario ran three times with fresh
campaign caches and `--jobs 8` for app builds, and the table reports the
median with the full range.  The host was shared with an IDE and other
background work during the runs (load average about 2.5–5), so absolute times
are noisier than the steady-state TL;DR numbers above; before and after were
measured back-to-back under the same conditions.  `check` and `check --lower`
isolate the frontend (analyze, then analyze + lower); a clean build's remaining
time is C emission/compilation, cache materialization, and linking (~1 s link).

| scenario | before median (range), s | after median (range), s | change |
| --- | --- | --- | --- |
| `mtc check projects/mtc/src/mtc/main.mt` | 2.700 (2.537–2.846) | 2.597 (2.544–2.714) | 1.04x faster |
| `mtc check --lower ...` | 7.943 (7.635–8.417) | 8.079 (7.975–8.241) | 0.98x |
| `mtop` clean build | 0.473 (0.472–0.476) | 0.558 (0.551–0.597) | 0.85x |
| `mtop` unchanged warm build | 0.092 (0.092–0.096) | 0.087 (0.085–0.088) | 1.06x faster |
| `mtop` one-line body edit | 0.491 (0.481–0.497) | 0.374 (0.374–0.384) | 1.31x faster |
| `mtop` public signature edit | 0.328 (0.325–0.457) | 0.335 (0.327–0.466) | 0.98x |
| `tetris` clean build | 0.584 (0.551–0.640) | 0.616 (0.600–0.638) | 0.95x |
| `tetris` unchanged warm build | 0.381 (0.349–0.383) | 0.361 (0.356–0.378) | 1.05x faster |
| `tetris` one-line body edit | 0.595 (0.549–0.632) | 0.564 (0.550–0.566) | 1.05x faster |
| `tetris` public signature edit | 0.494 (0.470–0.531) | 0.530 (0.500–0.554) | 0.93x |
| `mtc` clean build | 25.043 (23.158–25.322) | 23.979 (23.754–26.258) | 1.04x faster |
| `mtc` unchanged warm build | 2.222 (2.166–2.253) | 2.224 (2.151–2.305) | 1.00x |
| `mtc` one-line body edit | 14.594 (14.445–14.832) | 2.498 (2.495–2.562) | 5.84x faster |
| `mtc` public signature edit | 15.278 (14.670–15.704) | 16.387 (16.190–16.615) | 0.93x |
| `examples/string_test.mt` edit-to-run | 0.195 (0.186–0.199) | 0.180 (0.176–0.184) | 1.08x faster |

The `mtc` body edit improvement comes from the unit-cache metadata now carrying
the `scratch=1` requirement (the changed `strings.mt` unit reuses cached C and
recompiles only its object) plus the shared-runtime/interface reuse fixes.
Public signature edits now deliberately invalidate stale `.mti` importers
through the dependency-digest check; the small `mtc`/`tetris` increase versus
baseline is the cost of no longer reusing interfaces from before the
dependency's declaration surface changed.  Unchanged warm builds hit the
interface cache (`frontend=mti` for all 242 units) and reuse every object;
clean-build differences on the sub-second fixtures are within background-load
noise and the small generated-C growth from the new hardening code.

## 9. Known limits and deliberately not done

- **Incremental analysis/lowering.** 82% of a warm compiler rebuild is the
  front end.  A per-module analysis cache needs a sound dependency invalidator;
  it is the only remaining large win and it is not attempted here.
- **Linker/LTO changes.** The link is ~1.1 s of a 20 s (debug) or ~9 s (release)
  loop.
- **Threads inside `mtc test`.**  The runner is not thread-safe; per-file
  processes reuse the existing sandbox and preserve isolation.
- **Directory `check` as one package analysis.** It would change per-operand
  diagnostics and deduplication; the sweeps parallelize instead.
- **A capped program-binary cache.** It is disk-only growth; `mtc cache purge`
  is the current answer.


## 9. Post-0.40.0 formatting and shutdown measurements

Headless 100,000-frame HUD fixtures (`test/mt/fixtures/scratch_hud_automatic.mt`
and `scratch_hud_explicit.mt`, default debug profile unless noted) compare the
0.40.0 baseline with the second-overhaul tree.  Both new paths keep live bytes
at zero for public and compiler storage after every statement; the 512 KiB
transient spike raises retained capacity once (`65536 -> 589825`, 2 cumulative
block allocations) and never grows again.  Checksums match the baseline at
every label (`warmup=14659067648068110604`,
`spike=12035420336271678524`, `final=12091124616851599113`).  Three-run medians
(two-run ranges shown in parentheses) on this host:

| path / profile | warm-up ms | spike ms | final ms | shutdown ms | wall median (range) |
| --- | ---: | ---: | ---: | ---: | --- |
| automatic, debug | 0.014 | 1.934 (1.895–2.749) | 73.751 (72.723–76.783) | 73.802 (72.772–76.838) | 74.447 ms (73.513–77.470) |
| explicit reset, debug | 0.016 | 2.041 (1.949–2.513) | 78.135 (75.525–78.826) | 78.181 (75.575–78.874) | 78.924 ms (76.244–79.454) |
| automatic, release | 0.007 | 0.469 (0.461–0.522) | 15.708 (15.692–15.786) | 15.731 (15.717–15.811) | 16.247 ms (16.126–16.269) |
| explicit reset, release | 0.007 | 0.508 (0.458–0.514) | 17.186 (16.382–17.331) | 17.216 (16.405–17.355) | 17.636 ms (16.782–17.810) |

Baseline 0.40.0 debug builds were faster per frame (wall median 67.711 ms auto,
65.528 ms explicit) but the automatic path grew to `public_used=10115721` /
`public_reserved=10223617` and the explicit path left `reserved=589825` at
shutdown; both left state behind at `SCRATCH_TEARDOWN`.  The new debug builds
trade a few milliseconds for lifetime-token validation and statement-scoped
compiler-temporary marks while bounding memory and releasing both arenas at
normal exit (`SCRATCH_TEARDOWN used=0 reserved=0 compiler_used=0
compiler_reserved=0`).  ASan/UBSan/LSan HUD builds also exit clean with the
same checksums.

### Post-review re-run (Session 347)

Re-ran both 100,000-frame HUD fixtures on the final pre-merge review revision
(default debug and release profiles, three runs each), with identical checksums
and memory/block counts to the table above and teardown
`used=0 reserved=0 compiler_used=0 compiler_reserved=0`:

| path / profile | warm-up ms | spike ms | final ms | shutdown ms | wall median (range) |
| --- | ---: | ---: | ---: | ---: | --- |
| automatic, debug | 0.014 | 1.921 (1.879–1.924) | 69.257 (68.334–69.298) | 69.290 (68.365–69.343) | 69.855 ms (68.888–69.866) |
| explicit reset, debug | 0.014 | 1.794 (1.760–1.823) | 67.058 (66.962–67.180) | 67.095 (66.990–67.222) | 67.602 ms (67.451–67.686) |
| automatic, release | 0.007 | 0.469 (0.463–0.505) | 15.544 (15.539–15.648) | 15.567 (15.562–15.672) | 15.998 ms (15.986–16.101) |
| explicit reset, release | 0.007 | 0.467 (0.456–0.468) | 15.998 (15.993–16.017) | 16.019 (16.017–16.038) | 16.412 ms (16.408–16.481) |

Paired against the pre-fix `81f123be` HUD binaries on the same host, medians were
64.629 vs 65.019 ms (debug automatic), 67.540 vs 68.168 ms (debug explicit),
16.063 vs 16.094 ms (release automatic), and 16.418 vs 17.505 ms (release
explicit): no regression, within run-to-run noise.  The actual
`projects/tetris` build (`--keep-c`) emits compiler-temporary mark/reset around
each of the six dynamic `rl.draw_text(f"...")` statements in
`main_Game_draw_sidebar` and the paused overlay; static-literal `DrawText` calls
remain direct.

### Text-ownership re-run (Session 348)

Re-ran both 100,000-frame HUD fixtures on the final `text-ownership` stage2
compiler (debug and release, three runs each). Checksums match exactly:
`warmup=14659067648068110604`, `spike=12035420336271678524`,
`final=12091124616851599113`. Both paths keep `public_used=0`,
`public_reserved=0`, `compiler_used=0`; `compiler_reserved` moves `65536 ->
589825` at the one spike with `heap_blocks=1 -> 2` and stays flat through the
remaining frames (steady-state allocation count unchanged after the spike).
Teardown is `SCRATCH_TEARDOWN used=0 reserved=0 compiler_used=0
compiler_reserved=0` in every run. The fixture's `main` returns
`checksum & 127` = 9 by design; ASan/UBSan/LSan copies of both fixtures exit
with that same return code and no sanitizer diagnostics.

| path / profile | warm-up ms | spike ms | final ms | shutdown ms | final median (range), ms |
| --- | ---: | ---: | ---: | ---: | --- |
| automatic, debug | 0.013 | 1.922 | 70.254 | 70.294 | 70.254 (70.133–70.473) |
| explicit reset, debug | 0.014 | 1.934 | 73.191 | 73.235 | 73.191 (72.493–73.786) |
| automatic, release | 0.007 | 0.497 | 16.963 | 16.998 | 16.963 (16.898–17.389) |
| explicit reset, release | 0.008 | 0.497 | 17.273 | 17.309 | 17.273 (17.226–21.171) |

Paired baseline (`f55b8d90`) runs on the same host had release medians 16.958 ms
(automatic) and 17.375 ms (explicit), and debug medians 70.254 ms (automatic)
and 73.369 ms (explicit): no regression; the explicit release range includes
one host-noise outlier. Memory, checksums, retained block counts and teardown
were identical between baseline and candidate.
