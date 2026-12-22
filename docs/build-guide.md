# Milk Tea Build Guide

This guide documents package manifests, local library dependencies, executable builds, and the current wasm workflow.

## 1. Packages And Entry Points

Milk Tea builds either a single source file or a package directory.

- A source build compiles one `.mt` file directly.
- A package build reads `package.toml` from the target directory.

Create a new package from a starter template with:

```sh
mtc new my-project                 # default app template
mtc new my-lib --template lib
mtc new .                          # empty current directory
mtc init                           # initialize the current directory
mtc new --list [--json]            # discover templates (also `mtc init --list`)
```

Templates are `app` (default: visible `Hello, Milk Tea!`), `empty` (minimal
`return 0`), `lib` (library module, passing test, normalized import), `cli`
(argument parsing, help, success/error exit codes), and `game2d` (Raylib
Lantern Walk with pure logic tests and an optional `MT_GAME2D_SMOKE_FRAMES`
bounded-frame hook). Generation is offline and deterministic: no dependency
downloads, Git initialization, or machine-specific lockfiles are created.

The directory basename is resolved after lexical path normalization (`.`,
trailing separators, nested/absolute paths) and normalized to a snake_case
identifier for `package.name`; invalid identifiers, reserved keywords, unknown
templates/options, and normalization collisions are rejected before any file
is touched. Template files use exclusive creation. Existing nonempty `new`
targets and existing empty directories are handled separately: `new` refuses a
nonempty directory, allows an existing empty directory, and `init` preserves
unrelated files while refusing colliding target files. Any failure rolls back
only files/directories created by that invocation and leaves existing
directories (and their sentinel files) intact. `MTC_SCAFFOLD_FAIL_AFTER=N` is a
test-only fault-injection hook used by the native rollback tests. Quiet mode
(`mtc -q new ...`) suppresses creation and next-step text.

The scaffold uses an explicit `build.entry = "src/main.mt"`, normalizes the
directory basename to snake_case for `package.name`, and writes
`package.source_root = "src"` explicitly so imports resolve from `src/`
without requiring a `src.` prefix. For example, both `mtc new my-project` and
`mtc new MyProject` generate `package.name = "my_project"` with the default
`app` template.

Minimal package example:

```toml
[package]
name = "game_engine"
version = "0.1.0"
source_root = "src"

[profile]
default = "debug"

[platform]
default = "wasm"

[build]
entry = "src/main.mt"
assets = "assets"
html_template = "web/shell.html"
```

Relevant build keys:

- `package.kind`: optional package kind. The default is `application`. Use `library` for reusable source packages.
- `package.source_root`: optional module root for the package. When a package contains a `src/` directory, the default is `src`; otherwise the default is the package root.
- Module identity inside a package is inferred relative to `package.source_root`, so `src/main.mt` is module `main` and `src/game/player.mt` is module `game.player`.
- `build.entry`: entry source file, relative to the package root.
- `build.output`: optional explicit output path.
- `build.assets`: optional runtime asset path or array of paths. Each entry may be a file or directory. wasm builds preload each entry into the virtual filesystem; Android builds pack each entry into the APK's `assets/`; native builds either stage each entry beside the executable or pack them into `assets.mtpack` for bundle/archive outputs.
- `build.html_template`: optional HTML shell template for wasm builds.
- `build.freestanding`: optional boolean. When `true`, native builds compile and link without a hosted C runtime (`-ffreestanding -fno-builtin -fno-stack-protector -fno-pie -fno-pic -fno-asynchronous-unwind-tables`, and `-nostdlib -nostartfiles -no-pie` at link).
- `build.target`: optional target triple/profile. `x86_64-unknown-none` is a bare-metal freestanding x86_64 profile; it implies `freestanding` and adds kernel-safe defaults such as `-mno-red-zone`.
- `build.linker_script`: optional path to a linker script (resolved relative to the package root and passed as `-Wl,-T,<path>`).
- `build.sources`: optional path or array of paths to extra `.c`/`.S` (or other C-compiler input) files compiled and linked alongside the generated C. These are the first-class replacement for passing precompiled objects through `compiler_flag`.
- `build.compiler_flags`: optional string or array of extra C compiler/linker flags. Flags starting with `-L`, `-l`, or `-Wl,` are treated as link-only; all others are passed to every compile and to the link.
- `profile.default`: default profile when the CLI does not receive `--profile`.
- `platform.default`: default platform when the CLI does not receive `--platform`.

Strict assignability is on by default; `--permissive-types` disables it for
`check`, `build`, and `run`. `--strict-inference` additionally rejects
unannotated if/match branch types that unify only through the permissive
assignability fallback; it is off by default.

Packages default to `build.entry = "src/main.mt"` when that file exists. Library packages do not have an executable entry point.

### 1.1 Platform-specific source file variants

Milk Tea supports platform-specific full-file replacements for ordinary source files.

Canonical filename forms are:

- shared file: `name.mt`
- Linux variant: `name.linux.mt`
- Windows variant: `name.windows.mt`
- wasm variant: `name.wasm.mt`

Resolution is deterministic:

1. choose the active target platform from `--platform`, otherwise `platform.default`, otherwise the host platform
2. when resolving `name.mt`, prefer `name.<platform>.mt`
3. fall back to `name.mt` when the platform-specific file does not exist

This applies to both imports and package entry files. For example, if `build.entry = "src/main.mt"` and the active target is `windows`, Milk Tea first tries `src/main.windows.mt` and falls back to `src/main.mt`.

Imports keep the ordinary logical module name:

```mt
import tetris.rules.scoring as scoring
```

The importer never spells the platform in the import path. `tetris.rules.scoring` may resolve to either `tetris/rules/scoring.mt` or `tetris/rules/scoring.<platform>.mt` depending on the active target.

Only the canonical suffixes `linux`, `windows`, and `wasm` are valid in source filenames. CLI and manifest aliases such as `web` and `browser` still normalize to `wasm`, but source files should use `*.wasm.mt`.

If you directly target a suffixed source file such as `src/main.windows.mt`, that file pins the target platform. Passing a conflicting explicit platform is an error.

Directory checking expands to platform-compatible `.mt` files: `mtc check .`
skips `*.windows.mt`/`*.wasm.mt` when the active platform is Linux, while an
explicitly named incompatible file still reports the platform-pin error.

## 2. Library Packages, Version Requirements, And Dependency Commands

Milk Tea packages can now depend on local reusable source packages.

Library package example:

```toml
[package]
name = "tetris.pieces"
version = "0.1.0"
kind = "library"
source_root = "src"
```

Application package with local dependencies:

```toml
[package]
name = "tetris"
version = "0.1.0"

[build]
entry = "src/main.mt"

[dependencies]
"tetris.pieces" = { path = "packages/tetris_pieces", version = "0.1.0" }
"tetris.rules" = { path = "packages/tetris_rules", version = "0.1.0" }
```

Application package with a pinned git dependency:

```toml
[package]
name = "tetris"
version = "0.1.0"

[dependencies]
"teefan.ui" = { git = "https://example.invalid/teefan/ui.git", rev = "deadbeef", subdir = "packages/ui" }
```

Application package with an exact registry dependency:

```toml
[package]
name = "tetris"
version = "0.1.0"

[dependencies]
"teefan.ui" = "1.2.3"
```

Application package with a ranged registry dependency:

```toml
[package]
name = "tetris"
version = "0.1.0"

[dependencies]
"teefan.ui" = "^1.2.3"
```

Dependency paths are resolved relative to the depending package root.

Supported version requirement forms:

- exact: `1.2.3`
- lower bound: `>=1.2.3`
- upper bound: `<2.0.0`
- compatible release: `^1.2.3`
- patch-compatible release: `~1.2.3`
- conjunctions: `>=1.2.3, <2.0.0`

For local `path` dependencies, `version = "..."` is optional. When present, the depending manifest records the expected local package version and resolution fails if the target package's `package.version` does not satisfy that requirement.

Imported modules keep normal Milk Tea syntax:

```milk-tea
import tetris.pieces.defs as pieces
import tetris.rules.scoring as scoring
```

Current scope:

- local `path` dependencies, optional versioned `path` dependencies, pinned git dependencies (`git`, `rev`, optional `subdir`), and exact or ranged registry dependencies are supported in dependency-management flows
- exact registry versions behave like fixed source identities in dependency-management and locked flows
- ranged registry dependencies are now solved per dependency instance, so different transitive paths may resolve the same package namespace to different registry versions when required
- dependency source roots are resolved recursively
- packages can import their own modules, `std`, and declared direct dependencies only
- transitive dependency packages are loaded for dependent packages, but they are not directly importable from the root application unless declared there too
- package dependency cycles are rejected during graph construction
- deterministic `package.lock` generation is supported for package-instance-aware graphs, including duplicate registry package namespaces
- `deps tree`, `deps lock`, `deps add`, `deps remove`, `deps update`, and `deps fetch` are explicit dependency-management commands; commands that need git or registry sources may materialize them into the shared source cache while reading manifests
- build, check, run, and live LSP dependency resolution stay fetch-free; git or registry manifests are meant to flow through `deps lock` plus `--locked` or `--frozen`, while live direct resolution continues to reject cache-backed dependencies
- local registry publish and fetch flows now exist, and `$MILK_TEA_PACKAGE_REGISTRY_UPSTREAM` may point either to another filesystem registry root or to a static HTTP mirror of the same published registry layout; `deps lock`, `deps update`, and `deps fetch` may sync missing registry versions from it

Inspect the current local package graph with:

```sh
mtc deps tree path/to/package
```

When run inside a package directory, `mtc deps tree` defaults to the current directory.

When pinned git or exact registry dependencies are present, `mtc deps tree` may materialize them into the shared source cache so it can read their manifests.

Add or update a dependency in `package.toml` and refresh `package.lock` with:

```sh
mtc deps add path/to/package teefan.ui@^1.2.3
mtc deps add path/to/package tetris.rules --path packages/tetris_rules --version 0.1.0
mtc deps add path/to/package teefan.ui --git https://example.invalid/teefan/ui.git --rev deadbeef --subdir packages/ui
```

Remove a dependency and refresh `package.lock` with:

```sh
mtc deps remove path/to/package teefan.ui
```

Re-resolve the current manifest and refresh `package.lock` with:

```sh
mtc deps update path/to/package
mtc deps update path/to/package teefan.ui
```

`deps update` keeps the manifest requirements unchanged and picks the newest available versions that still satisfy them under the current instance-aware registry solver.

When you pass one or more package names, `deps update` updates those packages and their currently locked transitive package-instance closure while keeping unrelated locked registry instances pinned to their existing versions.

Named selective updates require a current `package.lock` that still matches the current manifest, because that locked graph defines which transitive packages are allowed to move. If the lockfile is missing or stale, run plain `mtc deps update path/to/package` or `mtc deps lock path/to/package` first.

When `$MILK_TEA_PACKAGE_REGISTRY_UPSTREAM` is configured, `deps update` may also adopt a newer matching registry version from that upstream mirror and sync it into the local registry before materializing the shared source cache.

Publish a versioned package into the local registry store with:

```sh
mtc deps publish path/to/package
mtc deps publish path/to/package --upstream
```

Publishing rules:

- the package must declare `package.version`
- publishing is immutable; an existing `name + version` cannot be overwritten
- the local registry root is `$MILK_TEA_PACKAGE_REGISTRY` when set, otherwise `$XDG_DATA_HOME/milk_tea/registry` or `~/.local/share/milk_tea/registry`
- `--upstream` publishes into `$MILK_TEA_PACKAGE_REGISTRY_UPSTREAM` instead, when configured
- publishing still requires a filesystem registry root; HTTP upstreams are read-only static mirrors
- the static HTTP mirror contract is the published registry layout plus `packages/<name>/versions.txt` and `packages/<name>/<version>.tar.gz`, so any ordinary static file server can host it

Materialize any cache-backed sources referenced by the current `package.lock` with:

```sh
mtc deps fetch path/to/package
```

Current `deps fetch` scope:

- it reads `package.lock` explicitly instead of fetching during `check`, `build`, `run`, or LSP requests
- it is currently meaningful only for cache-backed sources recorded in `package.lock`
- git sources can be materialized into the shared source cache
- registry lock entries are materialized from the local registry store into the shared source cache, and may first be mirrored from `$MILK_TEA_PACKAGE_REGISTRY_UPSTREAM` when that exact version is missing locally
- path-only lockfiles report that there are no cache-backed sources to materialize

Write the current resolved local package graph to `package.lock` with:

```sh
mtc deps lock path/to/package
```

When run inside a package directory, `mtc deps lock` also defaults to the current directory.

Verify that the checked-in lockfile is current with:

```sh
mtc deps lock path/to/package --check
```

`--check` exits with status `0` when `package.lock` is current, and `1` when it is missing or out of date.

For pinned git or registry dependencies, `mtc deps lock` and `mtc deps lock --check` may materialize cache-backed package sources while recomputing the expected graph. Registry dependencies may also mirror missing versions from `$MILK_TEA_PACKAGE_REGISTRY_UPSTREAM` into the local registry first.

The current lockfile records:

- schema version 3
- the root package name
- the root package instance id used to identify the root node inside the locked graph
- each resolved package's name, kind, version when present, stable package instance id, portable manifest path and source root, source kind, source identity fields (`source_path` for path dependencies, `git_url` and `git_rev` plus optional `git_subdir` for git dependencies, `registry_package` and `registry_version` for registry dependencies), direct dependency names for readability, and dependency edges by package instance id

Relative local dependency paths are stored relative to the root manifest/lock
root (including transitive and nested packages), and package instance IDs are
derived from those portable paths. Identical projects in different directories
therefore generate identical lockfiles, a moved checkout resolves its own
local sources, and simultaneous clones stay isolated instead of reading a
stale absolute path. A dependency whose manifest explicitly declared an
absolute `path` keeps that exact absolute path and identity. Pinned git
revisions and registry versions are preserved unchanged.

Legacy schema 1/2 lockfiles stored absolute paths and are rejected with a
precise migration message; regenerate them with `mtc deps lock <package>`
(remote git/registry pins are re-resolved from `package.toml`). `--frozen` and
`--locked` never rewrite the lockfile. The lockfile is generated
deterministically from local `path` dependencies, pinned git dependencies, and
solved registry dependencies; cache-backed dependency-management commands may
refresh the shared source cache while resolving manifests.

`mtc check` resolves the package dependency graph and platform default for
each input operand, sharing the same graph/source-root/platform rules as
`build` and `inspect`. It accepts `--platform linux|windows|wasm|android` to override
the package default, respects `-I` include paths and `--locked`/`--frozen`,
and still works for raw files and arbitrary directories. At a package root,
`check`, `lint`, `format --check`, `inspect`, `watch`, and `assets` default to
the package directory (`check .` is unnecessary). To check test files or
additional sources beyond the main entry, name them explicitly (`mtc check .`
already expands directories to all compatible `.mt` files, including tests; use
`mtc check src/main.mt tests/foo_test.mt` for selected files). Type checking a
platform does not claim executable support for that platform: Windows/browser
execution still requires their build/runtime toolchains.

You can opt into locked dependency resolution for the current compiler path with:

```sh
mtc lint path/to/file.mt --locked
mtc check path/to/file.mt --locked
mtc build path/to/package --locked
mtc run path/to/package --locked
```

You can make those commands strict with `--frozen`, which implies `--locked` and fails when `package.lock` is missing or stale:

```sh
mtc lint path/to/file.mt --frozen
mtc check path/to/file.mt --frozen
mtc build path/to/package --frozen
mtc run path/to/package --frozen
```

Current locked-resolution scope:

- it uses `package.lock` for dependency graph resolution and direct dependency checks
- it resolves package imports through the exact locked dependency edge, so `package.lock` can represent transitive duplicate package namespaces safely at analysis time
- `--frozen` requires a current `package.lock` before compilation starts
- `lint` uses the locked graph for sema-backed lint rules and fix-mode semantic assistance
- the VS Code LSP supports `milkTea.lsp.dependencyResolution = auto|live|locked|frozen`, with `auto` using the lockfile when it is current and `frozen` surfacing stale-lock diagnostics in the editor
- it still reads the root package manifest for build settings such as `build.entry`, output configuration, runtime assets, and HTML templates
- it currently applies to path dependencies and cache-backed git or registry lock entries

Current duplicate-version behavior:

- `package.lock`, locked compiler/LSP flows, live local-path package graphs, exact registry identities, and ranged registry dependencies all resolve imports through package instances instead of flat root order, so transitive duplicate package namespaces are safe once the graph is resolved
- direct duplicate dependency namespaces inside a single package manifest are still invalid, because Milk Tea imports target package namespaces rather than dependency aliases

Planned registry and source-cache model:

- dependency resolution should stay split in two phases: first resolve a dependency spec to a local package root, then build the package graph from that local source tree
- the current code now already follows that shape internally: `PackageSourceResolver` resolves a dependency into a local source plus lockfile metadata, and `PackageGraph` only consumes the resolved local package tree
- cache-backed dependencies should resolve into an immutable source cache keyed by the exact resolved source identity, such as package name plus exact version or git URL plus commit hash
- the local registry store is now one concrete source of those identities; an optional upstream filesystem registry or static HTTP mirror can feed into it today without changing locked compiler behavior
- the current cache root model is `$XDG_CACHE_HOME/milk_tea/package_sources` when `XDG_CACHE_HOME` is set, otherwise `~/.cache/milk_tea/package_sources`; path dependencies bypass that shared cache
- cache-backed identities now also map to a deterministic materialized package root under that cache; git package roots append the configured `git_subdir`, while local path dependencies still bypass cache materialization entirely
- locked loading now expects cache-backed entries to be materialized already; if the cached `package.toml` is missing, loading fails fast instead of silently constructing unusable package roots
- `package.lock` should record that exact resolved source identity so `--locked` and `--frozen` can rebuild the graph from cached sources without re-solving or re-fetching
- compiler and LSP analysis should keep operating on local source roots only; fetch, update, and cache-population behavior should stay in explicit tooling commands instead of being hidden inside `check`, `build`, or editor requests

## 2.1 Watch Mode, Output And CLI Behavior

`mtc watch [PATH] [--run [--restart]] [--interval MS] [BUILD OPTIONS]` polls
source files, `-I` include roots, and configured package assets (default
500 ms; package root defaults to `.`). Snapshots are taken before the first
build and again after every build, so edits made during a long-running child
or during a rebuild are observed and the build loop stabilizes before a child
is replaced. Builds compile to a temporary output and switch to the final
binary only on success; default raw-file executables and matching
`.mtdbg.json` debug maps live under `<source-dir>/build/<stem>`, while package
defaults use the normal package `build/bin/<platform>/<profile>/<name>` path.
Android and wasm defaults include their artifact extension (`.apk`/`.html`); an
Android watch builds through a sibling `.watch-tmp.apk` path and moves the
`.apk` and `.apk.idsig` sidecars into place, while `watch --run` is rejected for
Android. An explicit `-o` is honored.

`--run` streams the supervised child's stdout/stderr. A failed rebuild leaves
the previous child alive. Plain `--run` keeps the running child and starts the
new binary after it exits; `--run --restart` stops and reaps the managed child
before starting each new successful build. SIGINT/SIGTERM stop/reap the child
and remove temporary watch artifacts. Build chatter (`built ...`, `split: ...`,
`watch: ready`, `watch: cache ...`, rebuild notices) goes to stderr; application
stdout is byte-for-byte identical on cold and cached `mtc run` executions.
Diagnostic failures are routed to stderr consistently.

The command/help/completion surface shares `cli_help` metadata: `help`,
`help --json`, nested help (`deps add --help`, `toolchain doctor --help`), and
Bash/Zsh/Fish completions agree and include `inspect`, `new`, and `init`.
Unknown commands/topics/options fail concisely with a relevant usage hint.

## 3. Build Commands

Build a source file:

```sh
mtc build path/to/app.mt
```

Build a package:

```sh
mtc build path/to/package
```

Run a source file or package:

```sh
mtc run path/to/package
```

Common options:

- `--profile debug|release`
- `--platform linux|windows|wasm|android`
- `--cc COMPILER`
- `-o OUTPUT`
- `--keep-c PATH` — write generated C to `PATH`: a module unit tree (`unit_<n>.c` files) in the default object mode, or one monolithic C file when combined with `--single-file`.
- `--target TARGET` — select a target profile; currently `x86_64-unknown-none` (implies freestanding, adds `-mno-red-zone`)
- `--freestanding` — compile and link without a hosted C runtime (implies `-ffreestanding -fno-builtin -nostdlib -nostartfiles -no-pie`; rejected for wasm)
- `--linker-script PATH` — link with a custom linker script (overrides `build.linker_script` from `package.toml`)
- `--split` — cc-style module compilation and the **default for native and WASM builds**: emit one self-contained C translation unit per owning module (root module first, with each unit carrying only its closed set of referenced declarations/types), compile each unit to its own object (`emcc -c` for wasm), and link them together (or archive the objects for `--kind static`).  There is no generated shared `mtc.h` or global `data.c`: attributed constants/globals and exported library data are defined once in their owning unit and declared `extern` in consumers.  Each module also has a serialized `.mti` interface (ABI signatures, computed sizes/alignments/field offsets including concrete generic/prelude-variant layouts and opaque pointer fields, constants, direct dependency hashes, and retained generic/comptime bodies; ordinary runtime bodies are stubbed).  Interfaces are written atomically under `<cache root>/interfaces/<module>-<module-path-hash>.mti` (path-qualified so identically named modules in different projects do not collide); the header records compiler identity, target platform, resolved path, source hash, digest, and direct dependency digests plus source hashes, all validated before reuse. Interfaces drive independent per-module lowering (each module is lowered against interface analyses of the other modules rather than one shared lowered context), and their digests invalidate only dependent frontend analyses when the visible interface changes.  On cache-enabled builds a fresh process loads unchanged dependency modules from `.mti` declarations instead of parsing/checking full source bodies (modules that legitimately have no translation unit, such as generic-only prelude modules, get empty unit-cache markers so they do not force a reload, while an interface-loaded module that newly produces a unit retries from full sources); generated per-module C unit sources are persisted under `<cache root>/unit-sources/` and reused when the module context key matches, while new/changed units are validated against cached external symbol sets (falling back to a full rebuild if a new cross-module specialization or synthetic would collide).  `--jobs N` bounds parallel compilation (default: CPU count, up to 8), and the per-TU object cache reuses unchanged units unless `--no-cache` is given.  Cache keys are each unit's own generated source plus shared compiler/flags/platform/sanitizer metadata and a content fingerprint of included local C headers (so header edits and platform switches invalidate binaries and objects), so an unrelated module edit does not recompile dependents; cached object lookups use a recorded (size, mtime) stamp and verify content hashes when it changes.  Library builds (`--kind static|shared`) retain every `public` function, constant, and variable; shared builds give private helpers hidden visibility so only the public/`@[export]` API is dynamically exported.
- `--single-file` — compile one monolithic C translation unit (reference/debug/fixed-point mode).  This is the mode that uses the finished-binary program cache and is passed explicitly by the bootstrap fixed-point stages.
- `--explain` — print a per-unit build/cache plan to stdout without changing the build.  Split builds emit `plan: mode=split kind=... runtime=on|off unit-cache=on|off object-cache=on|off`, one `plan: unit <module> frontend=mti|source lowering=interface|full unit-c=hit|miss object=hit|miss` line per emitted module unit, an optional `plan: runtime object=hit|miss` line when `--shared-runtime` is active, and `plan: totals objects=... reused=... compiled=...`; single-file builds emit `plan: mode=single-file kind=... binary-cache=hit|miss|off`.  `mtc watch --explain` prints the plan for each rebuild.  Lines describe the final successful attempt (a discarded incremental validation retry is not reported) and print even under `--quiet`.
- `--shared-runtime` — object-mode only; emit the shared runtime helpers once in a generated `runtime.c` / shared runtime object and have module units reference them as external functions instead of duplicating them.  Deduplicated families are core fatal/index/concat, string slicing (`mt_str_slice`), format-string helpers (`mt_format_*`), async memory (`mt_async_alloc`/`mt_async_free`), builtin callbacks, foreign-cstr temporaries, entry-argv helpers, string equality (`mt_str_equal`), and parallel/task helpers (`mt_parallel_for`, `mt_spawn_all`, `mt_detach_run`, `mt_detach_join`; cached units record their parallel-helper requirement so runtime/link flags stay valid).  Type-specialized helpers (span-slice and struct/variant equality/checked-index helpers) remain unit-local inline helpers.  Works for native and wasm object builds; not supported with `--single-file` or freestanding builds.
- `--no-cache` — skip the build cache and interface-cache reads, force a full rebuild from source
- `--bundle` for native package builds when you want a distributable app directory instead of a bare executable
- `--archive` for native package builds when you also want a `.tar.gz` archive of the bundle; this implies `--bundle`
- `--aab` for Android builds when you want a signed `.aab` Android App Bundle instead of an APK

Debug profile builds enable runtime debug guards:

- Loops get an iteration-limit guard that calls `mt_fatal` when a synchronous loop exceeds 50,000,000 iterations (a hang detector).
- Every unconditionally-evaluated raw pointer dereference — pointer field access, pointer indexing, and `read(ptr)` in `unsafe` — is preceded by a null trap that calls `mt_fatal("null pointer dereferenced in <function>")` instead of segfaulting. This catches a NULL that crossed a non-nullable FFI declaration at the source line. Derefs guarded only by flow (inside `and`/`or` right sides or `?:` branches) and `ref[T]` receivers are not trapped: conditional derefs may never execute, and refs are non-null by the type system.

The wasm platform also accepts the aliases `web`, `html5`, and `browser`.

### Freestanding OS / kernel builds

For a kernel or bare-metal image, put the build settings in `package.toml`
instead of smuggling flags and precompiled shim objects through
`compiler_flag`:

```toml
[package]
name = "myos"
source_root = "src"

[build]
entry = "src/main.mt"
target = "x86_64-unknown-none"
linker_script = "linker.ld"
sources = ["boot.S"]
compiler_flags = ["-mgeneral-regs-only"]
```

With this configuration `mtc build . --profile release --cc clang` (or
`--target x86_64-unknown-none` to override the manifest) :

- emits generated C that uses only freestanding headers (`<stdbool.h>`,
  `<stdint.h>`, `<stddef.h>`) unless hosted helpers (format strings, stdio
  bindings, etc.) are actually used;
- compiles `src/main.mt` and each entry of `build.sources` with `-ffreestanding -fno-builtin -fno-stack-protector -fno-pie -fno-pic -fno-asynchronous-unwind-tables` plus target defaults (`-mno-red-zone` for `x86_64-unknown-none`), and links with `-nostdlib -nostartfiles -no-pie -Wl,-T,<linker_script>`;
- works the same way with `--split` (the split link compiles the extra sources
  too); module interfaces carry `@[section]`/`@[align]`/`@[link_name]` and
  external declarations for cross-module lowering;
- does not require a hosted C `main`: freestanding executable builds may enter
  from boot assembly through `@[link_name("...")]`/`@[export]` symbols instead
  (hosted builds still require the usual `main` entrypoint).

A freestanding kernel does not need a package-local C runtime shim.  Import
`std.rt` for the standard C ABI memory symbols (`memcpy`, `memmove`, `memset`,
`memcmp`, `strlen`) implemented in Milk Tea, and import `std.arch.x86_64` for
x86_64 privileged helpers (port I/O, `cli`/`sti`/`hlt`, `lidt`/`lgdt`/`ltr`,
IDT installation, CR3/MSR access, and `rdtsc`).  Export the boot entry with
`@[link_name("kernel_main")]` (or export helpers with `@[export]` so assembly
can reference their module-prefixed C names).  If no `@[panic_handler]` is
declared, freestanding builds emit a trap-only `mt_fatal` that references no
libc symbols; a custom handler still lets you log a message:

```mt
import std.arch.x86_64 as x86
import std.rt as rt

@[panic_handler]
function kernel_panic(message: str) -> void:
    while true:
        x86.halt()

@[link_name("kernel_main")]
function kmain() -> void:
    let _ = rt.memcpy(...)
    while true:
        x86.halt()
```

Use `@[panic_handler]` on one top-level `function name(message: str) -> void`
so bounds checks and generated `mt_fatal` helpers call your handler and trap
instead of referencing libc `stderr`/`abort`. Use `asm("...")` or an
`asm(<<-ASM ... ASM)` heredoc (editor-highlighted as x86 assembly) for short
privileged instructions, and `@[naked]`/`@[interrupt]`/`@[section("...")]`/
`@[align(N)]` to shape entry and interrupt stubs:

```mt
@[panic_handler]
function kernel_panic(message: str) -> void:
    while true:
        unsafe: asm("hlt")

@[naked]
@[section(".text.stub")]
@[align(16)]
function isr_stub() -> void:
    unsafe: asm(<<-ASM
        iretq
    ASM
    )
```

`%` is a literal register prefix in the template (`%eax`, `%cr3`, ...); the
backend escapes it for C extended inline asm.  For a normal (non-naked)
function, use `@[section]`/`@[align]` only for placement and let the compiler
emit the prologue/epilogue — putting `ret`/`iretq` in `asm` is for `@[naked]`
functions.

Module-level `var` and `const` declarations accept the same placement/export
attributes: `@[section("name")]`, `@[align(N)]`, `@[used]`, `@[export]`, and
`@[link_name("name")]`.  This lets page tables, stacks, IDT/GDT tables, and
other boot data live in named/aligned sections and survive optimization even
when only assembly or a linker symbol references them.  `@[link_name]` on
data keeps the internal module-qualified C definition and emits a global alias
for the exact symbol; `@[export]` exposes the module-prefixed symbol directly.
In object-mode builds, attributed constants and exported library constants are
declared `extern` in consumer units and defined once in their owning module
unit.

```mt
# C-owned boot data referenced by boot.S through exact symbol aliases.
@[section(".bss.page_tables")]
@[align(4096)]
@[link_name("boot_page_tables")]
var boot_page_tables: array[ulong, 2048]

@[used]
@[section(".rodata.keep")]
@[align(32)]
const kept_marker: uint = 0xCAFE1234

# Read/write an external C global or linker-script symbol (bare name or map).
external var asm_boot_magic: ulong
external var ro_keep_start: uint = c"__rodata_keep_start"

@[link_name("kernel_main")]
function kmain() -> void:
    asm_boot_magic = 7
    let addr = reinterpret[ptr_uint](ptr_of(ro_keep_start))
    let _ = addr
```

`external var name: T` (with optional `= c"symbol"` or identifier mapping)
declares an ordinary-module external global or linker symbol; generated C gets
an `extern` prototype and references use the bare/mapped symbol.  Linker
symbols are addresses, so take `ptr_of(symbol)` (or `const_ptr_of`) rather than
reading the object itself.

x86_64 notes: `x86_64-unknown-none` adds `-mno-red-zone`; you can still add
extra flags via `build.compiler_flags`.  `@[interrupt]` handlers must follow
the C compiler's x86 interrupt ABI (for example
`function timer_isr(frame: ptr[void]) -> void`); compile them with
`-mgeneral-regs-only` in `build.compiler_flags` (required by GCC and also
silences Clang's `-Wexcessive-regsave` when a handler makes calls).
`build.sources` still supports extra `.c`/`.S` files for boot assembly or
legacy shims; with `std.rt` and `std.arch.x86_64`, a typical PC kernel package
only needs its `boot.S` entry trampoline.

QEMU's `-kernel` Multiboot loader accepts only ELF32/`EM_386`, while the native
build emits ELF64.  To boot a 64-bit kernel directly under QEMU, add a 32-bit
`.code32` entry stub in `build.sources` that builds identity page tables,
enables PAE/long mode, and jumps to a `.code64` label that calls the exported
entry symbol, then convert the linked ELF64 with
`objcopy -O elf32-i386 kernel.elf kernel32.elf` before passing it to
`qemu-system-x86_64 -kernel kernel32.elf` (or boot the ELF64 via GRUB2
instead).  The repository's `test/os/qemu-kernel` fixture is a complete
shimless example: boot.S enters long mode using Milk Tea-owned page tables and
stack, and `tools/qemu_os_smoke.sh` builds it for GCC or Clang (including
`--split`/debug profiles) and checks `BOOT` / `TESTS OK` over COM1.

For editor tooling, the Milk Tea VS Code extension also accepts `milkTea.lsp.platform = auto|linux|windows|wasm|android`.

- `auto`: use the open file suffix when present, otherwise the owning package default platform, otherwise the host platform
- `linux|windows|wasm|android`: force that platform for platform-specific import resolution in the language server

## 4. Output Paths

Default package output paths are:

```text
build/bin/<platform>/<profile>/<package-name>
```

Default native bundle output paths are:

```text
build/dist/<platform>/<profile>/<package-name>/
```

The bundle directory contains the entry executable named after the package plus an `assets.mtpack` file when `build.assets` is configured.

When `--archive` is enabled, Milk Tea also writes a sibling archive file:

```text
build/dist/<platform>/<profile>/<package-name>.tar.gz
```

Platform-specific extensions are added automatically:

- Linux: no extension
- Windows: `.exe`
- wasm: `.html`
- android: `.apk`, or `.aab` when `--aab` or `[android] format = "aab"` selects an App Bundle

For direct source builds, the default output is the source path without `.mt`, except wasm builds (a sibling `.html` file) and android builds (a sibling `.apk` or `.aab` file). Package Android builds default to `build/bin/android/<profile>/<name>.apk`, or `.aab` when `format = "aab"`.

When you pass `mtc build --bundle` or `mtc build --archive` for a native package build, `-o OUTPUT` becomes the bundle directory path instead of the executable file path.

For wasm outputs:

- if the explicit output path has no extension, Milk Tea appends `.html`
- if the explicit output path has an extension, it must be `.html`

When targeting wasm, Milk Tea emits an Emscripten bundle next to the HTML entry point. The normal outputs are:

- `<name>.html`
- `<name>.js`
- `<name>.wasm`
- `<name>.data` when `build.assets` is used

For android outputs:

- the explicit output path must end with `.apk` or `.aab`, or an extensionless path gets the default extension (`.aab` with `--aab` or `[android] format = "aab"`, otherwise `.apk`); an explicit extension overrides the manifest `format`, while `--aab` with an explicit `.apk` path is rejected
- a multi-ABI APK contains one `lib/<abi>/libmtapp.so` per configured ABI, the compiled manifest, a generated launcher icon, and `classes.dex` with the console or native platform shell (the native shell is a thin `NativeShellActivity` subclass of `android.app.NativeActivity`)
- an Android App Bundle contains `BundleConfig.pb`, `base/manifest/AndroidManifest.xml` (protobuf XML from `aapt2 link --proto-format`), `base/resources.pb`, `base/res/...`, `base/dex/classes.dex`, `base/assets/...`, and `base/lib/<abi>/libmtapp.so` for every configured ABI
- `build.assets` entries are packed into `assets/`; console shells extract them into the app's private files directory on launch, while raylib's Android `fopen` wrapper reads them directly from the APK

### Android builds (console + raylib NativeActivity APK)

`mtc build --platform android` compiles the program with the Android NDK
(`aarch64-linux-android<min_sdk>-clang` for `arm64-v8a`, or
`x86_64-linux-android<min_sdk>-clang` for `x86_64`), links one `libmtapp.so`
per configured ABI with a JNI shim, and packages a signed APK or signed
Android App Bundle (debug key by default, or a configured release key) using
the Android SDK build-tools (`aapt2`, `d8`, `zipalign`, `apksigner`) and JDK
tools (`javac`, `jar`, `jarsigner`) directly, without Gradle.

Prerequisites:

- Linux x86_64/aarch64 or macOS x86_64/arm64 host; Windows hosts are not
  supported for Android builds yet (the NDK host prebuilt lookup rejects them
  with an explicit diagnostic).
- Android SDK with `build-tools` **>= 35.0.0** (required for `zipalign -P 16`),
  a matching `platforms/android-<target_sdk>` (`android.jar`), and
  `platform-tools` (`adb`); set `ANDROID_HOME` (or `ANDROID_SDK_ROOT`).
- Android NDK under `$ANDROID_HOME/ndk/<version>` (or set `ANDROID_NDK_HOME` /
  `ANDROID_NDK_ROOT` / `ANDROID_NDK`).
- JDK (`javac`, `keytool`, `jar`, `jarsigner`); when `JAVA_HOME` is set its
  `bin` directory is preferred for the JDK tools and the build-tools launchers.
- `zip` on `PATH` for the final APK / App Bundle payload step.

Optional `[android]` package settings:

```toml
[android]
package = "com.example.myapp"   # default: com.mtlang.<sanitized package name>
label = "My App"                # default: package name
min_sdk = 28                    # default 28 (libuv requires >= 28), minimum 21
target_sdk = 36                 # default 36
version_code = 1                # default 1
version_name = "1.0"            # default "1.0"
abi = "arm64-v8a"               # arm64-v8a (default) | x86_64 (emulator)
# abi = ["arm64-v8a", "x86_64"] # multi-ABI APK/AAB; string or array, duplicates deduplicated
format = "apk"                  # apk (default) | aab; also selectable with --aab or .aab output
orientation = "unspecified"     # unspecified (default) | portrait | landscape | sensor |
                                # sensorLandscape | sensorPortrait | reverseLandscape |
                                # reversePortrait | fullSensor | user | userPortrait |
                                # userLandscape | behind | nosensor | locked
activity = "auto"               # auto | console | native (default: auto)
permissions = ["VIBRATE"]       # extra manifest permissions; bare names get android.permission.
signing = "debug"               # debug (default) | release
# release signing (required when signing = "release"):
keystore = "release.jks"        # path relative to the package root
key_alias = "release"
keystore_password_env = "ANDROID_KEYSTORE_PASSWORD" # default for release signing
key_password_env = "ANDROID_KEY_PASSWORD"           # default: same env as keystore
```

`std.net`/`std.http` programs automatically receive `android.permission.INTERNET`;
extra permissions can be listed in `permissions` (already-qualified custom names
such as `com.example.permission.SPECIAL` are kept as written).

Release signing passes passwords to `apksigner` (APK) and `jarsigner`
(App Bundle) through `env:<NAME>` references, so secrets stay in the
environment and never appear in `package.toml`, build logs, or cache keys. The
release keystore's path and content digest are part of the build cache key.
Debug builds auto-create and use `~/.android/debug.keystore`. Every APK build
self-checks the signed artifact with `apksigner verify` and
`zipalign -c -P 16 4`; every App Bundle build self-checks it with
`jarsigner -verify`.

`activity = "auto"` selects the native shell for programs that import
`std.raylib` and the console shell for everything else. `console` runs the
program once per process on a background thread (Activity re-creation and
configuration changes reuse the retained worker/transcript instead of running
`main` twice), streams stdout/stderr live into a scrollable console Activity,
and logs each line live to logcat tag `MilkTea`; completion logs
`MTAPP_EXIT <code>`. It sets the app's files directory as the working
directory and `HOME`/`TMPDIR`, and extracts APK assets there.

`activity = "native"` (or `auto` with raylib) packages a raylib APK/AAB using
`org.mtlang.runtime.NativeShellActivity` (a thin `android.app.NativeActivity`
subclass providing the platform bridge) plus the NDK's
`android_native_app_glue` linked into raylib's Android archive. Raylib is
cross-built with the NDK (`PLATFORM_ANDROID`, OpenGL ES 2.0) and linked with
`-landroid -llog -lEGL -lGLESv2 -lOpenSLES -Wl,--wrap=fopen`, so raylib's
`LoadTexture("assets/...")` and other `fopen`-based asset loads read APK
assets directly. The vendored raylib archive enables the same full media
codec set on Android and desktop: PNG/BMP/GIF/QOI/DDS/TGA/JPG/PSD/HDR/KTX/
ASTC/PKM/PVR images, TTF/FNT/BDF fonts, and WAV/OGG/MP3/QOA/FLAC/XM/MOD audio.
Native stdout/stderr are also routed live to logcat tag `MilkTea`, and fatal
signals log `MTAPP_CRASH signal=<n> name=<signal>` before continuing the
platform crash path. The native manifest declares OpenGL ES 2.0
(`uses-feature`) and `android:extractNativeLibs="false"`. `std.raylib`
programs (`examples/raylib/core/basic_window.mt`, etc.) select this mode
automatically.

Both shells use a content-digest asset stamp (`.mt-assets.stamp`): extraction
runs only when the packaged asset digest changes, writes each file to a
temporary sibling and publishes it with an atomic rename, and surfaces
extraction failures (`MTAPP_ASSET_ERROR` / exit code 1) instead of silently
ignoring them. APKs also include a generated vector launcher icon
(`res/drawable/ic_launcher.xml`) and handle the standard Android configuration
changes without recreating the Activity.

`std.android` exposes Android platform APIs: `LogPriority` plus
`log`/`log_info`/`log_warn`/`log_error` (logcat), `sdk_int`,
`device_model`, `has_permission`, `request_permission` (bridged through the
activity with a blocking result), and `toast`. Non-Android builds keep the
same API with safe fallbacks (stderr logging, unknown device, no-op
permission/toast calls).

`mtc run --platform android` builds the APK, checks the selected device with
`adb get-state`, installs it with `adb install -r`, force-stops the package,
and starts the Activity with `am start -W` (`ANDROID_SERIAL` selects a device).
Console programs receive arguments after `--` as intent extras and see them in
`main(args: span[str])`; NativeActivity programs reject `--` arguments because
the raylib activity does not expose an argv vector. Console output is logged to
logcat tag `MilkTea` followed by `MTAPP_EXIT <code>`. If a physical device
blocks installation with `INSTALL_FAILED_USER_RESTRICTED`, confirm the device's
USB install prompt or enable "Install via USB" and retry. `mtc test --platform
android` is rejected; use a console APK or `mtc-tools android_smoke` (which
exercises console and raylib native builds, multi-ABI APK/AAB packaging,
release signing, clean and cache checks, and on-device std.fs/thread/sync/
async/process/net, streaming, crash log, asset-cache, platform APIs, raylib
window/texture/audio media checks, and Phase 7 crypto/gzip/durable/SQLite/
HTTPS checks).

`mtc watch --platform android` rebuilds the APK or AAB atomically from a
same-directory temporary `.apk`/`.aab` path and moves the `.apk`/`.idsig`
sidecars into place; `watch --run` is rejected for Android because supervised
child processes do not map to installed Android activities (use `mtc run
--platform android`). `mtc run --platform android` rejects App Bundle output
(`[android] format = "aab"`, `--aab`, or an explicit `.aab` output) because an
`.aab` cannot be installed directly; use `mtc build --aab` and upload it to
Play or convert it with `bundletool`. `mtc build --clean` removes the APK/AAB
and its `.idsig` sidecar, including extensionless output paths normalized to
the default extension.

Native libraries are linked with `-Wl,-z,max-page-size=16384` and stored
uncompressed in the APK so ELF LOAD segments and `.so` entries are 16 KB
page-aligned; App Bundles carry an `Optimizations.uncompress_native_libraries`
`BundleConfig.pb` entry with 16 KB alignment so `bundletool`/Play preserve the
same alignment. Multi-ABI builds compile one shared library per configured ABI
before packaging them together. Single-file builds (`--single-file`) cache the
built APK/AAB keyed by the compiler, resolved NDK Clang identity, all
configured ABIs, platform/min_sdk/target_sdk, output format, orientation,
Android manifest settings, permissions, signing config and release keystore
digest, debug keystore digest, asset content digests, profile, and module
sources. Signing prerequisites are validated before cache lookup. Default
split builds reuse the per-module object cache (keyed by the resolved NDK
compiler and flags for each ABI). Vendored Android archives are keyed per ABI, API level, and NDK
identity hash (`<ndk-key>`): `tmp/vendored-raylib-android-<abi>-<min_sdk>-<ndk-key>`,
`tmp/vendored-libuv-android-<abi>-<min_sdk>-<ndk-key>-prefix`,
`tmp/vendored-mbedtls-android-<abi>-<min_sdk>-<ndk-key>-prefix`, and
`tmp/vendored-sqlite3-android-<abi>-<min_sdk>-<ndk-key>`. The existing
vendored-build lock serializes concurrent preparation of these archives.

Android cross-builds vendored libuv with the NDK CMake toolchain for each
ABI/min_sdk, enabling `std.fs`, `std.thread`, `std.sync`, `std.async`,
`std.process`, and `std.net` (libuv on bionic requires
`android.min_sdk >= 28`). The console shell and the raylib native shim extract
APK assets into app-private storage and set the working directory, `HOME`, and
`TMPDIR`, so `std.fs` and `assets.mtpack` work on-device.

Phase 7 extends the Android runtime support matrix:

- **Durable filesystem/locking:** Android resolves `std.fs.durable` through the
  Linux/POSIX implementation (`std/fs/durable.linux.mt`) using the platform
  loader's Linux fallback, so atomic temp/fsync/rename replacement, directory
  sync, and `flock` advisory locks work with the same API and guarantees as
  Linux.
- **Crypto:** `std.crypto` works on Android without OpenSSL through the
  self-contained SHA-256, HMAC-SHA-256, and `/dev/urandom` backend in
  `std/c/crypto.android.mt` / `crypto_support.h` (`std.c.crypto` selects the
  Android raw module automatically).
- **TLS/HTTP:** `std.tls` and `std.http`/`std.http.server` cross-build the
  vendored mbedTLS static libraries on demand (`third_party/mbedtls-upstream`;
  prefix `tmp/vendored-mbedtls-android-<abi>-<min_sdk>-<ndk-key>-prefix`).
  TLS 1.2+ with certificate and hostname verification is enabled. By default
  the backend loads Android's system CA directories
  (`/apex/com.android.conscrypt/cacerts`, `/system/etc/security/cacerts`, and
  `/etc/security/cacerts`); `SSL_CERT_FILE` / `SSL_CERT_DIR` override that
  lookup. `std.net`/`std.http` programs receive `android.permission.INTERNET`.
- **Compression:** `std.gzip`/`std.c.zlib` link the NDK's static `libz`.
- **SQLite:** `std.sqlite3`/`std.c.sqlite3` cross-build the vendored SQLite
  amalgamation on demand (`third_party/sqlite3-upstream`; archive
  `tmp/vendored-sqlite3-android-<abi>-<min_sdk>-<ndk-key>/libsqlite3.a`,
  `SQLITE_THREADSAFE=1`, extension loading omitted).

Phase 8 adds multi-ABI packaging, Android App Bundles, Play-oriented manifest
controls, and the Android raylib media checks:

- **Multi-ABI:** `[android] abi` accepts a string or an array
  (`abi = ["arm64-v8a", "x86_64"]`; duplicates are deduplicated). Each ABI is
  compiled with its own NDK Clang and vendored archives and packaged into one
  APK or App Bundle. `mtc inspect` reports `android-<abi>` for a single ABI or
  `android-<abi1>+<abi2>` for multiple ABIs.
- **App Bundles:** `[android] format = "aab"`, `--aab`, or an explicit `.aab`
  output path produces a signed `.aab` containing protobuf
  manifest/resources, resources, dex, assets, and per-ABI native libraries.
  `BundleConfig.pb` requests uncompressed 16 KB-aligned native libraries.
  Output publishing is staged and atomic; signing uses `jarsigner` with
  `env:`-referenced release passwords and is verified with `jarsigner -verify`.
- **Manifest/Play controls:** `orientation` maps to
  `android:screenOrientation`; native apps declare OpenGL ES 2.0 and
  `android:extractNativeLibs="false"`; `version_code`, `version_name`,
  `min_sdk` (28 default), `target_sdk` (36 default), `permissions`, and release
  signing remain configurable for Play uploads.
- **Raylib media:** the Android raylib archive shares the desktop full-media
  codec set (images, TTF/FNT/BDF fonts, WAV/OGG/MP3/QOA/FLAC/XM/MOD audio) and
  also links the NDK `android_native_app_glue`, OpenGL ES 2.0, and OpenSL ES.
  `android_smoke`'s native fixture verifies window creation, APK asset texture
  loading, audio device initialization, sound loading, and drawing on-device.

Phase 9 ports the optional vendored third-party bindings that are meaningful
on Android:

- **PCRE2:** `std.pcre2`/`std.c.pcre2` cross-builds `libpcre2-8.a` with the NDK
  CMake toolchain (`tmp/vendored-pcre2-android-<abi>-<min_sdk>-<ndk-key>-prefix`).
- **cJSON / `std.json`:** `std.cjson`/`std.c.cjson` builds `libcjson.a` from the
  pinned single-source tree (`tmp/vendored-cjson-android-<abi>-<min_sdk>-<ndk-key>`),
  which also makes the legacy cjson-backed `std.json` available alongside
  `std.json.strict`/`std.json.codec`.
- **Flecs:** `std.flecs`/`std.c.flecs` builds `libflecs.a` from the vendored
  amalgamation (`tmp/vendored-flecs-android-<abi>-<min_sdk>-<ndk-key>`).
- **Box2D / Box3D:** `std.box2d` and `std.box3d` cross-build their static
  archives with the NDK CMake toolchain (`tmp/vendored-box2d-android-...-prefix`
  and `tmp/vendored-box3d-android-...-prefix`).
- **miniaudio:** `std.miniaudio`/`std.c.miniaudio` emits one
  `MINIAUDIO_IMPLEMENTATION` unit, uses the vendored header, and maps Android's
  `link "pthread"` directive to `-pthread` (bionic includes pthread in libc);
  miniaudio's AAudio/OpenSL ES Android backends are selected at runtime.

`android_smoke` runs on-device checks for all six ports (PCRE2 compile/match,
cJSON parse/access, legacy `std.json` parse, Flecs entity/progress, Box2D and
Box3D world create/step/destroy, and miniaudio version/engine init). Bindings
still rejected on Android are the non-Android/unsupported-runtime packages:
`std.c.glfw` (desktop-only), `std.c.sdl3` (needs an SDL Android shell),
`std.c.curl`, `std.c.enet`, `std.c.zstd` (no pinned Android library),
`std.c.tracy`, `std.c.steamworks`, and `std.c.stable_diffusion`.

When targeting linux or windows with `build.assets`, Milk Tea also stages each configured file or directory next to the output binary using its basename. On android, `build.assets` entries are packed into the APK's `assets/` directory using the same basenames.

When targeting linux or windows with `--bundle`, Milk Tea writes the executable into the bundle directory and packs `build.assets` into `assets.mtpack` beside it.

When targeting linux or windows with `--archive`, Milk Tea also writes a `.tar.gz` archive of that bundle directory beside it.

Depending on Emscripten flags and debug settings, extra side files such as worker scripts, symbol files, and source maps may also be generated.

`mtc build --clean` removes generated output artifacts. For wasm that includes the HTML entry point and sidecar bundle files; for native explicit outputs it also removes staged `build.assets` entries beside the binary.

`mtc build --clean --bundle` removes native bundle output directories. For the default package output it removes `build/dist`.

`mtc build --clean --archive` removes both the native bundle directory and its `.tar.gz` archive output.

## 5. Compiler Selection

Native builds use `--cc`, then `$CC`, then `cc`.

The generated C requires a Clang/GCC-family compiler. MSVC-style backends (`cl.exe`, `clang-cl`) are rejected for native targets. This is because the C backend emits GNU-style `__attribute__((packed))` and `__attribute__((aligned(N)))` for layout-sensitive declarations such as `@[packed]` and `@[align(...)]`. On Windows, use Clang or a GCC-family toolchain such as MinGW.

Wasm builds use `--cc` when you pass it explicitly. Otherwise Milk Tea switches to `$EMCC`, falling back to `emcc`.

Because the wasm build path passes Emscripten-specific linker and shell flags, an explicit `--cc` for wasm must still resolve to `emcc` or an emcc-named wrapper.

`emcc` uses the Clang frontend, so the same GNU-style attributes are accepted for wasm/browser builds. The layout rules still apply to generated C and to compile-time queries such as `size_of`, `align_of`, and `offset_of`. The main caveat is performance: packed data can force unaligned loads and stores, and while WebAssembly supports those accesses, Emscripten documents that they can be slower on some systems. Use packed layouts for ABI, file, and network formats, not as a default for ordinary hot-path game data.

That means these two commands are equivalent when `EMCC` is configured:

```sh
mtc build path/to/package --platform wasm
mtc build path/to/package --platform wasm --cc "$EMCC"
```

## 6. Runtime Assets

Use `build.assets` to declare one runtime asset path or an array of asset paths.

```toml
[build]
entry = "src/main.mt"
assets = ["assets", "credits.txt"]
```

Each configured path is resolved relative to the package root and must already exist. Array entries must have distinct basenames, because Milk Tea uses that basename as the wasm mount path and the staged native filename.

For wasm targets, Milk Tea passes each path to Emscripten `--preload-file` and mounts it at `/<basename>`. For example:

- `assets = "assets"` becomes `/assets`
- `assets = ["assets", "credits.txt"]` also mounts `/credits.txt`
- runtime code can load `assets/tetris_tiles.png`

For native targets without `--bundle`, Milk Tea copies each configured file or directory next to the final executable using the same basename. For example:

- `assets = "assets"` becomes `<output-dir>/assets`
- `assets = "data/game.db"` becomes `<output-dir>/game.db`
- `assets = ["assets", "credits.txt"]` also stages `<output-dir>/credits.txt`

For native `--bundle` and `--archive` package builds, Milk Tea writes one deterministic `assets.mtpack` file into the bundle root instead of copying raw files there. The pack keeps the same logical paths you would get from each source basename. For example:

- `assets = "assets"` stores `assets/...` entries inside `<bundle-dir>/assets.mtpack`
- `assets = ["assets", "credits.txt"]` also stores `credits.txt` inside the same pack
- `std.asset_pack` is the generic MTAP reader; `std.raylib.packed_assets` wraps it with a single `rl_assets.Error` enum for raylib-facing code, including packed image, texture, wave, sound, and music loading. Apps that support both packed bundle/archive runs and unpacked dev runs can prefer `std.raylib.packed_assets.open_assets_pack_if_present()`, treat `Option.none` as the unpacked case, and fall back to `std.raylib.runtime.enter_assets_directory()` there
- `std.raylib.packed_assets.load_music()` returns `rl_assets.PackedMusic`, which retains the packed source bytes for the lifetime of the raylib music stream; call `music.release()` when done instead of unloading the raw `rl.Music` handle directly


### Cooking an asset pack without a build

Use `mtc assets` to cook a package's `build.assets` entries into an MTAP pack
without compiling the program:

```bash
mtc assets projects/tetris -o build/assets.mtpack
```

The operand may be a package directory or an entry file inside a package. The
default output is `<package>/build/assets.mtpack`. The command packages existing
files only; atlas generation, font baking, and image re-encoding remain explicit
external steps.

`mtc run` also stages `build.assets` entries beside its temporary native binary before launch.

If you want one asset-loading path to work for both wasm and native builds, resolve assets relative to the executable location on native builds instead of relying on the caller's working directory.

For raylib-based apps, `std.raylib.runtime.enter_assets_directory()` is the standard helper for that pattern: it first tries the executable directory, then falls back to the current working directory.

Using a single top-level asset directory is still the simplest layout, but it is no longer required when a few standalone files need to ship beside it.

Current asset-pack scope:

- the MTAP container and native bundle/archive flow are in place for packaged runtime assets
- `std.raylib.packed_assets` currently supports packed image, texture, wave, sound, and music loading
- packed music uses `rl_assets.PackedMusic` so the underlying bytes remain alive for the full stream lifetime instead of being released immediately after load

## 7. Custom HTML Templates

Use `build.html_template` to provide a package-owned HTML shell for wasm output.

```toml
[build]
entry = "src/main.mt"
html_template = "web/shell.html"
```

The template path is resolved relative to the package root and must point to an existing file.

The template must contain each placeholder exactly once:

{% raw %}```html
{{{ MILK_TEA_CANVAS }}}
{{{ MILK_TEA_OUTPUT }}}
{{{ MILK_TEA_BOOTSTRAP }}}
{{{ SCRIPT }}}
```{% endraw %}

Placeholder contract:

{% raw %}- `{{{ MILK_TEA_CANVAS }}}`: where the app canvas is inserted.
- `{{{ MILK_TEA_OUTPUT }}}`: where stdout and stderr output is rendered.
- `{{{ MILK_TEA_BOOTSTRAP }}}`: Milk Tea bootstrap code that wires `Module.canvas`, `print`, and `printErr`.
- `{{{ SCRIPT }}}`: the Emscripten loader script placeholder.

`{{{ SCRIPT }}}` is not a Milk Tea placeholder. It is required by Emscripten and must remain in the template.{% endraw %}

If `build.html_template` is omitted, Milk Tea uses the default template embedded in `projects/mtc/src/mtc/wasm_shell.mt`.

## 8. Running wasm Targets

Module-object compilation is the default for wasm too: each module unit is
compiled with `emcc -c` to an object and the objects are linked into the final
`.html`/`.js`/`.wasm` bundle with the same Emscripten shell, preload, and link
flags as the single-file path. `--shared-runtime` is supported here as well;
`--single-file` remains available for reference single-TU wasm builds.

`mtc run` behaves differently for wasm targets than for native binaries.

```sh
mtc run path/to/package
```

For wasm targets, Milk Tea:

- builds the HTML bundle
- starts a local preview server rooted at the build output directory
- opens the generated HTML in the default browser
- keeps the server in the foreground until you press `Ctrl-C`

The preview server sends the cross-origin isolation headers required by the current raylib and Web Audio worker setup.

## 8a. Platform Support Status

- **Linux x86_64** — primary development and CI target. Native bootstrap, split
  builds, language/compiler suites, LSP conformance, and local Emscripten WASM
  builds have been exercised in this checkout.
- **WASM** — builds with Emscripten (`emcc`) through the same module-object
  path; CI runs `wasm_smoke` (which also starts and exercises the preview
  server) and a `--platform wasm` build of `examples/string_test.mt` (verified
  locally, producing HTML/JS/WASM output).  `projects/tetris --platform wasm`
  is a known remaining gap: its dependency chain needs `std.fs` and a WASM
  build of vendored raylib, while `std/fs.mt` is backed by libuv and the
  vendored library builders currently prepare native `libuv.a`/`libraylib.a`.
  Runtime behavior is validated by `wasm_smoke`, not a browser UI test.
- **Android (Phases 1–9)** — `--platform android` builds a console APK/AAB using
  the NDK, a JNI shim, and a lifecycle-safe Java Activity, or a raylib program
  using the `org.mtlang.runtime.NativeShellActivity` shell with
  NDK-cross-built raylib + `android_native_app_glue` and OpenGL ES 2.0
  (`arm64-v8a` by default, `x86_64` for the emulator; multi-ABI via
  `abi = [...]`). Vendored libuv is cross-built with the NDK CMake toolchain,
  enabling `std.fs`/thread/sync/async/process/net (min_sdk >= 28), with
  digest-stamped, atomic asset extraction into app-private storage. Phase 7
  adds durable POSIX filesystem/locks, self-contained crypto, vendored
  mbedTLS-backed TLS/HTTPS, NDK zlib/gzip, and vendored SQLite to the runtime
  matrix. Phase 8 adds multi-ABI APKs/App Bundles (`format = "aab"`, `--aab`),
  `orientation` and Play-oriented manifest controls, and full raylib media
  codec parity with on-device texture/audio verification. Phase 9 adds Android
  ports of PCRE2, cJSON (including legacy `std.json`), Flecs, Box2D, Box3D, and
  miniaudio, verified by on-device smoke checks. Both shells stream
  stdout/stderr to logcat live and log fatal signals as
  `MTAPP_CRASH`; the console worker/transcript survives Activity recreation.
  Debug and configured release signing validated before cache lookup,
  APK/manifest permission, package-name, generated launcher icon and
  configuration-change handling, 16 KB page-size alignment and staged atomic
  APK/`.idsig` publishing, NDK-keyed vendored archives, numeric SDK tool
  version selection with build-tools >= 35.0.0, `mtc watch --platform android`,
  `.idsig`-aware `--clean`, Android-aware APK caching, `mtc run`
  deploy/argument forwarding, `std.android` platform APIs (logcat/device/
  permissions/toast), and the `mtc-tools android_smoke` gate (multi-ABI and
  AAB packaging, release signing, clean, cache reuse, console and native
  runtime matrices, raylib window/texture/audio media checks, streaming, crash
  logging, asset-cache reuse, Phase 7 crypto/gzip/durable/SQLite/HTTPS checks,
  and install/launch/logcat checks when a device is available; skips when the
  SDK/NDK is absent) are implemented. Verified on an Android 14 x86_64
  emulator: console output/exit capture and argument forwarding (including
  spaces/quotes), live streaming, crash logcat, console + native asset cache
  reuse, platform APIs, lifecycle recreation, `std.fs` read/write/metadata/temp
  APIs, durable atomic writes/locks, SHA-256/HMAC/random, gzip roundtrip,
  SQLite file queries, HTTPS/HTTP against a locally signed TLS server,
  thread/sync, async/process/net smoke, raylib rendering and asset loading, and
  `projects/tetris` title-screen asset loading. Linux/macOS hosts are supported;
  Windows hosts are rejected with an
  explicit diagnostic.
- **Windows target (cross-compiled from Linux)** — `--platform windows`
  resolves `*.windows.mt` sources and defaults to `x86_64-w64-mingw32-gcc` when
  `cc` is selected and MinGW is installed (`--cc` still overrides; MSVC-style
  `cl.exe`/`clang-cl` remain unsupported). Windows executables link `-static`
  so they depend only on Windows system DLLs, and vendored libuv, raylib
  (Win32/GLFW + OpenGL), cJSON, and mbedTLS are cross-built on demand.
  Verified locally under Wine 10 and Steam Proton 10.0: console executables,
  `std.fs`/process/env/time/thread/sync/async/net, loopback TCP/UDP and HTTP,
  HTTPS/TLS 1.3 with Windows ROOT-store verification (or
  `SSL_CERT_FILE`/`SSL_CERT_DIR`), self-contained SHA-256/HMAC/random crypto,
  cJSON and `std.json`, and `projects/tetris` (raylib window, OpenGL, assets,
  audio, and smoke frames). Windows-capable bindings verified on Windows PE
  builds include libuv, raylib/raygui/raymath/rlgl/rpng/rres, cgltf, the
  stb_image/stb_image_write/stb_image_resize2/stb_rect_pack/stb_truetype/
  stb_vorbis family, miniaudio, Box2D, Box3D, Flecs, PCRE2, SQLite, GLFW (+
  `std.gl`), SDL3, and Tracy. Windows hosts are still not supported as build
  hosts (the compiler itself is Linux/macOS-hosted); `std.c.zlib`/`std.gzip`
  and bindings requiring unbundled external libraries (`curl`, `enet`,
  `zstd`, `steamworks`, `stable_diffusion`) remain unverified on Windows.

## 9. Generated JavaScript

The `<name>.js` file in a wasm build is generated by Emscripten from the emitted C program and the final linker flags. It is not handwritten Milk Tea runtime code.

Milk Tea controls the HTML shell and the Emscripten invocation, but the JavaScript loader itself comes from Emscripten.

## 10. Toolchain Installation And Bootstrapping

### Release archives

A release archive is self-contained:

```
mtc-<version>-<platform>/
  bin/mtc          the compiler
  std/             the standard library
  docs/            the reference site served by `mtc docs`
  docs_public/     stylesheet and script assets
  install.sh       installs the archive and links mtc
  VERSION, README.md, LICENSE
```

Extract it and run the bundled installer:

```sh
tar xzf mtc-<version>-linux-x86_64.tar.gz
./mtc-<version>-linux-x86_64/install.sh
```

It installs the complete archive to `~/.local/opt/mtc/<version>`, points
`~/.local/opt/mtc/current` at that version, and links `~/.local/bin/mtc` to
`current/bin/mtc`.  `--prefix DIR` and `--bin-dir DIR` change the locations;
`--force` replaces an existing version or a non-symlink at the link paths;
`--dry-run` previews; `--uninstall` removes this archive's version and its
links.  The installer prints a PATH line when needed and never edits shell
startup files; it refuses a symlink `--prefix` so an existing manual layout is
not nested into.

The installer also accepts a target: `./install.sh latest` resolves the newest
published release from GitHub, and `./install.sh X.Y.Z` installs that release.
A fetched archive is downloaded with `curl` or `wget`, verified against its
published `.sha256`, extracted, and installed by its bundled `install.sh`.  With
no target, an extracted archive installs its bundled version and a source
checkout installs the latest published release.  `--uninstall` accepts the same
targets and never downloads.

The whole tree must stay together: the compiler locates `std/` and the docs
root from the binary's own path (`/proc/self/exe`), so the archive can live
outside any checkout (a `bin/mtc` symlink is fine). `MILK_TEA_MODULE_ROOT` and
`MILK_TEA_STD_ROOT` (PATH-separated) add extra module roots; a root naming
`std` itself is normalized to its parent.

The compiler links the vendored libuv statically.  At runtime it needs glibc
2.38 or newer, zlib (`libz.so.1`), and OpenSSL 3 (`libssl.so.3`,
`libcrypto.so.3`, used by package-registry HTTPS).  A distro that defaults to
OpenSSL 4 (Arch/Manjaro) needs its OpenSSL 3 compatibility package (Arch's
`openssl-3`) for those sonames.  A C compiler (`cc`, with its libc headers)
must be on `PATH` to compile programs.

`tools/release_container_smoke.sh PACKAGE.tar.gz VERSION` extracts the archive
in a clean Ubuntu 24.04 container, installs only those runtime libraries plus
`gcc`/`libc6-dev` and the X11/OpenGL development headers (and `git`), and
checks `mtc version`, a `std.stdio` build/run, `mtc check`, and a `std.raylib`
build with its on-demand vendored tree and bundled GLFW.  It then repeats the
run in an Arch Linux image with `openssl-3` installed explicitly, so the
documented compatibility path is tested rather than the image's OpenSSL
default.

The newcomer development image lives in `docker/Dockerfile`: it installs the
published release archive through its own `install.sh` on Ubuntu 24.04.  Build
it with `docker build -t milk-tea:<version> docker/`; `tools/docker_smoke.sh`
builds the image and runs the newcomer path (`mtc new`, run, check, lint,
format, test, build, docs), and `--with-raylib` adds a `std.raylib` build.

Build the archive with:

```sh
tools/release.sh --version <version>   # reads cli_help.VERSION and verifies it
tools/release.sh --refresh-seed        # also refresh vendor/bootstrap/<platform>/
tools/release.sh --install             # also install the archive locally
```

`--install` runs the packaged `install.sh --force` after the smoke test, which
installs `~/.local/opt/mtc/<version>`, points `current` at it, and links
`~/.local/bin/mtc`; the script never edits shell startup files.

`tools/release.sh` sets `CC=$PWD/tools/cc-openssl3.sh` when `CC` is unset.  The
wrapper adds `-I/usr/include/openssl-3 -L/usr/lib/openssl-3` when the host ships
the OpenSSL 3 package (Arch's `openssl-3`), so a host whose default is OpenSSL 4
still produces an archive with the documented `libssl.so.3` dependency.  Set
`CC` explicitly to override.

The bootstrap forwards `$CC` to every stage as `--cc`; an empty `CC` leaves the
compiler default.  The generated C file is named from a content hash
(`/tmp/mtc_build_<output>_<hash>.c`) rather than a timestamp, so two independent
builds of the same tree are byte-identical — the C compiler records that path in
the object's file symbol.

The version is an authored constant in `projects/mtc/src/mtc/cli_help.mt`
(`VERSION`, plus the help banner), never derived from git. The archive is
built deterministically (sorted entries, fixed owner and mtime, `gzip -n`), so
two packagings of the same binary produce the same checksum. `tools/release.sh`
runs `tools/release_smoke.sh` on the packed archive: `install.sh` installs it to
a temporary prefix, a std-importing program builds and runs from an unrelated
directory through the installed binary, `mtc lsp` completes an initialize
handshake, and `mtc docs` serves the reference page, its CSS/JS assets, and a
404.

### Building from source

The repository ships a checksummed bootstrap compiler, so a fresh clone builds
with a C compiler and the runtime libraries above (the seed is the same native
compiler).  The compiler's own imports also need the vendored
`third_party/` sources (cJSON, libuv, pcre2, ...): fetch them once with the seed
(network required) or copy them from another checkout.

```sh
vendor/bootstrap/<platform>/mtc toolchain bootstrap   # fetch third_party/ once
tools/bootstrap.sh            # stage1 -> stage2 -> stage3, fixed point, self-tests
build/stage2/mtc run hello.mt
```

The stage builds emit their C during the build (three builds total).  The
self-test suite runs with `--jobs N` (default: CPU count, capped at 4).  For a
faster edit-loop driver, build the release path without the fixed-point proof:

```sh
tools/bootstrap.sh --stage 2 --profile release --split --jobs 16
```

`--split` compiles one self-contained unit per module and links them (or
archives them for `--kind static`).  Because native builds now default to
module objects, the fixed-point stages explicitly pass `--single-file`; the
split path cannot run the fixed-point check (which compares single-TU C), so
use `--stage 2` or `--no-verify`.  See
`docs/performance.md` for expected times and the edit-loop recipes.

`mtc build` fetches a missing vendored tree **on demand**: building a program
that imports a vendored binding (raylib, box2d, sdl3, …) clones only the tree
that binding needs, into the compiler's own data root — so a release install
needs no separate bootstrap step, and `toolchain bootstrap` remains the way to
fetch everything up front.  A failed clone reports the URL, the destination and
the git error, and names `mtc toolchain bootstrap` as the manual fallback.
On Linux desktop a raylib build compiles raylib's bundled GLFW (`rglfw.c`), so
it needs no system GLFW package, only the X11 and OpenGL development headers
(Ubuntu: `libx11-dev libxext-dev libxcursor-dev libxrandr-dev libxinerama-dev
libxi-dev libgl-dev`; Arch: `libx11 libxext libxcursor libxrandr libxinerama
libxi mesa`).

### Vendored stable-diffusion.cpp

`std.c.stable_diffusion` is backed by the pinned
`third_party/stable-diffusion.cpp-upstream` tree.  The bootstrap initializes
**only** its `ggml` submodule; CUTLASS, libwebp, libwebm, and the server
frontend are deliberately not fetched because the build disables them.

The first program that imports the binding builds the engine via CMake + Ninja:

```sh
MTC_SD_BACKEND=cpu|cuda   # default: cuda when nvcc + a visible GPU, else cpu
MTC_SD_CUDA_ARCH=75       # override the detected compute capability
```

The prefix is `tmp/vendored-sdcpp-<backend>-prefix` (shared library plus the
installed header); the CMake build directory is
`tmp/vendored-sdcpp-<backend>-build`.  A CUDA cold build is roughly ten minutes
and produces a 137 MB `libstable-diffusion.so`; the CPU build is the CI and
non-NVIDIA fallback.  The CUDA build requires the CUDA toolkit and is configured
with `GGML_CUDA_NCCL=OFF` (no NCCL runtime dependency) and
`SD_CUDA_CUTLASS_PATH=` (no CUTLASS submodule).  The engine is linked in-process
with an rpath to its prefix and `-lstdc++`; no `LD_LIBRARY_PATH` is needed.

The `sdcpp_smoke` gate builds and runs `examples/stable_diffusion_smoke.mt`,
which loads the library through `std.ml.generative_image`, creates a lazy
session without model weights, checks the Qwen Image 2.1 Turbo and Z-Image
Turbo presets, and writes a synthetic PNG.  `gen_editor_smoke` runs the
downstream editor probe: synthetic input tensors, load/VRAM/LoRA/embedding
options, and the expected missing-model error.

`std.image` uses the header-only stb bindings.  When raylib is not linked, the
build compiles `STB_IMAGE_IMPLEMENTATION`, `STB_IMAGE_WRITE_IMPLEMENTATION`,
and `STB_IMAGE_RESIZE2_IMPLEMENTATION` once in the root module unit (split builds
keep the defines out of every other object), and links `-lm` for stb_image's HDR
math.  A raylib-linked build relies on raylib's implementations instead.  To
force a rebuild after a pin or CMake-option change, remove the matching
`tmp/vendored-sdcpp-*` directories: the archive-existence probe intentionally
reuses a built prefix.

`tools/bootstrap.sh` resolves stage0 as `--bootstrap PATH`, `$MTC_BOOTSTRAP`,
or `vendor/bootstrap/<platform>/mtc` (sha256-verified); there is no second
compiler. Stage2 is the distributable compiler; stage3 proves the fixed point
(`stage2.c == stage3.c`). `tools/release.sh --refresh-seed` replaces the seed
with the release build so the next cycle bootstraps from the released compiler.

For an iteration build, compile the tree with the seed directly:

```sh
"$(tools/bootstrap.sh --print-stage0)" build projects/mtc -I . --no-cache -o tmp/mtc-dev
```

### Formatting and linting

The repository checks every tracked Milk Tea source with the current formatter
and the checked-in `.mt-lint.yml`:

```sh
tools/format_lint.sh            # check (JOBS=4 chunks by default)
tools/format_lint.sh --write    # format + safe auto-fixes
tools/gates.sh --areas hygiene --run
```

The check covers the hand-written sources and the generated binding modules
(their generators already run the tidy formatter).  It excludes
`test/mt/diagnostics/` and `conformance/`, whose expected line/column data is
position-sensitive.  The default lint set is the high-signal correctness pass;
style and preference rules are opt-in with `mtc lint --select ...`.

### Packing a project for AI review

`mtc pack` writes a project tree into one document that can be attached to an
AI web UI for review:

```bash
mtc pack . -o pack.xml                   # XML, the default
mtc pack . --style markdown -o pack.md   # Markdown with fenced code blocks
```

The document holds a short file summary, the directory tree, and the full
content of every text file verbatim.  A file that is not valid UTF-8 or that
contains a NUL byte is listed in the tree without its content.  Paths are
relative to the pack root and the output carries no timestamp, so two packs of
the same tree are byte-identical.

Selection follows git's rules.  Built-in defaults exclude `.git`,
`node_modules`, `build/`, `dist/`, `out/`, `tmp/`, `*.log` and the like; then
come `.git/info/exclude`, the `.gitignore` files (ancestor files apply when the
pack root is a subdirectory, and a deeper file wins), `--ignore GLOBS`, and
finally `--include GLOBS`.  The patterns use gitignore syntax and are relative
to the pack root.  Symlinks are never followed.

A secret guard keeps credential files (`.env`, `.env.*`, `*.pem`, `*.key`,
`id_rsa`, ...) and text that holds a private key block or a token-shaped
credential out of the pack, and names each on stderr.  `--include` forces a
file back in over the ignore rules and the guard.  The summary on stderr
(`-q` silences it) reports the file count, the byte total, and what the guard
refused.
