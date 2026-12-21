# Milestone 4 handoff — typed JSON serialization

Date: 2026-12-21.  Status: **implemented and locally verified**; hosted CI
was not run.

## Repository revisions

| Repository | Branch | Starting revision (Milestone 3) | Milestone 4 implementation revision |
|---|---|---|---|
| `teefan/mt-lang` | `work/mtc-inspect-boba` | `ea84670d962261bf950a99be1bd5108561330be2` | `3fbc16641a7ffd121a37570ff0f9ce9aad5c27bf` plus this report/ledger follow-up |
| `teefan/boba-engine` | `work/compiler-inspect-adapter` | `79ecae46dc2dc66f4b34c5f01c9ee48be241db11` | `f480f3e464f73c2faddd4774f79fda3a0a9b42e5` plus handoff follow-up |

Released `mtc 0.41.0` (`d5b7b743be3936a4cedad873d2afe397f7a52029`) and the
`toolchain.env` pin remain unchanged.  No tags/releases/pushes/merges were
performed.  The candidate compiler binary (`tmp/mtc-inspect-candidate`, SHA-256
`dc72a36c...`) was unchanged because Milestone 4 added no compiler changes.

## Changed files

### Milk Tea

- New `std/json/codec.mt` (2,014 lines) — explicit composable `Codec[T]` layer
  over `std.json.strict`: bool/int/uint/long/bounded-long/finite-double/owned
  string codecs, `Option[T]`/`vec.Vec[T]`, reflection-based struct codecs,
  enum codecs, tagged variants, custom codec callbacks, error paths and
  recursive ownership cleanup.  Contexts are reference counted; `fn` callback
  pointers avoid captured-`proc` closure allocations/leaks.
- New `test/mt/json_codec_test.mt` (6 tests) — neutral fixtures (`Profile`,
  `PoliciesRecord`, `Offset`, `Priority`, `Shape`, `Semver`/`Release`) covering
  primitives/ranges, nested structs with owned strings/options/vectors,
  policies (unknown, missing, rename, defaults, skipped fields), enums with
  signed/1-byte backing values, tagged variants with partial-payload cleanup,
  custom codecs, precise error paths, input-release ownership and partial
  encode/decode cleanup.
- New `docs/typed-json.md` — API and wire contract, policies, callback contract,
  ownership, cleanup, reflection limitation reproducer and rationale.
- Updated `README.md` serialization catalog entry.
- Reviewed re-record of `tools/golden/cli.json`: only the two `std list` rows
  changed, adding the `json.codec` entry; 285/285 golden CLI cases match.

### Boba Engine

- New `packages/runtime/candidate/boba/runtime/typed_transfer.mt` — staged
  `resolved_resource_codec()` for the real `ResolvedResource` data-transfer
  type plus a Boba-owned custom `FieldValue` codec preserving Boba's existing
  JSON wire shape (`boolean`/`integer`/`float`/`text`/`{$asset}` reference,
  integer enum kind).
- New `tools/typed_json_transfer_test.mt` — 3 tests for the staged Boba
  codec: round-trip/re-encode determinism and input-release ownership, nested
  error paths with partial cleanup, and `FieldValue` wire/error validation.
- New `tools/typed_json_migration_test.py` — isolated-workspace copy, candidate
  module overlay, normal and `--sanitize` test runs, module check and evidence
  JSON (`tmp/typed_json_migration_evidence.json`).
- New `docs/typed-json.md`; updated `README.md` and `docs/toolchain.md` with
  the explicit candidate command and compatibility notes.

## Design decisions

- **Explicit composable codecs first.** `Codec[T]` values are built explicitly
  and reused; nested structs/optionals/collections compose via
  `Option[T]`/`vec.Vec[T]` codec wrappers instead of implicit generic
  dispatch.  Struct codecs reflect `fields_of(T)` in declaration order and use
  `offset_of(T, field)` for raw field access; enum codecs reflect
  `members_of(E)`.  Each `DynCodec` carries a per-specialization function tag
  checked against reflected `field.type` at struct build time, rejecting
  mismatched field codecs with `invalid_config`.
- **Policies are explicit values.** `StructOptions` selects unknown-field
  (`reject`/`ignore`) and missing-field (`error`/`zero`) behavior.  Field specs
  support `renamed`, `skip_encoding`, `skip_decoding`, `skipped` and
  `with_default(const_ptr[strict.Value])`; defaults are cloned strict JSON
  values decoded at the field path, so missing optionals/default arrays are
  deterministic.  Duplicate/missing/extra field specs are rejected at build
  time.
- **Error paths and cleanup.** Errors carry `ErrorKind`, owned path, message
  and (for strict parse/render errors) line/column/offset.  Paths use `$`,
  `.identifier`, `[index]`, and bracket-quoted keys (`$["extra.key"]`,
  `$["$asset"]`).  Decode writes into zeroed storage, tracks initialized fields
  in declaration order, releases every already-decoded value on failure and
  zeros the destination; encode releases partial `strict.Value` trees on
  failure.  Range checks cover signed/unsigned 32-bit integers, bounded int64,
  finite doubles/exact-safe `2^53` integers and enum storage width.
- **Ownership.** Decoded text/collections own fresh copies independent of the
  parsed JSON input; callers release via `codec.release_value(ref_of(value))`.
  Codec contexts are reference counted; builders retain inner codecs so callers
  can release intermediate codecs in any order.  `fn` (not capturing `proc`)
  callbacks avoid closure environment allocations.
- **Enums and variants.** Enums serialize as member-name strings; backing
  values are copied as little-endian bytes to avoid the current cross-module
  generic-cast limitation in std modules (all supported targets are
  little-endian; storage wider than 64 bits is rejected).  Tagged variants use
  the fixed adjacent shape `{"payload": <payload>, "tag": "<arm tag>"}` with
  explicit arm callbacks; unknown keys/tag/payload and duplicate tags are
  rejected.
- **Compiler limitation documented, no language extension.** `when T ==
  UserStruct`/`Option[int]`/`vec.Vec[int]` and generic type-equality dispatch
  currently evaluate false because named/generic type arguments are not
  resolved for compile-time type comparisons.  Minimal reproducer and the
  smallest hypothetical extension are in `docs/typed-json.md`; explicit codec
  composition plus existing reflection covers the milestone without changing
  compiler semantics.
- **Boba stays on its policy layer.** The staged codec proves one real Boba
  data-transfer type (`ResolvedResource`) and preserves Boba `FieldValue` wire
  semantics; gameplay save versions/migrations, journal/recovery policy and
  resource rules remain in Boba.  The default pinned checkout stays on the
  0.41.0 compatibility path.

## Reproducible commands

```sh
# Milk Tea
cd /path/to/MTLang
build/stage2/mtc test test/mt/json_codec_test.mt -I . --timeout 120
build/stage2/mtc test test/mt/json_codec_test.mt -I . --timeout 120 --sanitize
tools/bootstrap.sh --fast
build/stage2/mtc test test/mt -I . --timeout 120
build/stage2/mtc test projects/mtc/test -I . --timeout 120
tools/mtc-tools conformance --self build/stage2/mtc
tools/mtc-tools strict_types_census --self build/stage2/mtc --fail-on-warning -q --jobs 4
tools/mtc-tools golden_cli --expect tools/golden/cli.json --self build/stage2/mtc -q
tools/mtc-tools golden_diag check std examples --expect tools/golden/diag.json --self build/stage2/mtc -q
tools/mtc-tools golden_lint --self build/stage2/mtc --expect tools/golden/lint.json -q
tools/mtc-tools golden_format --self build/stage2/mtc --expect tools/golden/format.json -q
tools/gates.sh --areas std --only strict_c --run --quiet
tools/format_lint.sh --check
tools/mtc-tools refactor_guard --check --strict --ratchet
tools/mtc-tools split_build --self build/stage2/mtc --jobs 4
tools/mtc-tools watch_smoke --self build/stage2/mtc --soak 100
tools/mtc-tools docs_smoke --self build/stage2/mtc

# Boba candidate typed-transfer proof
cd /path/to/BobaEngine
BOBA_CANDIDATE_MTC=/path/to/MTLang/tmp/mtc-inspect-candidate \
BOBA_CANDIDATE_COMMIT="$(git -C /path/to/MTLang rev-parse HEAD)" \
python3 tools/typed_json_migration_test.py

# Boba pinned verification (released 0.41.0)
env -u MTC_BIN -u MT_LANG_COMMIT ./tools/verify.sh
```

## Verification results (local)

- Milk Tea focused `json_codec_test`: **6/6 normal and 6/6 `--sanitize`**
  (ASan/LSan, no leaks).
- `tools/bootstrap.sh --fast`: **fixed point holds** (`stage2.c == stage3.c`).
- Full `test/mt`: **248 files / 0 failed**.  `projects/mtc/test`: **29 files /
  0 failed**.
- Conformance **87/87**; strict-types census **0 warnings**; golden CLI
  **285/285 differ=0** (two reviewed `std list` rows); golden diag/lint/format
  **differ=0**; `format_lint` **1002 files clean**; strict refactor guard
  **ok**; `strict_c` compiler self-build under `-Werror` **ok**; split-build
  **full ok**; watch smoke **soak 100 ok**; docs smoke **ok**.
- Boba pinned `env -u MTC_BIN -u MT_LANG_COMMIT ./tools/verify.sh`:
  **verification OK** (runtime 8 / dev 6 / cross 1 / example fixtures 1 each /
  1 each, 0 failed; sanitizer and memory checks clean; M3.5–M4.3 suites and
  demo passed).
- Boba `tools/typed_json_migration_test.py` with candidate compiler SHA-256
  `dc72a36c...`, candidate commit `3fbc16641a7ffd121a37570ff0f9ce9aad5c27bf`:
  **verification OK**, `boba.runtime.typed_transfer` checks clean, **3/3
  normal and 3/3 `--sanitize`** cases, evidence
  `tmp/typed_json_migration_evidence.json` (Boba head `f480f3e4...`).
- No current local failures.  An ad hoc direct `-Werror` build of a probe
  importing the new module hit pre-existing generated-C scalar-initializer
  warnings in `std/json/strict.mt`'s `Result[void, Error].success` returns;
  the repository `strict_c` gate (compiler self-build) passes and Milestone 4
  did not alter `std/json/strict.mt`.

## Skipped checks / limits / hosted status

- Hosted CI was not run (no push/vars setup); no hosted links exist.
- Windows/WASM were not exercised; enum raw conversion assumes little-endian
  storage, matching all supported targets.
- The new module is not yet imported by the compiler project, so the
  compiler `strict_c` gate does not compile it directly (see ad hoc note
  above).  Boba's candidate path uses the staged overlay until a compatible
  compiler release ships `std.json.codec`; pinned 0.41.0 remains the default.

## Before / after example

Before, typed callers manually built/read `strict.Value` objects, copied owned
strings by hand, checked kinds/ranges at each call site and arranged their own
cleanup.  After, a codec carries type/range/policy/ownership rules:

```mt
var person_codec = codec.struct_codec[Person](fields.as_span(),
    codec.default_struct_options()) else as failure: return failure
var person = person_codec.decode_text(
    "{\"name\":\"An\",\"address\":{\"city\":\"Cần Thơ\",\"zip\":900000}}"
) else as failure:
    # failure.kind / failure.path (e.g. "$.address.zip") / failure.message
    return failure
defer: person_codec.release_value(ref_of(person))
```

A missing nested field yields `kind=missing_field`, `path="$.address.zip"`;
partial decode releases already-created owned text/collections, and the
decoded strings remain valid after the input JSON value is released.

## Workaround status and remaining work

- No workaround was removed by Milestone 4; it adds the reusable typed layer.
  Boba's staged candidate overlay and the released 0.41.0 compatibility path
  remain intentionally separate until a compatible compiler release is
  selected by the maintainer.
- Remaining program milestone: Milestone 5 (same-machine baseline vs candidate
  measurements, regression investigation, deterministic checks and final
  handoff).
