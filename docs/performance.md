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
declarations from `<cache root>/interfaces/*.mti` (authored when the module was
built, revalidated by source hash and resolved path) instead of parsing and
checking full dependency bodies.  Lowering still runs independent per-module
interface analysis and assembles the whole IR, but ordinary function bodies of
unchanged modules are stubbed; generated per-module C units are cached under
`<cache root>/unit-sources/` keyed by module source hash, path, all interface
digests, build config, includes, and compiler identity.  A body-only edit
lowers the changed module's full body (unchanged modules use stubbed interface
analyses), reuses cached unit C for unchanged modules (after validating
external symbol sets), and recompiles only its object.  A public signature/layout edit changes interface digests, so affected
modules fall back to full reload/lowering while unchanged objects are still
reused by the per-TU object cache; a new cross-module specialization that would
collide with a cached symbol triggers a validated full rebuild.  `--single-file`
stores the finished binary in the program cache, so an unchanged program is
instant (`[cached]`) but any source change recompiles one large `-O3`/`-O0`
translation unit.  Use `--no-cache` in benchmarks, not in the loop.

**Inspect the plan.** `mtc build --explain` prints one `plan:` line per emitted module unit showing `frontend=mti|source`, `lowering=interface|full`, `unit-c=hit|miss`, and `object=hit|miss`, plus the mode/kind/runtime/cache header, optional `--shared-runtime` object line, and object totals; single-file builds print `binary-cache=hit|miss|off`.  `mtc watch --explain` reports the same plan for each rebuild.  Use it to verify which cache layer reused work instead of inferring from object counts.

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
population; `mtc cache purge` clears it.  The program (finished-binary) cache is
not capped: on a long-lived checkout it can reach gigabytes, so purge it
occasionally.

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

## 8. Known limits and deliberately not done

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
