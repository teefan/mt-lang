---
name: milk-tea
description: 'Write, review, debug, and test Milk Tea (.mt) programs with the mtc compiler. Retrieves language topics, stdlib signatures, and compilable examples from the CLI; validates with check --format json, run, and test. Use whenever a task mentions .mt files, mtc, Milk Tea, or a package.toml in this ecosystem.'
---

# Milk Tea

Milk Tea is a statically typed, indentation-based systems language that compiles
to C. There is no GC and no exceptions; memory and error handling are explicit.

## Retrieve before writing

Do not guess syntax or stdlib APIs. The compiler ships the reference:

```sh
mtc docs --list                 # topic slugs, byte sizes
mtc docs --search "ownership"   # matching topics + first snippet
mtc docs --print match          # one topic; slug or section number
mtc docs --all                  # whole manual (~20k tokens; use deliberately)

mtc std list                    # std modules by category
mtc std search push             # declarations, signatures, doc comments
mtc std doc vec                 # signatures + docs, no bodies
mtc std doc vec push            # one symbol (suffix matches Vec.push)
mtc std show vec                # full source, when fields/bodies matter

mtc examples list               # compilable language-tour sections
mtc examples show 16            # async; also `show async`

mtc pack . -o pack.xml          # whole project in one file, for an AI web UI review
```

For CLI flags, run `mtc help <command>` or `mtc help <command> --json`.

## Workflow

1. Find the closest topic or example; copy a known-compiling shape.
2. Write the smallest change in the existing style.
3. `mtc check --format json <paths>`; fix `"severity":"error"` first.
4. `mtc test` for `@[test]` changes; `mtc run` for an executable.
5. Re-run `check`; warnings do not fail unless `-Werror`.

`check --format json` emits `{"schema":"mtc.check.v1","ok":...,"diagnostics":[...]}`.
Diagnostics carry `path`, `line`, `column`, `length`, `severity`, `code`, and
`message`. Usage/flag errors stay on stderr.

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
  `ref[T]` is non-owning, `own[T]` owns and moves, `ptr[T]` is raw.
  Release owned values explicitly; `defer:` is the usual place. Raw pointer
  work needs `unsafe:`.
- `defer:` runs at block exit. It is not a destructor and does not run on
  process abort.
- Booleans use `and`, `or`, `not`; `is` tests variant membership.
- `async`/`await`, `parallel for`, and `detach`/`gather` are built in.
- `@[test] function name() -> void:` is discovered by `mtc test`; assertions
  are `expect`, `expect_eq`, `expect_ne`, and `assert`.
- Format strings use `f"..."` / `f<<-TAG ... TAG`; C strings use `c"..."`.

## Common mistakes

- 2-space or tab indentation; indentation must increase by exactly 4 spaces.
- `!`, `&&`, `||` instead of `not`, `and`, `or`.
- Expecting exceptions, a GC, destructors, or implicit string ownership.
- Forgetting to release `string.String`, `Vec`, `Map`, arenas, or `own[T]`.
- Calling `print`; it is not a builtin. Use `std.stdio.print_line`.
- Guessing a std method name instead of `mtc std doc`/`mtc std search`.
- Assuming a module name from a directory; run `mtc std list` or use the
  package-relative path (`std/mem/arena.mt` is `mem.arena`).
- Platform files are `name.linux.mt` / `name.windows.mt` / `name.wasm.mt`;
  the module name stays `name`.
- Debug builds guard loops at 50,000,000 iterations; an accidental infinite
  loop aborts instead of hanging.

## Packages and roots

A package has `package.toml` with `[package] name`, `source_root`, and
`[build] entry`. Module `a.b.c` resolves to `a/b/c.mt` under a module root.
Use `-I DIR` when imports are outside the package/source root. Run `mtc new NAME`
for the scaffold, `mtc deps` for dependencies.

## Boundaries

- The compiler and stdlib are the authority; run the commands above rather than
  relying on prose from an older version.
- For compiler internals, read `AGENTS.md`, `docs/self-host-plan.md`, and
  `docs/refactoring.md`, and follow the project’s gate protocol.
