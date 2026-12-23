# M5.1 handoff — same-file local semantic rename

Date: 2026-12-24.  Branch: `feat/m5.1-semantic-rename`, based on local `main`
at `4e9f9966` (three unpushed support commits after `e9fe0d24`).  No merge,
release, tag, version bump or seed rotation was performed.

## Commits by task

| Commit | Task |
|---|---|
| `2d23e94f` | lsp: release the format and dependency-resolution mode strings (support) |
| `38de4e87` | lsp: expose interpolation token enumeration and binding hover text (support) |
| `f846f5af` | rename: add the `mtc.rename.v1` local semantic rename engine and CLI |
| `fb33517a` | rename: add regression tests and compiler-services documentation |
| `fdec64f3` | rename: refuse block-opening and inline-branch initializers |

Support work is separate from the M5.1 engine commit; the engine, CLI, tests
and docs can be reviewed on their own.

## What was built

- `mtc rename PATH LINE COLUMN NEW_NAME [--format human|json] [--apply PLAN_ID]`
  (also `LINE COLUMN NEW_NAME --path PATH`), schema `mtc.rename.v1`.
- `query/rename.mt`: the engine.  Binding identity is the LSP scope walk's
  binding lines (`lsp.scope`) refined with the lexer's block structure, so a
  use inside a multi-line statement stays in its binding's block and
  same-named bindings in sibling branches or inner blocks stay apart.
  References are reads, writes and identifiers inside `#{...}` format-string
  interpolations (`lsp.fstring`); namesakes, members after `.`, named-argument
  labels and imports are left unchanged.
- Preview is read-only and deterministic: SHA-256 of the original bytes, name
  validation, ambiguity refusals, capture checks in both directions, in-memory
  edit application, and a reanalysis that compares mapped bindings, the
  declaration's rendered hover type (new name normalized to the old one) and
  semantic diagnostics (position, severity, code) before a plan id is emitted.
  The id hashes the schema, path, original bytes, target `line:column:name`,
  new name and every edit range.
- `--apply PLAN_ID` re-inspects the file, requires the same id, writes through
  `safe_write` (mode preserved; bytes and metadata revalidated before and
  after the atomic replace), re-reads and verifies the written file, and
  restores the original bytes if that verification fails while the target
  still matches.  Replayed, stale, concurrent, multiply linked and read-only
  targets are refused without writing.
- `main.mt` dispatch, `cli_help.mt` summary/usage/`mtc help rename`, and
  `docs/compiler-services.md` §7.

## Verification

| Check | Result |
|---|---|
| `projects/mtc` suite (`mtc test projects/mtc`) | 34 files / 0 failed, 1166 tests |
| New `rename_test.mt` | 23/23 |
| `tools/bootstrap.sh` on final sources | fixed point, rc 0 |
| `test/mt` under stage2 | 250 files / 0 failed |
| `golden_cli` | 301 cases, 0 differ (recorded; only rename rows changed) |
| `lsp_conformance` | 40 passed, 0 failed |
| `valgrind_lsp` | rc 0: 0 memory errors, 1,720 bytes definitely lost (16 KiB budget) |
| `refactor_guard --check` | ok |
| `format_lint` | format and lint clean (1,049 files) |
| `services_smoke` | OK |
| `strict_c` | compiler self-build under `-Werror` ok |
| format / lint on changed files | clean |
| valgrind, `mtc rename` preview | 128 bytes in 2 blocks, both pre-existing `project.resolve_target` leaks (the same path leaks 74,796 bytes in `mtc repair`); the per-workspace leak was fixed in `2d23e94f` |

### LSP edit comparison

Driven over JSON-RPC against `mtc lsp`:

- `shadow.mt`, outer `x` at 2:9 → both the LSP and `mtc rename` return exactly
  two edits, `(2,9)` and `(6,12)`; the inner shadowed `x` is untouched in both.
- `multiline.mt`, inner `y` at 3:13 → the LSP returns only the declaration
  edit, while `mtc rename` also returns the use on line 5 inside the
  multi-line statement.  This is a pre-existing LSP limitation (its AST scope
  end under-approximates a multi-line last statement); the CLI engine's
  lexical refinement does not produce that partial rename.  The LSP rename
  path is unchanged by this branch.

## Transcripts

Preview of a shadowed binding (only the outer binding moves):

```text
$ mtc rename shadow.mt 2 9 y
rename x -> y  shadow.mt:2:9
plan: 2b9f6aadcd7bcf64eb8d35fbf57d222b2494449ccad7b9c0255020dc071a5d10  edits: 2
--- a/shadow.mt
+++ b/shadow.mt
@@ -1,6 +1,6 @@
 function f(flag: bool) -> int:
-    let x = 1
+    let y = 1
     if flag:
         let x = 2
         return x
-    return x
+    return y
```

Apply, then replay the same plan:

```text
$ mtc rename apply-shadow.mt 2 9 y --format json   # preview
plan_id=ca461f32dc68dfdb443ef8eb2a4bc0bfa9e0d507c68c8483d83edd0f10b09483
$ mtc rename apply-shadow.mt 2 9 y --apply ca461f32dc68dfdb443ef8eb2a4bc0bfa9e0d507c68c8483d83edd0f10b09483
rename apply: applied  plan ca461f32dc68dfdb443ef8eb2a4bc0bfa9e0d507c68c8483d83edd0f10b09483
new sha256: 3a9f0dda4faa932b5bf5b4ff522a1b3bb21a691814753c9ac49564ca7ae5e40f
$ mtc rename apply-shadow.mt 2 9 y --apply ca461f32dc68dfdb443ef8eb2a4bc0bfa9e0d507c68c8483d83edd0f10b09483
"status": "refused",
"code": "rename/same-name",
"message": "new name is identical to the current name"
```

A capture refusal:

```text
$ mtc rename capture_out.mt 2 9 bonus --format json
refused rename/capture - a renamed occurrence would be captured by an inner binding of the new name
```

## Limitations

- One file, one ordinary function-local `let`/`var` binding: no multi-file or
  project-wide rename, moves, signature or type changes, parameters,
  destructuring, loop or match-arm bindings, or inline declarations.
- The scope model is line/block based.  A same-named binding in the target's
  scope that is not a plain top-of-line declaration, a guarded `let ... else:`,
  a block-opening initializer, or a declaration statement that names the
  binding again is refused (`rename/ambiguous-scope`) rather than guessed.
- `COLUMN` is a 1-based UTF-8 byte column (the compiler's diagnostic unit),
  not a UTF-16 or grapheme column.
- The cursor must sit on a plain identifier occurrence; interpolation
  identifiers are renamed but cannot themselves be the cursor position.
- Hover types are compared before the write; the post-write check compares
  parse cleanliness, the semantic diagnostic count and mapped bindings.
- No build or test suite is run automatically after apply.
