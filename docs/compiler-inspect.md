# `mtc inspect` — machine-readable compiler inspection (`mtc.inspect.v1`)

Companion services for symbol lookup, bounded context, impact analysis and
verification are documented in [compiler-services.md](compiler-services.md).

`mtc inspect` type-checks a source file or package using the same loader,
package/dependency resolution, module roots, and target platform as
`mtc check` and `mtc build`, then prints the checked declaration surface as one
deterministic JSON document.  It never lowers to C, links a target executable,
runs user code, reads the human-readable `mtc parse` AST text, or writes to the
project tree (sources, manifests, lockfiles, caches, and generated artifacts are
left untouched).

## Synopsis

```sh
mtc inspect PATH|PACKAGE --format json [--platform linux|windows|wasm|android]
                                    [--locked] [--frozen] [-I PATH]
```

- `PATH` is a `.mt` source file; `PACKAGE` is a directory containing
  `package.toml` (resolved like `mtc build`).  File inputs and packages with an
  explicit `[build] entry` keep entry-anchored semantics: the module graph is
  the entry's transitive import closure with the entry as `root_module`/`entry`.
  Library packages without `[build] entry` first look for the conventional
  umbrella module `<source_root>/<package_name>.mt` (including its platform
  variant); when present it is the entry and keeps the same entry-anchored
  semantics.  When no umbrella module exists (for example `TeaEngine/engine`),
  `inspect` resolves the lexicographically first eligible module under the
  source root as the reported `root_module`/`entry`, but loads and reports the
  full active package module set with the same snapshot loading as `query
  project`/`check` instead of only that module's import graph.  The full set
  follows snapshot active-module selection (including loaded package test
  modules) with generated/snapshot-root helper modules filtered; all package
  module paths and declarations are emitted deterministically while
  `root_module`/`entry` remain the selected primary module.
- `--format json` is the only supported format and may be omitted (default
  `json`).  Any other format is a CLI error.  `--format=json` is accepted.
- `-I DIR` / `--include-path DIR` adds a module root (repeatable).
- `--locked` / `--frozen` use the existing package lock resolution modes;
  `--platform` selects the target platform (package `platform.default` applies
  when omitted).
- Help: `mtc help inspect`, `mtc inspect --help`, and `mtc help --json`
  (machine-readable command index) include the command and usage line.

## Process contract

| Channel / status | Success | Failure |
|---|---|---|
| stdout | exactly one compact JSON object plus a trailing `\n` | empty |
| stderr | empty | one or more diagnostics in the compiler's structured line format |
| exit status | `0` | `1` |

Diagnostics reuse the compiler's checked-program messages and locations, for
example:

```text
error[module/error]: module not found: no.such.module -- missing.mt:1:8
error[sema/error]: duplicate type Dup -- semantic.mt:3:15
error[sema/error]: attribute 'spawn' argument 'count' value 300 is out of range for ubyte -- range.mt:4:7
```

Inspection-local validation diagnostics use the same format with these codes:

- `inspect/attribute` — malformed attribute application (unknown argument,
  duplicate assignment, too many positional arguments, empty name).
- `inspect/attribute-type` — argument value does not match the declared
  attribute parameter type, or a supported parameter type is not inspectable.
- `inspect/attribute-value` — unsupported or non-finite attribute argument
  expression/value (for example an identifier or arithmetic expression where a
  literal is required) or an integer outside the declared parameter's range.
- `inspect/attribute-target` — attribute is not declared for the target kind.
- `inspect/unknown-attribute` — name is neither a declared user attribute nor a
  compiler builtin.

Invalid input never produces a usable partial success document; a failed
inspection leaves stdout empty and exits `1`.

## Top-level document

```json
{
  "schema": "mtc.inspect.v1",
  "compiler": {"version": "...", "commit": "...", "target": "..."},
  "root_module": "...",
  "root": {"module": "...", "path": "..."},
  "external_modules": ["..."],
  "modules": [ ... ]
}
```

- `schema` is exactly `mtc.inspect.v1`.  Consumers reject every other value.
- `compiler.version` is the compiler CLI version
  (`mtc version`, currently `0.51.0`).
- `compiler.commit` is the toolchain identity from `MT_LANG_COMMIT` when set,
  otherwise `"unknown"`.  It is never read from a source-tree path or the
  filesystem.
- `compiler.target` is `linux-x86_64`, `windows-x86_64`, `wasm32`, or
  `android-<abi>` for Android packages (using `android.abi`, default
  `arm64-v8a`; multi-ABI packages join configured ABIs with `+`, e.g.
  `android-arm64-v8a+x86_64`).
- `root_module` is the entry module's resolved logical name; `root.path` is the
  entry's path relative to the path root.
- `external_modules` is the sorted unique list of external modules directly
  imported by included project modules.

The checked example lives at `test/inspect/example.mt` with its checked output
in `test/inspect/example.inspect.json`; `tools/inspect_smoke.sh` replays it and
the CLI error contract.

## Paths, positions, and ranges

- **Path root:** the nearest ancestor directory of the entry file containing
  `package.toml`, otherwise the entry file's directory.  Module `path` values
  are POSIX-style paths relative to that root (dependency modules outside the
  root use relative `../` segments).  Absolute paths are never emitted.
- **Coordinates:** `line` is 1-based; `column` is 1-based UTF-8 byte offset
  within the line; `offset` is a 0-based byte offset from the start of the
  source file.
- **Ranges:** `{"start":{"line","column","offset"},"end":{...}}` are
  half-open: `end` is the position immediately after the last included byte.
- A declaration or field range starts at its declared name token and ends at
  the end of its last non-blank line (excluding newline/CR).  Attribute ranges
  start at the attribute name and end at that line's end.  Import ranges start
  at the imported path and end at the line's end.
- `doc` is the contiguous `##` documentation block immediately above the
  declaration (skipping its attribute lines, as the language attaches docs to
  the next declaration), with `##` and one optional following space stripped
  and lines joined by `\n`; it is `""` when absent.

## Modules, inclusion, and determinism

- **Included project modules:** the root module plus every transitively loaded
  module whose source is not provided by the compiler's standard-library roots
  and is not an implicit prelude module (`std.option`, `std.result`, `std.fmt`).
  Modules are sorted by dotted module name.
- **External modules:** compiler-provided standard modules imported by included
  project modules are listed in `external_modules`; their declarations are not
  expanded.  Type references into them carry `"external": true` and their
  resolved module/qualified identity.
- **Imports:** each included module lists its direct imports sorted by
  `(module, alias, line)` as `{module, alias, external, range}`.  `alias` is
  the bound local name (explicit `as` or the last path segment).
- **Declarations:** preserve source order.  Fields, parameters, enum members,
  variant arms/payloads, attributes, generic parameters, and methods preserve
  authored order.  JSON keys are emitted in a fixed order; there are no
  timestamps, absolute paths, pointer values, or transient compiler IDs.
  Identical inputs and compiler identity produce identical bytes across
  checkout roots.  `tools/inspect_smoke.sh` checks this across two temp roots.

## Declarations

Every declaration object has `kind`, `name`, `qualified_name` (the module
qualified identity, plus nested prefixes for methods/fields), `doc`, `range`,
and `attributes` (validated attribute array; empty when none apply).  Supported
kinds:

- `struct` / `union`: `visibility`, `generics`, `implements` (resolved
  interface references), `fields`, `nested_types`, `events`.
- `field`: `name`, `qualified_name`, `visibility`, structured `type`, `doc`,
  `range`, `attributes`.
- `enum` / `flags`: `backing_type`, `members` with `{name, qualified_name,
  explicit, value, doc, range}`.
- `variant`: `generics`, `arms` with `{name, qualified_name, doc, range,
  payload}` where each payload item is a field object.
- `function`: `flavor` (`milk`/`external`), `visibility`, `is_async`,
  `is_const`, `variadic`, `has_body`, `generics`, `parameters`, `return_type`,
  attributes (`void` is represented as a primitive `void` type).
- `type_alias`: `visibility`, `target` (the alias target type).
- `opaque`: `visibility`, `implements`, `c_name`.
- `interface`: `visibility`, `generics`, `methods` (each with parameter/return
  types, async/method-kind, attributes, range, doc).
- `extending`: `name` (written target), `target`, `methods` (plain/editable/
  static, generics, parameters, return type, attributes, doc, range).
- `event`: `visibility`, `capacity`, `payload_type` (or `null`).
- `const`: `visibility`, `type`, `has_block_body`.
- `var`: `visibility`, `is_external`, `type` (or `null`).
- `attribute`: `visibility`, `targets`, `parameters` (declared attribute
  parameter types).

Imports are represented in the enclosing module's `imports` array, not in
`declarations`.  `static_assert`, raw `link`/`include`/`compiler_flag`
directives, and compile-time `when` blocks are checked by the loader but are
not emitted as declaration objects in v1.

## Type representation

Types are structured objects, never opaque strings, so aliases, generics,
references/pointers, and same-named types from different modules stay
distinct.  Common properties where applicable: `nullable` (bool), `lifetime`
(`"@a"` or `null`), `arguments` (type arguments).

| `kind` | Shape / meaning |
|---|---|
| `primitive` | Builtin scalar/vector names (`int`, `bool`, `float`, `void`, `cstr`, …). `nullable`. |
| `str` | `str` view (`nullable`, `lifetime`). |
| `pointer` | Builtin pointer constructors `ptr`, `const_ptr`, `own` with `name`, `arguments`. |
| `reference` | Builtin reference/view constructors `ref`, `span`, `const_span` with `name`, `arguments`. |
| `generic` | Builtin generic constructors `array`, `str_buffer`, `atomic`, `Task`, `SoA`, `simd` with `name`, `arguments`. |
| `named` | Written named type: `name`, resolved `module`, `qualified_name`, `declaration_kind` (`struct`, `enum`, `type_alias`, … or `null`), `external`, `arguments`. Local names and qualified imported names (`alias.Type`) resolve to the target module. `type_alias` references also carry `alias_target` (resolved recursively up to 8 levels). |
| `type_parameter` / `value_parameter` / `lifetime_parameter` | Reference to an enclosing declaration's generic parameter: `name`, `index`. |
| `function` / `proc` | Callable type: `parameters` (`[{name,type}]`), `return_type`. |
| `dyn` | `interface` (`{name,module,qualified_name,declaration_kind,external,arguments}`). |
| `tuple` | `elements` (type array), `field_names` (array or `null`). |
| `literal_int` | Integer literal type argument (e.g. `array[int, 3]`): `name`, `value`. |

Named references with `module: null` and `qualified_name: null` are not
expected after a successful semantic check; the compiler still emits them as
explicit unresolved named objects instead of dropping data.

## Attribute validation and typed arguments

Every attribute application on inspected declarations and fields is resolved to
either a declared `attribute` in the defining module, a user `attribute`
declared by another loaded project module for a bare selector, an imported
module through its import alias, or a compiler builtin (`packed`, `align`,
`deprecated`, `test`, `expect_fatal`, `panic_handler`, `naked`, `interrupt`,
`section`, `export`, `link_name`, `used`, `no_heap`).  The reserved contract
names `pure` and `no_escape` are recognized for validation but rejected as not
implemented/approved; a user attribute declaration may not claim any reserved
contract name.  `@[no_heap]` is serialized with `builtin: true`, no module or
qualified name, and an empty `arguments` array on valid function/method
targets; inspect validates its metadata and target but does not lower or
certify the contract proof.

Validation rejects unknown attribute names, wrong target kinds, unknown or
duplicate arguments, missing required names, unsupported attribute parameter
types, wrong argument value types, non-finite floats, and non-literal
expressions.  Omitted declared parameters are allowed (matching existing
schema declarations where optional attributes omit unused parameters).

Evaluated arguments are emitted in the attribute parameter declaration order as
an array of typed values:

```json
{
  "name": "boba_component",
  "module": "workshop.schema",
  "qualified_name": "workshop.schema.boba_component",
  "builtin": false,
  "external": false,
  "arguments": [
    {"name": "id", "type": "str", "value": "workshop.station"},
    {"name": "version", "type": "int", "value": 1},
    {"name": "custom_validation", "type": "bool", "value": true}
  ],
  "range": {"start": {"line": 20, "column": 3, "offset": 983}, "end": {"line": 20, "column": 150, "offset": 1130}}
}
```

- `str`/`cstr` values are decoded string literals (escapes resolved by the
  lexer); JSON escapes quotes, backslashes, and control bytes, and leaves valid
  UTF-8 text unchanged.
- Integer arguments use exact decimal JSON numbers (64-bit signed precision is
  preserved; no floating-point conversion).
- Boolean arguments are JSON booleans; float/double arguments use finite
  shortest-round-trip `%.17g` numbers.
- Escape sequences, Unicode documentation/comments, embedded quotes, duplicate
  short declaration names in separate modules, private declarations, aliases,
  generics, references, enums, variants, and packages are covered by
  `projects/mtc/test/inspect_test.mt` and `tools/inspect_smoke.sh`.

## Verification commands

```sh
# focused contract tests (compiler build first)
"$(tools/bootstrap.sh --print-stage0)" build projects/mtc -I . --no-cache -o tmp/mtc-dev
"$(tools/bootstrap.sh --print-stage0)" test projects/mtc/test/inspect_test.mt -I . --timeout 120
tools/inspect_smoke.sh tmp/mtc-dev

# full self-host gates (frozen sources; see AGENTS.md and docs/self-host-plan.md)
tools/bootstrap.sh --fast
tools/gates.sh --areas compiler_core --run
```

The Boba downstream live-inspection acceptance test and candidate toolchain
path are documented in the Boba repository's `docs/compiler_integration.md`,
`docs/toolchain.md`, and `tools/compiler_inspect_test.py`.
