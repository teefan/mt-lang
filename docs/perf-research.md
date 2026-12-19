# Performance research: the development loop and CI

Status: merged as PR #5 (`0d6089b7`, from `c7f1e528`); final CI run
`49095150174` is green at 9m13. This note records what was measured, what
dominates each loop, and the ordered plan. `docs/performance.md` is the
resulting guide; this file keeps the raw numbers so later sessions can tell a
real change from a measurement artifact.

Host: 16-core i9-9900KF, 31 GiB RAM, Arch Linux, `cc` = GCC 16. The host was
busy while most numbers were taken (load average ~8-12 from unrelated work), so
single-threaded CPU time is the stable signal and parallel wall times are
slightly pessimistic. Every number is a single run unless noted.

The driver matters more than any flag. `tools/bootstrap.sh` produces a *debug*
`build/stage2/mtc`; the shipped compiler and a `--profile release` stage build
are ~2.8x faster at analysis and lowering. Numbers below are labelled with the
driver that produced them:

- **dbg driver** — `build/stage2/mtc` / a seed-built dev binary (debug, `-O0`),
  the default result of `tools/bootstrap.sh`.
- **rel driver** — a split-built release compiler (`--profile release`,
  `--split`), the same code path as the release artifact.

## 1. Edit loop

### Compiler (`projects/mtc`, 227 source files, 20 MB generated C)

| command | dbg driver | rel driver |
| --- | ---: | ---: |
| `check src/mtc/main.mt` (analyze only) | 6.1-8.7 s | 2.6 s |
| `check --lower src/mtc/main.mt` (analyze + lowering) | 21.2 s | 8.5 s |
| `build` (single TU, `--no-cache`) | 35.9 s | 26.5 s |
| `build --split --jobs 16`, all 227 objects compile | 41.3 s | — |
| `build --split --jobs 16`, 227/227 cache hits | 29.0-29.4 s | 10.6-12.4 s |
| `build --split --jobs 4`, all 227 objects compile | 58.6 s | — |
| `build --profile release` (single TU, `--no-cache`) | 162.8 s | — |

Warm split-build budget (dbg driver, 29.4 s total):

| phase | time | how measured |
| --- | ---: | --- |
| load + analyze | ~8.5 s | `check` on the entry |
| lower to IR | ~12.7 s | `check --lower` minus `check` |
| split C emit + write 20 MB tree + materialize 227 objects | ~6 s | remainder minus link |
| link 227 debug objects | 1.1 s | replay of the link command on a kept tree |

The same budget on the rel driver is ~2.6 s analyze, ~5.9 s lowering, ~1 s emit +
materialize, ~1.1 s link.  Warming the object cache is cheap: 227 hardlinks and
231 MB of object reads.  The warm rebuild is **front-end bound**, not cc/link
bound.  That is why linker flags and cache-materialization work are not on the
plan; the only large win left is incremental analysis/lowering, which needs a
full dependency invalidator and is out of scope here.

The practical lever for a developer is the driver: rebuilding the compiler with
a release driver takes the warm split loop from **29 s to ~11 s** with no code
change.  The plan turns that into a supported command.

On four cores (the CI runner shape) split debug is *slower* than one TU
(58.6 s vs 35.9 s) because the 227 small units total ~140 s of cc CPU against
~35 s for one unit.  Split pays only warm, or with enough cores, or in release
(where one -O3 TU costs 163 s and split costs ~53 s cold / 25 s warm).

### Real apps (dogfood)

| app | check | debug build | release build | split debug |
| --- | ---: | ---: | ---: | --- |
| Veil (35 files, raygui) | 0.24 s | 1.69 s | 7.34 s | **fails** (see §5) |
| MTop (game framework) | 0.08 s | 0.67 s | — | 0.42 s |

Small apps are already sub-second in the edit loop. The compiler is the
expensive dogfood target, which is why the plan spends its effort there and on
the tests/sweeps that surround it.

## 2. Working-tree sweeps

| command | files | wall | peak RSS |
| --- | ---: | ---: | ---: |
| `format --check` | 927 | 13.8 s | 29 MB |
| `lint` | 927 | 283.6 s | 1.01 GB |
| `check projects/mtc` | 227 | 210.7 s | 1.01 GB |
| `test projects/mtc` (self suite) | 24 | 127.9 s | 2.08 GB |
| `test test/mt` (language suite) | 158 | 25.0 s | 136 MB |

`check <dir>` analyzes the whole import closure once per file; checking the
entry takes 6-9 s, checking the 227-file directory takes 211 s.  That is the
documented per-operand semantics (each file is a root), so the plan parallelizes
the sweep instead of changing what a directory check means.

`test` compiles one runner per file in-process (`~1.4 s`, ~106 MB for a
self-test file) and runs each `@[test]` in its own sandboxed process.  The self
suite's 2.08 GB peak is accumulated allocator retention across the 24 files,
not one file's working set, so per-file worker processes are expected to stay
well under 1 GB each at `--jobs 4`.

## 3. CI (final run 49095150174: 9m13; baseline: 13m18)

Baseline job walls (run `49078968942`, `c7f1e528`):

| job | wall | step detail |
| --- | ---: | --- |
| Bootstrap fixed point | 7m20 | bootstrap step 6m37; setup ~40 s |
| Tests and static gates | 5m19 | tests 50 s; strict census 3m51; conformance 3 s; guard 3 s |
| Split build, oracles, LSP | 5m50 | split gate 3m19; watch 11 s; oracles 1m18; LSP/bindings/docs 5 s |
| Examples and area smokes | 4m39 | one `gates.sh --areas examples` step, `JOBS=4` |
| Release build and container smoke | 4m06 | release build + determinism 2m59; container 25 s |

After the changes on the PR (run 49089031050) the bootstrap step measured
**1m52s** (was 6m37), in-language tests **34s** (was 50s), the strict census
**1m37s** (was 3m51), the release job **3m29** (was 4m06), and the examples job
~6m.  The split gate initially failed on a vendored-library race (`test/mt
--jobs 4` configured the same CMake build tree from two workers); that exposed
a real concurrency defect and is fixed by serializing vendored preparation with
a cross-process lock.

The final green run (`49095150174`, PR #5 merged as `0d6089b7`) completed in
**9m13** with bootstrap 3m58, tests 3m23, split build 4m10, examples 5m08, and
release 3m26.  The examples job is the critical path once bootstrap finishes.
The earlier failed run had already measured the new bootstrap/test/release
times; its only failure was the structural-guard line-count ratchet, fixed by
refreshing `tools/refactor_baseline.json` for the 105-line lock.

The critical path before the changes was **bootstrap (7m20) → builds (5m50)**.  The CI bootstrap
step performs six whole-compiler builds: stage1, stage2, stage3, two extra
`--keep-c` rebuilds only to emit `stage2.c`/`stage3.c`, and `stage2-self`.
`stage2-self` is the same command as stage3 with a different `-o` and is not
used afterwards.  The self suite (`test projects/mtc`) runs serially inside it.

## 4. Diagnosis

1. **Warm compiler builds are front-end bound.** Split/cache work is done;
   cc, link, and materialization are already cheap. The remaining local win is
   using an optimized driver (29 → 11 s), and the remaining structural win is
   incremental analysis/lowering (deliberately not attempted).
2. **CI pays for six serial bootstrap builds, two of which are redundant.**
   Always emitting C removes two; deleting `stage2-self` removes one; running
   the self suite with real per-file parallelism removes most of the suite time.
3. **`mtc test --jobs N` is a lie.** It is parsed and ignored; the self suite is
   128 s and the language suite 25 s.
4. **`format_lint.sh` is serial.** Lint dominates at 284 s for 927 files.
   `format` itself is 14 s, so parallelism is a lint-sweep fix.
5. **`check <dir>` and the strict-types census re-analyze per file.** The CI
   census step is 3m51; a per-process fan-out recovers most of it without
   changing per-file semantics.
6. **`--split` is broken for header-implementation bindings.** `raygui`
   (`-DRAYGUI_IMPLEMENTATION`) and the GL registry helper define are passed to
   *every* unit while the shared `mtc.h` includes those headers, so every object
   defines the implementation. Veil and any raygui app fail to link. This blocks
   recommending `--split` for game dogfood and must be fixed first.

## 5. Plan (ordered by ROI and risk)

1. **Fix `--split` with header-implementation bindings.** Pass
   `*_IMPLEMENTATION` defines to exactly one translation unit (the always-
   present data unit) and keep include/configuration defines on all units.
   Add a raygui example to `tools/mtc_tools/cmd_split_build.mt`.
2. **Real `mtc test --jobs N`.** Re-exec contiguous file shards as isolated
   worker processes; workers mirror the directory loop, the parent owns
   discovery/output order/summary. Preserve TAP/JUnit, filters, compile-fail
   fixtures, sandbox caps, and failure aggregation. Tests via golden CLI cases
   plus a jobs-vs-serial equivalence check.
3. **Bootstrap.** Always `--keep-c` (two fewer builds), remove the duplicate
   `stage2-self` build, run the self suite with `--jobs`. Add `--split --jobs`
   for non-fixed-point stage builds (release driver / release artifact) and
   measure fixed-point time; keep the fixed-point proof on single-TU C.
4. **Fan out the sweeps.** `tools/format_lint.sh` runs contiguous chunks in
   parallel with ordered output; `tools/mtc-tools strict_types_census --jobs N` does the
   same for `check`. Wire the census `--jobs` into CI.
5. **Release build.** Build the release stage2 with `--split --jobs` once the
   fixed-point/reproducibility check is measured; keep single-TU as the proof
   path.
6. **CI layout.** Re-run the gates with the above; if the critical path is still
   over 10m, split the builds job (split gate vs oracles) so the oracle step is
   not serialized behind a full compiler split build.
7. **Docs.** `docs/performance.md` (commands, expected times, driver choice,
   cache behavior, profiling, CI layout); update `docs/testing.md`, the build
   guide, CLI help, and the self-host plan ledger.

Not planned, with reasons:

- **Incremental analysis/lowering cache.** The measured warm cost is 82%
  front-end; a per-module cache needs a sound dependency invalidator and is the
  one change that could regress correctness silently. Recorded as future work.
- **Linker flags / LTO / mold.** The link is 1.1 s of a 29 s (or 11 s) loop.
- **In-process test threads.** The runner builds are not thread-safe; per-file
  process isolation is the safe design and reuses the existing sandbox.
- **Changing `check <dir>` to one package analysis.** It would change
  per-operand diagnostics and deduplication; parallel fan-out is the honest fix.

## 6. Implementation results (same host, after the changes)

Measured after the fixes landed on `work/perf-story` (now merged as PR #5);
the host was again busy, so these are wall times with their CPU totals:

| change | before | after |
| --- | ---: | ---: |
| self suite (`test projects/mtc`) | 127.9 s (`--jobs 1`) | 36.2 s (`--jobs 4`) |
| language suite (`test test/mt`) | 24.8 s (`--jobs 1`) | 10.8 s (`--jobs 4`) |
| format + lint sweep (927 files) | 283.6 s serial | 116.2 s (`JOBS=4`, 16-chunk queue) |
| strict-types census (std+examples+compiler) | 220.2 s serial | 89.6 s (`--jobs 4`) |
| full bootstrap (fixed point + self suite) | 6 builds + 128 s suite | 3 builds + 36 s suite; 122.1 s measured (130.9 s on an earlier run) |
| `--fast` bootstrap (fixed point only) | 6 builds | 3 builds; 159 s measured under heavier load |
| compiler split warm (debug driver) | 29.4 s loaded / 20.1 s quiet | unchanged (cache keys stable) |
| Veil `--split` | link failure (raygui) | 34 objects, 1.4 s cold, 0.6 s warm; `--help` byte-identical |

The bootstrap and sweep wall times move with host load; the structural change
(three builds instead of six, four workers instead of one) is the durable part.
The self suite's worker peak is ~1.8 GiB, so `--jobs 4` is the documented cap.

Delivered, in commit order:

1. `build:` split builds pass `*_IMPLEMENTATION` defines to the data unit only
   and key that unit on them; the split-build gate exercised them through the
   raygui showcase (the showcase was removed in session 283; the gate remains).
2. `test:` real `--jobs N` shards with an internal worker manifest; golden CLI
   cases prove serial/parallel byte equality for human, TAP and JUnit.
3. `bootstrap:` three builds (C always kept, duplicate `stage2-self` removed),
   `--split --jobs` for release/dev drivers, suite `--jobs`; `release.sh` uses
   the split release path.  Two cold split release builds were byte-identical.
4. `tools:` `format_lint.sh` and the strict-types census fan out with ordered
   output; CI passes `--jobs 4` to the census, `test/mt` and the split gate.

Still open: incremental analysis/lowering (the remaining large warm-build
cost) and a capped program-binary cache.  The final CI run is green and merged;
no release or tag was cut from the performance branch.
