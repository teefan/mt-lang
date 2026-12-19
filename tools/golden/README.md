# Recorded golden fixtures

These files are the regression oracle for the native compiler.  Golden replay
is **regression pinning**, not a specification: correctness is defined by the
language manual, authored `conformance/` cases, and in-language tests.  Each
harness requires `--record FILE` or `--expect FILE`; there is no live
reference-compiler comparison mode.

```sh
# record (reviews are the fixture diff)
tools/mtc-tools golden_cli --record tools/golden/cli.json
tools/mtc-tools golden_diag check std examples --record tools/golden/diag.json
tools/mtc-tools golden_lint --record tools/golden/lint.json
tools/mtc-tools golden_format all -j 4 --record tools/golden/format.json

# replay
tools/mtc-tools golden_cli --expect tools/golden/cli.json -q
tools/mtc-tools golden_diag check std examples --expect tools/golden/diag.json -q
tools/mtc-tools golden_lint --expect tools/golden/lint.json -q
tools/mtc-tools golden_format all -j 4 --expect tools/golden/format.json -q
```

`tools/gates.sh --areas oracles` runs the replay set plus the syntax check.

## Digest policy

The diagnostics, lint and formatter fixtures are keyed by the **input digest**
of every file they cover. On replay:

- an unchanged input is re-measured and compared;
- an input whose text changed since recording is **skipped** (its row is stale
  by design), and the run reports it as `changed=N`;
- an input with no row is reported as `unrecorded=N` and not compared.

This keeps a source edit from turning the gate red while still catching
behavior regressions on untouched files. A change that only affects
newly-written code is covered by the in-language suite; re-record the affected
rows when the behavior change is reviewed.

The CLI fixture is hermetic (its cases materialize their own inputs), so it has
no digest column. Cases that read checked-in sources (for example `std show`)
go stale when those sources change; re-record after such an edit.

## Re-recording

A failed replay prints the differing keys. If the change is intended, re-record
and review the fixture diff in the same commit. Never re-record to silence an
unexplained difference.
