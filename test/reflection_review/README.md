# Reflection review regressions

These are permanent runtime and diagnostic regressions from independent
reflection target-identity reviews. They live outside `test/mt` because each
case is a small multi-file program compiled and executed by a shell runner.

Run from the repository root with a built compiler:

```sh
test/reflection_review/run_all.sh tmp/mtc-dev
# or, after bootstrap:
test/reflection_review/run_all.sh build/stage2/mtc
```

`run_all.sh` executes:

- `round2/previous/run.sh` — the first independent review round: lexical
  reflection bindings, canonical owners, imported attributes, and attribute
  arguments.
- `round2/run.sh` — the second round: imported alias resolution, generic
  owners, selector resolution, and ordinary local shadowing.
- `round2/check-negative.sh` — the missing qualified selector diagnostic,
  including use-site location and the missing application identity.
- `round3/run.sh` — the third round: literal/nested/outer offset resolution,
  conditional folding with `else`, field-type comparison, local shadowing, and
  ambiguous bare attribute selectors.
- `round4/run.sh` — the fourth round: folded-branch lexical blocks, typed
  numeric casts, mixed compile-time/runtime condition chains, short-circuit
  effects, else/nested shadowing, and defer cleanup order.
- `round5/run.sh` — the fifth round: dead conditional-chain pruning,
  effectful predetermined conditions, else-if/else specialization, reflection
  predicates in ordinary call/local expressions, and nested-call controls.
- `round5/check-negative.sh` — the reachable unannotated field read remains a
  lowering diagnostic.
- `round6/run.sh` — the sixth round: shared typed reflection-bool lowering at
  the expression boundary, reflection predicates in assignments, returns,
  call arguments, locals and nested expressions, either comparison operand
  order, inferred and typed locals, and effectful getter evaluation.
- `round6/check-negative.sh` — a raw compile-time type handle in value position
  remains a lowering diagnostic.
- `round7/run.sh` — the seventh round: lexical value/type shadowing by locals
  and parameters, runtime effect and short-circuit preservation, either operand
  order, direct type-handle comparisons, and canonical imported qualified type
  identity with an unrelated same-name type in another module.
- `round7/check-negative.sh` — reserved built-in type names remain illegal
  value bindings.
- `round8/run.sh` — the eighth round: constructed generic type identity,
  specialized field handles, nested and cross-module generics, imported
  qualified types, runtime indexing, and generic function-call controls.

Each positive case compiles with `--no-cache`, runs under a timeout and virtual
memory cap, and diffs exact stdout. Negative cases require a non-timeout
compiler rejection and assert the diagnostic cause and location.
