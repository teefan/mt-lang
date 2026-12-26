---
name: milk-tea
description: 'Write, review, debug, and test Milk Tea (.mt) programs with the mtc compiler. Retrieves language topics, stdlib signatures, and compilable examples from the CLI; validates with check --format json, run, and test. Use whenever a task mentions .mt files, mtc, Milk Tea, or a package.toml in this ecosystem.'
---

# Milk Tea

Milk Tea is a statically typed, indentation-based systems language that compiles
to C. There is no GC and no exceptions; memory and error handling are explicit.

## Retrieve before writing

Do not guess syntax or stdlib APIs. The compiler ships the reference and
compiler-backed services (`mtc 0.47.0`):

```sh
mtc docs --list                 # topic slugs, byte sizes
mtc docs --search "ownership"   # matching topics + first snippet
mtc docs --print match          # one topic; slug or section number
mtc docs --all                  # whole manual (~20k tokens; use deliberately)

mtc std list [--json]           # std modules by category
mtc std search push [--json]    # declarations, signatures, doc comments
mtc std doc vec                 # signatures + docs, no bodies
mtc std doc vec push            # one symbol (suffix matches Vec.push)
mtc std show vec                # full source, when fields/bodies matter

mtc examples list               # compilable language-tour sections
mtc examples show 16            # async; also `show async`

mtc inspect [PATH] --format json                       # checked decls/imports/attrs (mtc.inspect.v1)
mtc query symbol|references|callers|callees|implementations NAME --format json
mtc query project [PATH] --format json                 # active modules/tests, roots, build inputs
mtc context NAME --depth 2 --max-bytes 8192 --format json|markdown
mtc impact SYMBOL | --since REV --format json          # affected symbols/tests & ABI closure
mtc repair [PATH] --format json [--select N]           # preview one verified prefer-let edit
mtc repair [PATH] --apply PLAN_ID --format json        # apply exact verified edit safely
mtc pack . -o pack.xml [--style xml|markdown]          # project pack for AI review (secret-guarded)
```

For CLI flags, run `mtc help <command>` or `mtc help <command> --json`.

## Workflow

1. Query `mtc query` / `mtc context` / `mtc docs` / `mtc std doc` to copy a known-compiling shape.
2. Write the smallest change in the existing style.
3. `mtc verify --quick --format json` (read-only format check, `check`, `lint`), or `mtc check --format json <paths>`.
4. `mtc verify --changed --since HEAD --format json` (or `mtc verify --full --format json`), or `mtc test` / `mtc run`.
5. `mtc run` keeps application stdout pure (build chatter goes to stderr). `mtc watch --run --restart` supervises rebuilds under `build/`.

`check --format json` emits `{"schema":"mtc.check.v1","ok":...,"diagnostics":[...]}` with `path`, `line`, `column`, `length`, `severity`, `code`, and `message`. `query`/`context`/`impact`/`verify`/`repair` emit `mtc.<cmd>.v1` JSON (single object + LF on stdout; usage errors on stderr). `mtc format --write`, `mtc lint --fix`, and `mtc repair --apply` share a safe atomic writer that refuses symlinks, special files, hard links, and read-only targets.

## Language orientation

```mt
import std.stdio as stdio
import std.vec as vec

public struct Counter:
    value: int

extending Counter:
    public editable function add(delta: int) -> void:
        this.value += delta

public function main() -> int:
    var counter = Counter(value = 0)
    counter.add(2)

    var items = vec.Vec[int].create()
    defer: items.release()
    items.push(counter.value)

    stdio.print_line(f"count = #{items.len()}")
    return 0
```

- Blocks use `:` and **4-space** indentation; tabs are rejected.
- `let` is immutable (including `let (a, b)` destructuring and the receiver of an
  `editable` method), `var` is mutable, `const` is a compile-time value.
- `function f(a: T) -> U:`; methods live in `extending T:` and use `this`.
- Types: `struct`, `union`, `enum`, `flags`, `variant`, `interface`, `opaque`,
  `type` alias. No classes or inheritance.
- Variants use `match` arms (`Option.some as s:`) and `is` membership tests.
- `Option[T]`/`Result[T, E]` use `try`, `let x = expr else:`,
  `else as error:`, and `.unwrap()`/`.unwrap_or()`.
- Memory: `str` is a borrowed slice, `string.String` owns heap text,
  `ref[T]` is non-owning, `own[T]` owns and moves (raw C pointers require
  explicit `own[T]<-raw`), `ptr[T]` is raw. Release owned values explicitly;
  `defer:` is the usual place. Raw pointer work needs `unsafe:`.
- Text ownership (`0.41+`): `str + str` uses block-growing thread-local
  `std.mem.scratch` (with token-checked `Mark`); direct non-retaining sync
  `f"..."` call args use a statement-scoped temp arena. Returning, storing, or
  capturing a temporary view fails with `error[temp-string-escape]` — use
  `std.fmt.format(f"...")` / `string.String` with explicit release.
- Strict types (`0.40+`): `proc` is not assignable to `fn`; `char` rejects
  `str`/`cstr`/`bool`; `let`/`var ... else:` must exit control flow; bare
  `return` in non-`void` functions and `break`/`continue` in `defer` fail.
- `defer:` runs at block exit. It is not a destructor and does not run on
  process abort.
- Booleans use `and`, `or`, `not`; `is` tests variant membership.
- `async`/`await`, `parallel for`, and `detach`/`gather` are built in.
- `@[test] function name() -> void:` is discovered by `mtc test`; assertions
  are `expect`, `expect_eq`, `expect_ne`, and `assert`.
- Format strings use `f"..."` / `f<<-TAG ... TAG`; C strings use `c"..."`.
- Prefer `std.json.strict` / `std.json.codec` (finite defaults: 65,536 items,
  depth 64, 32 MiB) for new strict/typed JSON and `std.fs.durable` for durable
  writes and advisory file locks.

## Common mistakes

- 2-space or tab indentation; indentation must increase by exactly 4 spaces.
- `!`, `&&`, `||` instead of `not`, `and`, `or`.
- Expecting exceptions, a GC, destructors, or implicit string ownership.
- Returning/storing/capturing `f"..."` or `str + str` (`error[temp-string-escape]`).
- Forgetting to release `string.String`, `Vec`, `Map`, arenas, or `own[T]`.
- Mutating a destructured `let (a, b)` binding instead of `var (a, b)`.
- Passing a `proc` where `fn` is expected, or assigning `str`/`cstr`/`bool` to `char`.
- Calling `print`; it is not a builtin. Use `std.stdio.print_line` (never pass
  dynamic `f"..."` to `print_format`).
- Guessing a std method name instead of `mtc std doc`/`mtc std search`.
- Assuming a module name from a directory; run `mtc std list` or use the
  package-relative path (`std/mem/arena.mt` is `mem.arena`).
- Platform files are `name.linux.mt` / `name.windows.mt` / `name.wasm.mt` /
  `name.android.mt`; the module name stays `name`.
- Debug builds guard loops at 50,000,000 iterations; an accidental infinite
  loop aborts instead of hanging.

## Packages and roots

A package has `package.toml` with `[package] name`, `source_root`, and
`[build] entry`. Module `a.b.c` resolves to `a/b/c.mt` under a module root.
Use `-I DIR` when imports are outside the package/source root, and
`--platform linux|windows|wasm|android` on `check`/`build`/`inspect`/services.
Run `mtc new NAME [--template app|empty|lib|cli|game2d]` (or `mtc init`) for
offline deterministic starters, and `mtc deps lock` to generate portable
`package.lock` schema 3 (legacy schema 1/2 lockfiles are rejected).

## Boundaries

- The compiler and stdlib are the authority; run the commands above rather than
  relying on prose from an older version.
- For compiler internals, read `AGENTS.md`, `docs/self-host-plan.md`, and
  `docs/refactoring.md`, and follow the project’s gate protocol.
