# Planning Status

Current project line: **0.26.0** (`main`, local tag `v0.26.0`).  The affine,
drop-hook and owned-teardown work is archived on `archive/post-0.18`.

## Authoritative documents

- `docs/language-manual.md` and `README.md` — current language surface.
- `docs/language-design.md` — design direction and non-goals.
- `docs/self-host-plan.md` — compiler status, gates and session ledger; its
  “Status at a glance” table is historical, and the 0.26.0 status section is
  current.
- `docs/refactoring.md` — structural protocol and current baseline.
- `docs/language-audit.md` — historical 0.7.2 audit plus the 0.26.0 update.
- `docs/lsp-enhancement-plan.md` — LSP scope and deliberate skips.
- `docs/plan-status.md` — this file; plan and roadmap status.

## Active work

- **0.26 final review**: language semantics are frozen; the current work is
  review feedback and game-facing validation. The old 0.24/0.25 roadmaps are
  archived.
- **Vertical slice**: `examples/ecs_audio_assets_smoke.mt` cooks a pack,
  loads it, joins ECS components, and plays/stops a SoundBank voice under Xvfb.
- **Asset pipeline**: packed font and shader loaders, an Xvfb runtime gate, and
  `mtc assets` package cooking are landed; model loading and external generators
  are deliberately deferred until a concrete workflow exists.
- **Audio**: fixed-capacity voice/bus mixer state, a raylib sound bank
  backend, and Tetris integration are landed. Miniaudio-specific streaming is
  blocked on toolchain linkage and is not a pending std task.
- **ECS**: generational entity handles, the free-list allocator, sparse
  component tables, present-row queries, two/three-table joins, and dense
  single-component archetype storage are landed. Richer query plans are deferred
  until a game needs a specific shape.
- **`own[T]`**: manual-only ownership is landed; automatic scope cleanup and
  container auto-drop are removed.  The linter still warns about explicit
  release leaks/doubles.
- **Language contract**: integer `+`/`-`/`*` wrap two's-complement under
  `-fwrapv`; division/modulo by zero is a documented runtime fault. A
  spec-derived wrap conformance case is landed, generated C carries the
  required `-fwrapv` notice, and the explicit own-to-raw escape is
  `heap.own_to_ptr`.
- **`post-0.25.5-reprioritization.md`**: the vertical slice, numeric contract,
  strict default, and ownership polish are complete. Only `strict_inference`
  and the two known conformance gaps (generic value parameters in function
  bodies; non-nullable `== null` diagnostics) remain. Conformance now meets the
  **60-case** target.
- **`mtc-semantic-runtime-hardening.md`**: partially implemented hardening
  program; use only the remaining items that are still reproducible on 0.26.

## Retired or superseded

| Plan | Status |
| --- | --- |
| `affine-value-locals.md` | Rejected; affine ownership reverted. |
| `own-lifetime-completion.md` | Superseded by manual-only `own[T]`; automatic cleanup was removed. Historical record only. |
| `language-docs-raii-sync.md` | Obsolete drop-hook premise; only the docs/index example fix was relevant and is applied. |
| `self-host-completion.md`, `finish-self-host-full-parity.md`, `finish-self-host-parity.md`, `self-host-full-parity.md`, `selfhost-full-parity.md` | Obsolete after Ruby host retirement; the self-host is the compiler. |
| `ir-typeid-arena-refactor.md` | Superseded; the TypeId layer and IR arena direction were removed or closed. |
| `box2d-3.2-migration.md` | Done. |
| `dap-vscode-parity.md` | Done; only optional manual F5 smoke remains. |
| `compact-self-host-plan.md`, `unify-self-host-planning.md` | Executed; the self-host plan is consolidated. |
| `selfhost-c4-lsp-parse-regions.md`, `selfhost-refactor-safety-suite.md` | Landed as the current LSP/refactor instrumentation. |
| `simple-line-roadmap-and-own.md`, `mtc-next-priorities.md` | Superseded by the 0.26 review state; archived. |

## Other projects

These are not Milk Tea plans and are left untouched:
`hard-blockers-foundation.md`, `critter-combat-poc.md`,
`story-teller-llm-studio.md`.
