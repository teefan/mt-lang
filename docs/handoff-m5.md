# Milestone 5 handoff — measurements and close-out

Date: 2026-12-21.  Status: **measured locally; no material regressions found**;
hosted CI was not run.  No production source or semantics were changed in this
milestone.

## Repository revisions

| Repository | Branch | M4 implementation revision | M4 docs/handoff revision | M5 report/ledger follow-up |
|---|---|---|---|---|
| `teefan/mt-lang` | `work/mtc-inspect-boba` | `3fbc16641a7ffd121a37570ff0f9ce9aad5c27bf` | `4afbcef1` (M4 handoff/ledger) | this documentation commit |
| `teefan/boba-engine` | `work/compiler-inspect-adapter` | `f480f3e464f73c2faddd4774f79fda3a0a9b42e5` | `3705ca7` (M4 handoff) | this documentation commit |

Released `mtc 0.41.0` (`d5b7b743be3936a4cedad873d2afe397f7a52029`), the
`toolchain.env` pin, protected branches, tags and releases remain unchanged.
No compiler/std/runtime/Boba source files were edited in M5; only this report
and planning-ledger documentation were added.

## Conditions and identity

- Host: Linux 6.18.68-1-MANJARO x86_64, Intel i9-9900KF @ 3.60 GHz, 16 logical
  CPUs, 32,764,244 kB RAM, GCC 16.2.1.  Shared desktop host; load average was
  `3.12 3.25 2.70` at the start and `3.39 3.91 3.30` at the end.  Baseline and
  candidate samples were run **back-to-back and alternating order** on the
  same machine and workload to reduce drift; these are measurements, not
  performance thresholds/targets.
- Baseline control: copy of installed release `~/.local/opt/mtc/0.41.0/bin/mtc`
  (`sha256 6899e759ca4fa62fc72ed1b8f0575600881dc29dab8865b4972da9854fdb4ff5`,
  8,494,488 bytes, `mtc 0.41.0`) placed beside its own `std/` and
  `third_party/`; cache root kept under that isolated baseline tree.
- Candidate: fresh release-profile build of the current M4 `projects/mtc`
  worktree using the verified stage0 seed:
  `sha256 cf22f0ce267db30f25ac756bbdf4fc5f4dabf94a2a9acb8fdfbd899dd2d77bd5`,
  8,704,504 bytes (+210,016 / +2.47% versus the baseline compiler binary,
  attributable to the added inspect modules), `mtc 0.41.0`, beside a copied
  matching M4 `std/` and cache root.  Both compiler binaries are release
  profile (no debug sections), same C compiler/profile; all build environments
  were pinned to `MT_LANG_VERSION=0.41.0`,
  `MT_LANG_COMMIT=d5b7b743be3936a4cedad873d2afe397f7a52029`,
  `MT_LANG_TARGET=linux-x86_64`.
- Workloads:
  1. **Milk Tea compiler workload**: identical v0.41.0 source snapshot
     (`git archive d5b7b743... projects/mtc`), built with target profile debug
     (default), normal default split-module mode; 244 C units/244 `.c` files.
  2. **Boba downstream workload**: identical copies of the Boba worktree at M4
     head (excluded `.git`, `build`, `tmp`, `.boba`), building `apps/cli`
     (target debug), generating Workshop artifacts, building the Workshop
     runner, running `scenario.workshop_baseline`, and running the runtime
     stress/microbenchmark probe.

Raw local evidence is in `tmp/m5_measurements.json` (all samples, commands,
stdout/stderr, RSS, sizes, hashes) and `tmp/m5_extra_bench.json`, with the
runner script in `tmp/m5_measure.py`; these `tmp/` files are intentionally not
committed.  Hosted CI remains unrun.

## Raw setup and measurement commands

```sh
# Isolate baseline control beside its own std/third_party/cache.
mkdir -p /path/.m5work/{baseline,candidate}/{bin,tmp,std}
cp ~/.local/opt/mtc/0.41.0/bin/mtc /path/.m5work/baseline/bin/mtc
cp -a ~/.local/opt/mtc/0.41.0/std /path/.m5work/baseline/std
ln -s ~/.local/opt/mtc/0.41.0/third_party /path/.m5work/baseline/third_party

# Build the candidate release compiler with the verified seed.
cd /path/MTLang
"$(tools/bootstrap.sh --print-stage0)" build projects/mtc -I . --no-cache \
  --profile release -o /path/.m5work/candidate/bin/mtc
cp -a std /path/.m5work/candidate/std
ln -s /path/MTLang/third_party /path/.m5work/candidate/third_party

# Workload source snapshot.
mkdir -p /path/.m5work/det/mtc-target
git archive d5b7b743be3936a4cedad873d2afe397f7a52029 projects/mtc \
  | tar -x -C /path/.m5work/det/mtc-target

# Timed samples (both compilers, alternating; peak RSS from /usr/bin/time):
#   cold:        rm -rf <root>/tmp/mtc-cache; <compiler> build projects/mtc -I . --no-cache -o <out>
#   warm init:   <compiler> build projects/mtc -I . -o <out>       (once per compiler)
#   warm:        <compiler> build projects/mtc -I . -o <out>       (3 samples)
#   incremental: edit join_two local name in projects/mtc/src/mtc/strings.mt
#                (unique buf_0..2 body edit), then same cache-enabled build (3 samples)
# Generated C + executable:
#   <compiler> build projects/mtc -I . --no-cache \
#     --keep-c <tree-dir> -o <out>/mtc
# Built-compiler runtime:
#   <det-mtc> check -q projects/mtc/src/mtc/strings.mt             (5 samples)

# Boba workload (separate identical copies per compiler):
#   cold CLI (5 samples): rm -rf <root>/tmp/mtc-cache;
#     <compiler> build apps/cli --no-cache -o <out>/boba-cli-<label>
#   warm init + warm (5 samples): <compiler> build apps/cli -o <out>/boba-cli-<label>
#   incremental (5 samples): edit stdin_text -> stdin_text_m5_<N> in
#     apps/cli/src/main.mt, then same cache-enabled build
#   deterministic C/sizes:
#     <compiler> build apps/cli --no-cache --keep-c <tree> -o <out>/boba
#   generation: <boba-cli> generate --project examples/workshop
#   Workshop runner cold (3 samples):
#     <compiler> build examples/workshop --no-cache \
#       -o examples/workshop/build/workshop-runner
#   scenario runtime (5 samples, clearing examples/workshop/.boba before each):
#     <boba-cli> request --project examples/workshop
#       stdin: {"protocol":"boba.v1","id":"m5","op":"scenario.run",
#               "args":{"scenario":"scenario.workshop_baseline"}}
#   runtime probe build:
#     <compiler> build tools/runtime_probe --no-cache -o <out>/runtime-probe-<label>
#   probe modes (5 samples each, alternating):
#     BOBA_PROBE_MODE=bench BOBA_PROBE_N=1000 <probe>
#     BOBA_PROBE_MODE=composition-bench <probe>
#     BOBA_PROBE_MODE=resource-bench <probe>
#     BOBA_STRESS_ITERS=80 <probe>
#   leak check:
#     BOBA_STRESS_ITERS=10 valgrind --leak-check=full \
#       --show-leak-kinds=definite,indirect \
#       --errors-for-leak-kinds=definite,indirect --error-exitcode=99 <probe>
```

Wall time was measured in Python around the whole child process; peak RSS was
taken from `/usr/bin/time -f 'elapsed=%e maxrss_kb=%M'`.  Cold conditions
cleared the compiler-side cache root and used `--no-cache`; warm conditions
reused caches after one cache-populating build; incremental conditions applied
a unique source body edit before each sample.

## Measurements

### Milk Tea v0.41.0 compiler-source workload (target debug)

| Metric | Baseline | Candidate | Samples | Notes / cache |
|---|---:|---:|---:|---|
| Cold build wall (s) | median 21.6253 (mean 21.8969, 20.4940–24.0786) | median 21.1994 (mean 21.7474, 19.8895–24.3240) | 6 each | `--no-cache`, cache root cleared |
| Cold build peak RSS (KiB) | median 1,738,928 (max 1,742,112) | median 1,740,950 (max 1,743,108) | 6 each | `/usr/bin/time %M` |
| Cache warm-up build wall (s) | 23.3902 (RSS 2,386,372) | 23.2456 (RSS 2,401,312) | 1 each | cache enabled, empty cache root |
| Warm unchanged wall (s) | median 5.5356 (mean 5.6709, 5.4761–6.0010) | median 5.8837 (mean 5.8234, 5.6820–5.9045) | 3 each | cache enabled |
| Warm unchanged peak RSS (KiB) | median 1,148,356 (max 1,148,372) | median 1,149,860 (max 1,150,340) | 3 each | cache enabled |
| Incremental body edit wall (s) | median 7.4156 (mean 7.6618, 7.3753–8.1944) | median 7.5359 (mean 7.7304, 7.4723–8.1830) | 3 each | cache enabled, unique `strings.mt` edit |
| Incremental peak RSS (KiB) | median 1,226,960 (max 1,230,984) | median 1,227,564 (max 1,229,040) | 3 each | cache enabled |
| Built-compiler `check -q` (s) | median 0.0448 (mean 0.0467, 0.0421–0.0564) | median 0.0429 (mean 0.0471, 0.0419–0.0560) | 5 each | deterministic-built compiler binary |
| Built-compiler check RSS (KiB) | median 15,416 (max 15,508) | median 15,524 (max 15,552) | 5 each | probe of target `strings.mt` |

Sizes / determinism for this workload:

| Artifact | Baseline | Candidate | Comparison |
|---|---:|---:|---|
| Generated C tree (244 `.c` files) | 43,124,252 bytes | 43,141,545 bytes (+17,293 / +0.04%) | Normalized tree SHA-256 identical `0c46c2c96f9b54fbd152e46455d0a90611b308ca58470975eae8e9239e6d7ecc`; raw byte difference is only the compiler-root path in `#line` directives (`baseline` vs `candidate`). |
| Target executable (`projects/mtc`, debug) | 24,160,056 bytes | 24,160,304 bytes (+248) | Raw hashes differ from embedded compiler std-root path/debug info; generated C code is byte-identical after path normalization. |
| Compiler binary itself | 8,494,488 bytes (`sha256 6899e759...`) | 8,704,504 bytes (`sha256 cf22f0ce...`) | Candidate +210,016 bytes (+2.47%) from M1 inspect modules. |

### Boba downstream workload

| Metric | Baseline | Candidate | Samples | Notes / cache |
|---|---:|---:|---:|---|
| `apps/cli` cold build wall (s) | median 3.9672 (mean 4.0035, 3.7562–4.2696) | median 4.1112 (mean 4.0074, 3.7664–4.1736) | 5 each | `--no-cache`, cache root cleared |
| `apps/cli` cold peak RSS (KiB) | median 355,364 (max 356,196) | median 357,516 (max 357,584) | 5 each | `/usr/bin/time %M` |
| `apps/cli` cache warm-up wall (s) | 4.6661 (RSS 489,572) | 4.6696 (RSS 491,284) | 1 each | cache enabled, empty cache root |
| `apps/cli` warm unchanged wall (s) | median 2.4670 (mean 2.4912, 2.3834–2.6228) | median 2.4336 (mean 2.4329, 2.4051–2.4652) | 5 each | cache enabled |
| `apps/cli` warm peak RSS (KiB) | median 416,268 (max 416,728) | median 418,036 (max 418,708) | 5 each | cache enabled |
| `apps/cli` incremental edit wall (s) | median 2.5083 (mean 2.4986, 2.3183–2.6720) | median 2.4843 (mean 2.4862, 2.2876–2.6726) | 5 each | cache enabled, unique `stdin_text` local edit |
| `apps/cli` incremental peak RSS (KiB) | median 420,772 (max 420,824) | median 422,804 (max 423,240) | 5 each | cache enabled |
| Workshop runner cold build wall (s) | median 1.1552 (mean 1.1676, 1.1473–1.2003) | median 1.1694 (mean 1.1718, 1.1662–1.1797) | 3 each | `--no-cache`, cache cleared, generated artifacts identical |
| Workshop runner cold peak RSS (KiB) | median 117,132 (max 117,304) | median 119,088 (max 119,300) | 3 each | `--no-cache`, cache cleared |
| Workshop runner executable | 1,328,496 bytes | 1,328,496 bytes | 3 each | same size |
| `scenario.workshop_baseline` wall (s) | median 0.0911 (mean 0.1089, 0.0885–0.1684) | median 0.0929 (mean 0.1136, 0.0885–0.1918) | 5 each | project `.boba` reset before each run |
| Scenario peak RSS (KiB) | median 11,016 (max 11,152) | median 10,956 (max 11,012) | 5 each | output byte-identical |
| `tools/runtime_probe` cold build | 1.3662 s, 140,376 KiB RSS, 1,607,056 bytes | 1.3391 s, 141,992 KiB RSS, 1,607,064 bytes | 1 each | `--no-cache` |

Boba generated C / executable sizes and deterministic output:

| Artifact | Baseline | Candidate | Comparison |
|---|---:|---:|---|
| `apps/cli` generated C tree (47 `.c` files) | 9,174,516 bytes | 9,176,928 bytes (+2,412) | Normalized tree SHA-256 identical `88616d272cb74ca5a047be237901a041a37b017bc44e4299e6131c23e1eb7af8` (raw diff is compiler-root path from `#line`). |
| `apps/cli` executable | 5,605,008 bytes | 5,605,064 bytes (+56) | Debug-info compiler-root path differs; normalized C identical. |
| Workshop generated descriptor | 11,750 bytes, `sha256 2366ccf5447a2e38e19175f9952d7008a2ea57bfbe2877aa85d4cfd940872049` | identical | Byte-identical baseline/candidate. |
| Workshop generated adapter | 21,911 bytes, `sha256 3d12fa18755b9506f5823f2a9a38fb5d972e9d6163cb3f0b9c8d57ff0fbc5d3b` | identical | Byte-identical baseline/candidate. |
| Workshop adapter manifest | 1,208 bytes, `sha256 be18246847b968e0d1ffb7c1c831d8d3f80d31b17ad2cf7abbbf702754794b95` | identical | Byte-identical baseline/candidate. |
| Scenario output | 16,826 bytes, `sha256 2941ac7c25daf2dfa3622abbc273b5310549edaa7414e7fb33fff2f01db7aa4b` | identical | All 5 paired runs match byte-for-byte after resetting `examples/workshop/.boba`. |

### Boba runtime benchmarks (compiled probes, 5 samples each)

| Probe mode / metric | Baseline median | Candidate median | Stable fields / checksum |
|---|---:|---:|---|
| `bench n=1000` wall (s) | 0.1057 (max 0.1107) | 0.1106 (max 0.1131) | `n=1000`; checksum `15000` identical all 10 samples |
| `bench` scene_create_ms | 24.4824 | 24.6548 | |
| `bench` component_read_ms | 1.4834 | 1.5775 | |
| `bench` snapshot_ms | 7.7147 | 7.7124 | |
| `bench` restore_ms | 10.7805 | 10.6998 | |
| `bench` entity_create_ms | 24.5152 | 24.9243 | |
| `bench` entity_destroy_ms | 23.1265 | 27.1245 | Initial 5-sample median noisy; 10 extra paired samples: baseline 23.6208 vs candidate 23.3595 (min–max 22.55–26.23 vs 22.92–29.55; checksum identical; no regression) |
| `composition-bench` wall (s) | 0.0095 | 0.0096 | instances=64, resolved_nodes=129, components=64 identical; resolve 4.7702 vs 4.8980 ms; instantiate 1.0204 vs 1.0051 ms |
| `resource-bench` wall (s) | 0.0177 | 0.0182 | consumers=64, resources=2, checksum=192 identical; attach 14.5819 vs 14.7552 ms; read 0.4016 vs 0.3988 ms |
| `stress` 80 cycles wall (s) | 0.1091 | 0.1089 | iter=80, warmup=20, checksum=16799 identical; RSS warm-up/final medians 7,080/7,096 KiB vs 7,036/7,052 KiB |

Leak checks: Valgrind `BOBA_STRESS_ITERS=10` on both compiled probe binaries
returned rc=0, `in use at exit: 0 bytes in 0 blocks`, `All heap blocks were
freed -- no leaks are possible`, and `ERROR SUMMARY: 0 errors from 0
contexts` (wall 1.8085 s baseline / 1.7396 s candidate).  M4's focused
`json_codec_test --sanitize` (6/6), Boba staged `typed_json_transfer_test`
(`--sanitize` 3/3), and pinned Boba `verify.sh` sanitizer sweeps/Valgrind
memory check remain clean.

## Regression investigation and findings

- **Compiler cold build**: candidate median 21.20 s vs baseline 21.63 s
  (-2.0% median, -0.7% mean); ranges overlap and an extra 3 paired cold
  samples raised n to 6.  Peak RSS difference is +0.12%.  No regression.
- **Compiler warm/incremental**: warm candidate median is +6.3% (3 samples,
  0.35 s absolute, ranges overlap), incremental +1.6% median (+0.9% mean);
  peak RSS +0.13% / +0.05%.  Other workloads show candidate warm builds faster
  (`apps/cli` warm -1.4%, incremental -0.9%); normalized generated C is
  identical; the small warm difference is not consistent across workloads and
  is within this shared-host run variance.  No material regression identified.
- **Boba workload**: CLI cold means differ by +0.1% (median +3.6% on 5
  samples with overlapping ranges), warm/incremental candidate is slightly
  faster, runner build +0.3% mean, scenario runtime +2.1% median (0.002 s) with
  identical outputs.  Peak RSS increases are +0.4–0.6% on CLI builds and +1.7% on the runner build.
  No material regression identified.
- **Runtime**: normalized generated C for the compiler and Boba CLI targets is
  byte-identical after removing compiler-root `#line` path differences; runtime
  checksums/semantics match in all modes.  The initial 5-sample
  `entity_destroy_ms` median difference was checked with 10 additional
  alternating paired samples and disappeared within sample spread; no codegen
  or runtime regression.  Generated C/executable size differences are explained
  by compiler-root path length in debug info (normalized C tree hashes match);
  the candidate compiler binary itself is +2.47% larger because it includes the
  M1 inspect modules.
- Determinism: no timestamps/pointer values or nondeterministic ordering
  appeared in measured outputs; generated artifacts and scenario output match
  byte-for-byte.

## Before / after example

Before M5 there was no same-machine baseline/candidate table; ad hoc builds
could not distinguish compiler or hardware load from code changes.  After M5,
the same v0.41.0 compiler source built with baseline and candidate produced the
same normalized generated C tree (`0c46c2c9...`) and same 244-file structure,
while the measurement records the exact cold/warm/incremental timings and peak
RSS above.  For Boba, the same Workshop generation and scenario request produced
identical bytes (`2941ac7c...`) and identical runtime probe checksums
(`15000`/`16799`/`192`) with Valgrind clean on both binaries.

## Skipped checks / limits / remaining work

- Hosted CI was not run and no hosted benchmark links exist.
- Windows/WASM were not measured in M5; only Linux x86_64 was exercised.
- The measurement harness is retained as ignored local evidence in `tmp/`
  (`m5_measurements.json`, `m5_measure.py`, `m5_extra_bench.json`) rather than a
  committed duplicate tool; rerunning requires the isolated binaries/workloads
  created by the commands above.
- All five program milestones are now locally implemented and documented;
  maintainer actions remaining are release/tag/push/merge and enabling the
  already-defined gated hosted CI (remote candidate pins/variables).
