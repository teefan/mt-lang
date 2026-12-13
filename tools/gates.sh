#!/usr/bin/env bash
# gates.sh — pick (and optionally run) the gate set a change actually needs.
#
# The parity program's gates are tiered so iteration stays cheap and the
# expensive proofs run once per commit:
#
#   tier 1  iteration, minutes   — a dev build plus the focused sweep(s) for
#                                  the area being changed
#   tier 2  once per commit      — the hard proofs (bootstrap fixed point) and
#                                  the wide sweeps, run against the frozen
#                                  sources
#
# Areas are inferred from `git diff --name-only` (or given with --areas).
# Discovery is the default; use --run to execute the list in order.
#
# Usage:
#   tools/gates.sh [--areas a,b,c] [--diff REF] [--tier 1|2|all] [--only id,…]
#                  [--run] [--quiet]
#
#   --areas LIST   comma-separated areas (analyzer,linter,lsp,codegen,parser,
#                  loader,cli,formatter,std,examples,bindings,dap,docs,tools,
#                  hygiene,refactor,…)
#   --diff REF     infer the areas from `git diff REF --name-only` (default HEAD)
#   --tier N       print/run only that tier (default all)
#   --only LIST    restrict to these gate ids (comma-separated)
#   --run          execute (default: print the plan)
#   --quiet        print only the run summary
#
#   JOBS=N         parallel workers for the examples sweep (default 1,
#                  capped at 8); the full CI gate uses 4.
#
# Every gate writes tmp/gates/<id>.log.  A "hard" gate stops the run when it
# fails; a "meter" gate always continues — its numbers are compared by hand
# (the corpus-wide counters are expected to carry known differences).
#
# Session rules this script encodes:
#   * Rebuild before measuring (tier 1 starts with the dev build; tier 2 with
#     the bootstrap, which produces the stage2 every later gate uses).
#   * Iterate on tier 1, prove once per batch: the per-fix loop is the dev
#     build + the focused sweeps (seconds warm); the tier-2 proofs (bootstrap
#     fixed point, test/mt, examples) run on the frozen sources once per
#     landed batch, not once per fix.
#   * Never edit sources while a gate runs — bootstrap compiles the working
#     tree, so a mid-run edit silently corrupts the result.
#   * Do not re-measure a baseline the previous session verified at this same
#     commit; measure only the classes your change can move.
#   * Touch unrelated gates (linter, LSP, CLI, formatter, bindings) only when
#     the diff reaches those subsystems — area inference already does this.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

AREA_LIST=""
DIFF_REF=""
TIER="all"
ONLY=""
DO_RUN=0
QUIET=0

while [ $# -gt 0 ]; do
    case "$1" in
        --areas) AREA_LIST="${2:-}"; shift 2 ;;
        --diff)  DIFF_REF="${2:-}"; shift 2 ;;
        --tier)  TIER="${2:-}"; shift 2 ;;
        --only)  ONLY="${2:-}"; shift 2 ;;
        --run)   DO_RUN=1; shift ;;
        --quiet) QUIET=1; shift ;;
        -h|--help) sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "gates.sh: unknown option $1" >&2; exit 2 ;;
    esac
done

# ── area inference ──────────────────────────────────────────────────────────

infer_area() {
    local f="$1"
    case "$f" in
        projects/mtc/src/mtc/semantic/*)          echo analyzer ;;
        projects/tetris/*)                       echo examples ;;
        projects/bounce/*)                       echo examples ;;
        projects/arena/*)                        echo examples ;;
        projects/collect/*)                      echo examples ;;
        projects/showcase/*)                     echo examples ;;
        projects/mtc/src/mtc/linter/*)            echo linter ;;
        projects/mtc/src/mtc/lsp/*)               echo lsp ;;
        projects/mtc/src/mtc/lowering/*|projects/mtc/src/mtc/c_backend/*|projects/mtc/src/mtc/c_naming.mt|projects/mtc/src/mtc/pretty_printer/*) echo codegen ;;
        projects/mtc/src/mtc/parser/*)            echo parser ;;
        projects/mtc/src/mtc/lexer/*)             echo parser ;;
        projects/mtc/src/mtc/loader/*)            echo loader ;;
        projects/mtc/src/mtc/formatter/*)         echo formatter ;;
        projects/mtc/src/mtc/dap/*)               echo dap ;;
        projects/mtc/src/mtc/imported_bindings/*|projects/mtc/src/mtc/bindgen.mt|projects/mtc/src/mtc/bindgen/*|bindings/*|lib/milk_tea/bindings/*) echo bindings ;;
        projects/mtc/src/mtc/packages/*)          echo packages ;;
        projects/mtc/src/mtc/docs_cli.mt|projects/mtc/src/mtc/docs_app.mt|projects/mtc/src/mtc/docs_public/*) echo docs_cli ;;
        projects/mtc/src/mtc/wasm*.mt|projects/mtc/src/mtc/wasm/*) echo wasm ;;
        projects/mtc/src/mtc/toolchain_cli.mt)    echo toolchain ;;
        projects/mtc/src/mtc/main.mt|projects/mtc/src/mtc/build*.mt|projects/mtc/src/mtc/build_cache.mt) echo cli ;;
        projects/mtc/src/mtc/main/*)              echo cli ;;
        projects/mtc/src/mtc/*)                   echo compiler_core ;;
        projects/mtc/test/*|test/mt/*)            echo tests ;;
        tools/golden/*|tools/lib/golden.rb)       echo oracles ;;
        tools/cli_parity.rb|tools/diag_parity.rb|tools/lint_parity.rb|tools/format_parity.rb) echo oracles ;;
        tools/lib/refactor_guard.rb)               echo refactor_tools ;;
        conformance/*|tools/conformance.rb|tools/strict_types_census.rb) echo conformance ;;
        tools/split_build.rb|tools/watch_smoke.rb) echo codegen ;;
        std/*)                                    echo std ;;
        examples/*)                               echo examples ;;
        docs/*)                                   echo docs ;;
        skills/*)                                 echo docs ;;
        ## Top-level prose needs no gate run; `other` stays reserved for a path
        ## nobody classified, which the area check now rejects.
        *.md|LICENSE|AUTHORS|.gitattributes|.gitignore) echo docs ;;
        vendor/bootstrap/*)                       echo bootstrap ;;
        tools/refactor_guard.rb|tools/refactor_baseline.json|tools/test/refactor_guard_test.rb) echo refactor_tools ;;
        config/upstream_versions.yml)              echo bindings; echo examples ;;
        .github/workflows/*|.github/actions/*)      echo tools ;;
        tools/*)                                  echo tools ;;
        *)                                        echo other ;;
    esac
}

if [ -n "$AREA_LIST" ]; then
    AREAS="$(printf '%s' "$AREA_LIST" | tr ',' ' ')"
else
    ref="${DIFF_REF:-HEAD}"
    changed="$(git -C "$ROOT" diff "$ref" --name-only 2>/dev/null || true)"
    if [ -z "$changed" ]; then
        echo "gates.sh: no changes vs $ref — pass --areas or --diff REF" >&2
        exit 2
    fi
    AREAS="$(printf '%s\n' "$changed" | while read -r f; do [ -n "$f" ] && infer_area "$f"; done | sort -u | tr '\n' ' ')"
    # An unclassified path used to fall through to `other`, whose gate list is
    # empty: a compiler change could plan no build, no test and no oracle.  Say
    # so instead of reporting success.
    case " $AREAS " in
        *" other "*)
            echo "gates.sh: unclassified path(s) in the diff; add a case to infer_area:" >&2
            printf '%s\n' "$changed" | while read -r f; do
                [ -n "$f" ] && [ "$(infer_area "$f")" = "other" ] && echo "  $f" >&2
            done
            exit 2
            ;;
    esac
fi

# ── gate catalog ────────────────────────────────────────────────────────────

gate_kind() {
    case "$1" in
        bootstrap|test_mt|dev_build|dev_tests|dap|tools_check|bindings|wasm_smoke|docs_smoke|refactor_guard|guard_tests|golden_cli|golden_diag|golden_lint|golden_format|examples|format_lint|strict_c|box2d_smoke|sdcpp_smoke|async_smoke|tetris_smoke|bounce_smoke|arena_smoke|collect_smoke|showcase_smoke|packed_assets_smoke|hot_reload_smoke|audio_bank_smoke|assets_cook|ecs_audio_assets_smoke|lsp_conformance|strict_types|conformance|split_build|watch_smoke) echo hard ;;
        *) echo meter ;;
    esac
}

gate_tier() {
    case "$1" in
        dev_build|dev_tests|tools_check|refactor_guard|guard_tests) echo 1 ;;
        strict_types|conformance|split_build|watch_smoke) echo 2 ;;
        *) echo 2 ;;
    esac
}

gate_label() {
    case "$1" in
        dev_build)      echo "dev build + IR verify to tmp/mtc-dev from the seed (~1 min)" ;;
        dev_tests)      echo "self-host suite, one process per file (~1 min)" ;;
        bootstrap)      echo "bootstrap --fast: 3 stage builds + fixed point (~2 min)" ;;
        test_mt)        echo "test/mt under stage2 (225 files / 0 failed, 4 workers)" ;;
        golden_cli)     echo "recorded CLI oracle (265 cases)" ;;
        golden_diag)    echo "recorded diagnostics oracle (std+examples)" ;;
        golden_lint)    echo "recorded lint oracle (corpus)" ;;
        golden_format)  echo "recorded formatter oracle (all modes)" ;;
        format_lint)    echo "repository format + default-lint hygiene (917 files)" ;;
        strict_c)       echo "compiler self-build under cc -Werror (zero default C warnings)" ;;
        wasm_smoke)     echo "wasm preview end-to-end (HTTP/signal smoke)" ;;
        docs_smoke)     echo "docs server end-to-end (routes/SIGINT smoke)" ;;
        refactor_guard) echo "structural guard: layering/naming/markers (strict ratchet)" ;;
        strict_types)  echo "strict assignability census (zero remaining)" ;;
        conformance)   echo "spec-derived conformance cases" ;;
        split_build)   echo "multi-TU split build + split-compiler suites" ;;
        watch_smoke)   echo "watch loop: leaf rebuild + object reuse + no-growth soak" ;;
        guard_tests)    echo "refactor guard unit tests" ;;
        examples)       echo "example emit-c/check sweep: every examples/**/*.mt (319)" ;;
        box2d_smoke)    echo "box2d 3.2 headless binding smoke (build + run)" ;;
        sdcpp_smoke)    echo "stable-diffusion.cpp headless binding smoke (build + run)" ;;
        async_smoke)    echo "async example run smoke (CPS resume + loop guard)" ;;
        tetris_smoke)   echo "tetris runtime smoke under Xvfb (build + 5 frames)" ;;
        bounce_smoke)   echo "bounce 2D game smoke under Xvfb (120 + 1800 frames, sim advances)" ;;
        arena_smoke)    echo "arena 2D game smoke under Xvfb (y-sorted draw list, 120 + 1800 frames)" ;;
        collect_smoke)  echo "collect 2D game smoke under Xvfb (textures + std.input + alpha, 120 + 1800)" ;;
        showcase_smoke) echo "showcase game smoke: every framework module (world/ecs/app/screen/render/motion/replay/settings)" ;;
        packed_assets_smoke) echo "packed font/shader load smoke under Xvfb" ;;
        hot_reload_smoke) echo "shared plugin build/load/call smoke" ;;
        audio_bank_smoke) echo "raylib sound bank runtime smoke" ;;
        assets_cook) echo "mtc assets package cooking smoke" ;;
        ecs_audio_assets_smoke) echo "ECS + cooked assets + SoundBank runtime smoke" ;;
        lsp_conformance) echo "LSP 3.18 spec conformance (explicit assertions)" ;;
        valgrind_lsp)   echo "valgrind over an LSP drive (0 memory errors, <=16 KiB leak budget)" ;;
        neovim)         echo "headless-Neovim smoke (when tmp/ has the script)" ;;
        soak)           echo "long-session soak meter (~25 s): RSS slope for mixed requests" ;;
        bindings)       echo "imported-bindings --all --check (30/30)" ;;
        dap)            echo "DAP smoke + async launch-order probe (lldb-dap required)" ;;
        tools_check)    echo "Ruby/bash syntax check for the tools/ harnesses" ;;
        *)              echo "$1" ;;
    esac
}

gate_cmd() {
    case "$1" in
        dev_build)     echo "\"$(tools/bootstrap.sh --print-stage0)\" build projects/mtc -I . --no-cache -o tmp/mtc-dev && tmp/mtc-dev lower --verify-ir projects/mtc/src/mtc/main.mt -I . >/dev/null" ;;
        dev_tests)     echo "gates_dev_tests" ;;
        bootstrap)     echo "tools/bootstrap.sh --fast" ;;
        test_mt)       echo "build/stage2/mtc test test/mt -I . --jobs 4" ;;
        golden_cli)    echo "ruby tools/cli_parity.rb --expect tools/golden/cli.json -q" ;;
        golden_diag)   echo "ruby tools/diag_parity.rb check std examples --expect tools/golden/diag.json -q" ;;
        golden_lint)   echo "ruby tools/lint_parity.rb --expect tools/golden/lint.json -q" ;;
        golden_format) echo "ruby tools/format_parity.rb all -j 4 --expect tools/golden/format.json -q" ;;
        format_lint)   echo "tools/format_lint.sh" ;;
        strict_c)      echo "gates_strict_c" ;;
        examples)      echo "gates_examples" ;;
        box2d_smoke)   echo "gates_box2d_smoke" ;;
        sdcpp_smoke)   echo "gates_sdcpp_smoke" ;;
        async_smoke)   echo "gates_async_smoke" ;;
        bounce_smoke)  echo "gates_bounce_smoke" ;;
        arena_smoke)   echo "gates_arena_smoke" ;;
        collect_smoke) echo "gates_collect_smoke" ;;
        showcase_smoke) echo "gates_showcase_smoke" ;;
        assets_cook)   echo "gates_assets_cook" ;;
        tetris_smoke)  echo "gates_tetris_smoke" ;;
        packed_assets_smoke) echo "gates_packed_assets_smoke" ;;
        hot_reload_smoke) echo "gates_hot_reload_smoke" ;;
        audio_bank_smoke) echo "gates_audio_bank_smoke" ;;
        ecs_audio_assets_smoke) echo "gates_ecs_audio_assets_smoke" ;;
        lsp_conformance) echo "ruby tools/lsp_conformance.rb --bin build/stage2/mtc" ;;
        valgrind_lsp)  echo "if command -v valgrind >/dev/null; then gates_valgrind; else echo 'skipped: valgrind not installed'; fi" ;;
        neovim)        echo "gates_neovim" ;;
        soak)          echo "ruby tools/lsp_soak.rb --quiet" ;;
        bindings)      echo "build/stage2/mtc imported-bindings --all --check && tools/rebind_binding.rb stable_diffusion --check --self build/stage2/mtc" ;;
        dap)           echo "ruby tools/dap_smoke.rb && ruby tools/dap_async_probe.rb" ;;
        wasm_smoke)    echo "ruby tools/wasm_smoke.rb --self build/stage2/mtc" ;;
        docs_smoke)    echo "ruby tools/docs_smoke.rb --self build/stage2/mtc" ;;
        refactor_guard) echo "ruby tools/refactor_guard.rb --check --strict --ratchet -q" ;;
        strict_types)  echo "ruby tools/strict_types_census.rb --self build/stage2/mtc --fail-on-warning -q --jobs 4" ;;
        conformance)   echo "ruby tools/conformance.rb --self build/stage2/mtc" ;;
        split_build)   echo "ruby tools/split_build.rb --self build/stage2/mtc --jobs 4" ;;
        watch_smoke)   echo "ruby tools/watch_smoke.rb --self build/stage2/mtc --soak 100" ;;
        guard_tests)   echo "ruby tools/test/refactor_guard_test.rb" ;;
        tools_check)   echo "for f in tools/*.rb tools/lib/*.rb tools/test/*.rb; do ruby -c \"\$f\" >/dev/null || exit 1; done; bash -n tools/gates.sh tools/bootstrap.sh tools/release.sh tools/release_smoke.sh tools/release_container_smoke.sh && echo 'tools syntax ok'" ;;
        *)             echo "true" ;;
    esac
}

gate_summary() {
    case "$1" in
        dev_build|bootstrap|dev_tests|test_mt) echo "fixed point|test file|built projects" ;;
        golden_cli)     echo "^cases=" ;;
        golden_diag)    echo "^mode=" ;;
        golden_lint)    echo "^files=" ;;
        golden_format)  echo "^modes=" ;;
        format_lint)    echo "^format_lint: format and lint clean" ;;
        strict_c)       echo "^strict-c:" ;;
        examples)       echo "^examples ok=" ;;
        box2d_smoke)    echo "^box2d smoke:" ;;
        sdcpp_smoke)    echo "^stable-diffusion smoke:" ;;
        async_smoke)    echo "^async smoke:" ;;
        assets_cook)    echo "^assets cook:" ;;
        ecs_audio_assets_smoke) echo "^ecs audio assets smoke:" ;;
        tetris_smoke)   echo "^tetris smoke:" ;;
        bounce_smoke)   echo "^bounce smoke:" ;;
        arena_smoke)    echo "^arena smoke:" ;;
        collect_smoke)  echo "^collect smoke:" ;;
        showcase_smoke) echo "^showcase smoke:" ;;
        packed_assets_smoke) echo "^packed assets smoke:" ;;
        hot_reload_smoke) echo "^hot reload smoke:" ;;
        audio_bank_smoke) echo "^audio bank smoke:" ;;
        lsp_conformance) echo "^lsp conformance:" ;;
        valgrind_lsp)   echo "ERROR SUMMARY|skipped" ;;
        neovim)         echo "HOVER|Error|skipped" ;;
        soak)           echo "^label=" ;;
        bindings)       echo "verified|changed" ;;
        dap)            echo "^check |lldb-dap|stderr:" ;;
        refactor_guard) echo "^refactor_guard:" ;;
        strict_types)   echo "^strict-types census:" ;;
        conformance)    echo "^conformance:" ;;
        split_build)    echo "^split_build:" ;;
        watch_smoke)    echo "^watch smoke:" ;;
        guard_tests)    echo "runs, .* failures" ;;
        tools_check)    echo "tools syntax ok" ;;
        *)              echo "." ;;
    esac
}

# Self-host suite, one process per test file.  Each test file runs as its own
# `mtc test <file>` invocation, so the workers are independent — the test path
# does not touch the build cache.  (The runner names carry the process id, so
# parallel invocations share the test directory safely.)  Two robustness rules,
# both learned the hard way: the fan-out is
# capped at half the cores (a 16-wide run under browser memory pressure aborted
# debug_info_test.mt, which passes serially), and a failing file is re-run once,
# alone, before it counts.
gates_dev_tests() {
    local d="tmp/gate-dev-tests" f name rc=0 failed=0 n=0
    local files=(projects/mtc/test/*.mt)
    local jobs=$(( $(nproc) / 2 ))
    [ "$jobs" -gt 4 ] && jobs=4
    [ "$jobs" -lt 1 ] && jobs=1
    rm -rf "$d"; mkdir -p "$d"
    printf '%s\n' "${files[@]}" \
        | xargs -P "$jobs" -I{} bash -c '
            f="$1"; d="$2"; name="$(basename "$f")"
            tmp/mtc-dev test "$f" -I . -I projects/mtc/src --timeout 120 \
                > "$d/$name.log" 2>&1
            echo $? > "$d/$name.rc"
        ' _ {} "$d"
    for f in "${files[@]}"; do
        name="$(basename "$f")"
        if [ "$(cat "$d/$name.rc")" != 0 ]; then
            tmp/mtc-dev test "$f" -I . -I projects/mtc/src --timeout 120 \
                > "$d/$name.log" 2>&1
            echo $? > "$d/$name.rc"
        fi
    done
    for f in "${files[@]}"; do
        name="$(basename "$f")"
        cat "$d/$name.log"
        n=$((n + 1))
        [ "$(cat "$d/$name.rc")" = 0 ] || { rc=1; failed=$((failed + 1)); }
    done
    echo "$n test file(s), $failed failed"
    rm -rf "$d"
    return $rc
}

# Strict C warning gate.  The compiler self-build is the representative corpus:
# it covers the compiler, std, the generated bindings, and the widest set of
# codegen paths.  Default C warnings are exactly the class that used to hide
# behind a successful cached build (const-qualifier discards, deprecated APIs,
# oversized literals, scalar braces), so `-Werror` with no `-Wall`/`-Wextra`
# promotion gates the class the census measured.
gates_strict_c() {
    local wrapper="tmp/cc-strict-c" bin="tmp/mtc-strict-c"
    cat > "$wrapper" <<'EOF'
#!/bin/sh
exec "${CC:-cc}" -Werror "$@"
EOF
    chmod +x "$wrapper"
    timeout 900 tmp/mtc-dev build projects/mtc -I . --no-cache --cc "$wrapper" -o "$bin" || return 1
    echo "strict-c: compiler self-build under -Werror ok"
}

# Inline example sweep: every example must emit C successfully.  The host
# comparison is gone with the host; a compile failure is a hard gate failure.
#
# `examples/raylib/**` and `examples/box3d/**` are included: they were outside
# every build gate, and that is exactly where a call to a nonexistent raylib
# symbol (`rl.image_draw`) survived unnoticed until the imported-member check
# found it (session 160).  A file whose first line is `external` is a raw
# binding module, not a program, so it is checked rather than emitted.
#
# One example per worker.  stdout is discarded because `emit-c` writes the
# generated C there; only the diagnostics are kept for the failure summary.
gates_example_run() {
    local f="$1" d="$2" name
    name="$(printf '%s' "$f" | tr '/' '_')"
    if [ "$(head -1 "$f")" = "external" ]; then
        # Raw ABI module: validate it, there is no program to emit.
        timeout 120 build/stage2/mtc check "$f" 2> "$d/$name.log" >/dev/null
    else
        timeout 120 build/stage2/mtc emit-c "$f" 2> "$d/$name.log" >/dev/null
    fi
    echo $? > "$d/$name.rc"
}

gates_example_report() {
    local f="$1" d="$2" name
    name="$(printf '%s' "$f" | tr '/' '_')"
    if [ ! -f "$d/$name.rc" ]; then
        echo "FAIL $f: worker produced no result"
        return 1
    fi
    if [ "$(cat "$d/$name.rc")" != 0 ]; then
        echo "FAIL $f: $(head -1 "$d/$name.log" 2>/dev/null)"
        return 1
    fi
    return 0
}

gates_examples() {
    local rc=0 ok=0 failed=0 f
    local jobs="${JOBS:-1}"
    case "$jobs" in
        ''|*[!0-9]*) jobs=1 ;;
    esac
    [ "$jobs" -lt 1 ] 2>/dev/null && jobs=1
    [ "$jobs" -gt 8 ] && jobs=8

    local -a files=()
    mapfile -t files < <(find examples -name '*.mt' | sort)
    local d="tmp/gate-examples"
    rm -rf "$d"; mkdir -p "$d"

    if [ "${#files[@]}" -gt 0 ] && [ "$jobs" -gt 1 ]; then
        export -f gates_example_run
        printf '%s\n' "${files[@]}" \
            | xargs -d '\n' -P "$jobs" -I{} bash -c \
                'gates_example_run "$1" "$2"' _ {} "$d"
    else
        for f in "${files[@]}"; do
            [ -e "$f" ] || continue
            gates_example_run "$f" "$d"
        done
    fi

    for f in "${files[@]}"; do
        [ -e "$f" ] || continue
        if gates_example_report "$f" "$d"; then
            ok=$((ok + 1))
        else
            failed=$((failed + 1))
            rc=1
        fi
    done
    if [ "$rc" -eq 0 ]; then
        rm -rf "$d"
    fi
    echo "examples ok=$ok failed=$failed"
    return $rc
}

# Headless Box2D 3.2 binding smoke: builds and links libbox2d, then runs the
# API surface check.  No window or display is needed.
gates_box2d_smoke() {
    local bin="tmp/box2d-smoke"
    timeout 180 build/stage2/mtc build examples/box2d_api_smoke.mt -I . -o "$bin" || return 1
    timeout 30 bash -c "ulimit -v 20000000; ./$bin"
}

# Headless stable-diffusion.cpp binding smoke: the first run also builds the
# vendored engine (CUDA on a GPU host, CPU in CI), so allow the cold build.
gates_sdcpp_smoke() {
    local bin="tmp/sdcpp-smoke"
    timeout 1200 build/stage2/mtc build examples/stable_diffusion_smoke.mt -I . -o "$bin" || return 1
    timeout 60 bash -c "ulimit -v 20000000; ./$bin"
}

# Async examples must RUN, not merely emit C.  The examples sweep only compiles,
# which is why a CPS-resume defect (`await` inside a loop aborted at the loop
# guard, because the counter's initializer was skipped by the resume `goto`)
# survived every release until a C review found it.  These two print a pass
# count and exit 0; a regression shows up as rc 134 or a missing summary.
gates_async_smoke() {
    local rc=0 f out bin run_rc
    for f in examples/async_stress_test.mt examples/async_network_lobby.mt; do
        [ -e "$f" ] || continue
        bin="tmp/async-smoke-$(basename "$f" .mt)"
        if ! timeout 300 build/stage2/mtc build "$f" -I . -o "$bin" >/dev/null 2>&1; then
            echo "async smoke: FAIL build $f"
            rc=1
            continue
        fi
        out="$(timeout 120 bash -c "ulimit -v 20000000; ./$bin" 2>&1)"
        run_rc=$?
        if [ "$run_rc" -ne 0 ]; then
            echo "async smoke: FAIL run $f (rc=$run_rc)"
            printf '%s\n' "$out" | tail -3
            rc=1
        else
            printf 'async smoke: ok %s (%s)\n' "$(basename "$f")" \
                "$(printf '%s\n' "$out" | grep -E 'tests passed|SUCCESS' | tail -1)"
        fi
    done
    return $rc
}

# Tetris is the repository's complete game and was previously excluded from
# every build gate.  Build it and run a fixed number of real frames under Xvfb;
# the frame smoke exits deterministically instead of waiting for a window close.
gates_tetris_smoke() {
    local bin="$ROOT/tmp/tetris-smoke"
    local build_log="$ROOT/tmp/tetris-smoke-build.log"
    local out run_rc
    if ! command -v xvfb-run >/dev/null 2>&1; then
        echo "tetris smoke: xvfb-run is required"
        return 1
    fi
    if ! timeout 300 build/stage2/mtc build projects/tetris -I . -o "$bin" >"$build_log" 2>&1; then
        echo "tetris smoke: FAIL build"
        tail -5 "$build_log"
        return 1
    fi
    out="$(cd "$ROOT/projects/tetris" && MT_TETRIS_SMOKE_FRAMES=5 timeout 60 xvfb-run -a "$bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 0 ]; then
        # Tetris loads a sound at startup and correctly refuses to run when the
        # audio device or the sample is unavailable.  A CI runner has no audio
        # device, so the failure is the environment's, not the code's: skip
        # rather than fail, but say so loudly so the coverage gap is visible.
        if gates_audio_unavailable "$out"; then
            echo "tetris smoke: skipped (no audio device; the game requires one at startup)"
            return 0
        fi
        echo "tetris smoke: FAIL run (rc=$run_rc)"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    echo "tetris smoke: ok (5 frames)"
}

# The bounce game is the 2D-framework acceptance test: it uses no framework
# modules, so it proves the primitives (`entity`, `component_table`, `ecs`) are
# enough to write a playable game.  Two runs: a short one that proves it starts
# and draws, and a long one that proves the simulation actually advances (the
# game returns 1 if no brick was reached after 1800 fixed steps).
gates_bounce_smoke() {
    local bin="$ROOT/tmp/bounce-smoke"
    local build_log="$ROOT/tmp/bounce-smoke-build.log"
    local out run_rc
    if ! command -v xvfb-run >/dev/null 2>&1; then
        echo "bounce smoke: xvfb-run is required"
        return 1
    fi
    if ! timeout 300 build/stage2/mtc build projects/bounce -I . -o "$bin" >"$build_log" 2>&1; then
        echo "bounce smoke: FAIL build"
        tail -5 "$build_log"
        return 1
    fi
    out="$(cd "$ROOT/projects/bounce" && MT_BOUNCE_SMOKE_FRAMES=120 timeout 90 xvfb-run -a "$bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 0 ]; then
        echo "bounce smoke: FAIL short run (rc=$run_rc)"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    out="$(cd "$ROOT/projects/bounce" && MT_BOUNCE_SMOKE_FRAMES=1800 timeout 120 xvfb-run -a "$bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 0 ]; then
        echo "bounce smoke: FAIL simulation (rc=$run_rc) -- the ball never reached a brick"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    echo "bounce smoke: ok (120 + 1800 frames, bricks broken)"
}

gates_arena_smoke() {
    local bin="$ROOT/tmp/arena-smoke"
    local build_log="$ROOT/tmp/arena-smoke-build.log"
    local out run_rc
    if ! command -v xvfb-run >/dev/null 2>&1; then
        echo "arena smoke: xvfb-run is required"
        return 1
    fi
    if ! timeout 300 build/stage2/mtc build projects/arena -I . -o "$bin" >"$build_log" 2>&1; then
        echo "arena smoke: FAIL build"
        tail -5 "$build_log"
        return 1
    fi
    out="$(cd "$ROOT/projects/arena" && MT_ARENA_SMOKE_FRAMES=120 timeout 90 xvfb-run -a "$bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 0 ]; then
        echo "arena smoke: FAIL short run (rc=$run_rc)"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    out="$(cd "$ROOT/projects/arena" && MT_ARENA_SMOKE_FRAMES=1800 timeout 120 xvfb-run -a "$bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 0 ]; then
        echo "arena smoke: FAIL simulation (rc=$run_rc) -- a bullet never hit an enemy"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    echo "arena smoke: ok (120 + 1800 frames, y-sorted draw, bullets scored)"
}

gates_collect_smoke() {
    local bin="$ROOT/tmp/collect-smoke"
    local build_log="$ROOT/tmp/collect-smoke-build.log"
    local out run_rc
    if ! command -v xvfb-run >/dev/null 2>&1; then
        echo "collect smoke: xvfb-run is required"
        return 1
    fi
    if ! timeout 300 build/stage2/mtc build projects/collect -I . -o "$bin" >"$build_log" 2>&1; then
        echo "collect smoke: FAIL build"
        tail -5 "$build_log"
        return 1
    fi
    out="$(cd "$ROOT/projects/collect" && MT_COLLECT_SMOKE_FRAMES=120 timeout 90 xvfb-run -a "$bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 0 ]; then
        echo "collect smoke: FAIL short run (rc=$run_rc)"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    out="$(cd "$ROOT/projects/collect" && MT_COLLECT_SMOKE_FRAMES=1800 timeout 120 xvfb-run -a "$bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 0 ]; then
        echo "collect smoke: FAIL simulation (rc=$run_rc) -- no gem was collected"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    echo "collect smoke: ok (120 + 1800 frames, textured sprites, std.input, gem collection)"
}

gates_showcase_smoke() {
    local bin="$ROOT/tmp/showcase-smoke"
    local build_log="$ROOT/tmp/showcase-smoke-build.log"
    local out run_rc
    if ! command -v xvfb-run >/dev/null 2>&1; then
        echo "showcase smoke: xvfb-run is required"
        return 1
    fi
    # Cook the pack first: the game loads its wall sheet and frame table from it,
    # and the gate requires that path (exit 20 otherwise).  A build step that is not
    # run here would make the smoke test the fallback.
    if ! timeout 180 build/stage2/mtc assets projects/showcase -o "$ROOT/projects/showcase/assets.mtpack" >"$build_log" 2>&1; then
        echo "showcase smoke: FAIL asset cook"
        tail -5 "$build_log"
        return 1
    fi
    if ! timeout 300 build/stage2/mtc build projects/showcase -I . -o "$bin" >>"$build_log" 2>&1; then
        echo "showcase smoke: FAIL build"
        tail -5 "$build_log"
        return 1
    fi
    # `--split` must compile and link a raygui app.  The shared header includes
    # `raygui.h`, so the `-DRAYGUI_IMPLEMENTATION` define has to reach exactly
    # one unit; when it reached every unit, every object defined every raygui
    # function and the link failed.  Run one short frame set to prove the split
    # binary works, not merely that it links.
    local split_bin="$ROOT/tmp/showcase-smoke-split"
    if ! timeout 300 build/stage2/mtc build --split projects/showcase -I . -o "$split_bin" >>"$build_log" 2>&1; then
        echo "showcase smoke: FAIL split build"
        tail -5 "$build_log"
        return 1
    fi
    out="$(cd "$ROOT/projects/showcase" && MT_SMOKE_FRAMES=120 timeout 90 xvfb-run -a "$split_bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 0 ]; then
        echo "showcase smoke: FAIL split short run (rc=$run_rc)"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    # Settings persistence is a cross-tier contract: the 1800 run writes and the
    # 3600 run reads.  Start from a clean file so the writer's values are known.
    local settings_file="$ROOT/projects/showcase/tmp/showcase-settings.save"
    local replay_file="$ROOT/projects/showcase/tmp/showcase-replay.bin"
    rm -f "$settings_file" "$settings_file.tmp" "$replay_file"
    out="$(cd "$ROOT/projects/showcase" && MT_SMOKE_FRAMES=120 timeout 90 xvfb-run -a "$bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 0 ]; then
        echo "showcase smoke: FAIL short run (rc=$run_rc)"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    out="$(cd "$ROOT/projects/showcase" && MT_SMOKE_FRAMES=1800 timeout 120 xvfb-run -a "$bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 0 ]; then
        echo "showcase smoke: FAIL simulation (rc=$run_rc) -- no gem collected, camera did not follow, the draw list lost its order, a physics body never fell (7), the jointed plank never swung (8), the ramp was never used (9), the plank was never stood on (10), the minimap was never presented (11), it presented without the player's dot (12), the coin cues never varied in pitch (13), no wall was drawn through a terrain mask (14), every wall used one variant (15), the level data held no gems (16), the spawn pass did not create one entity per record (17), the level did not come from the map file (18), the map did not translate every cell (19), the wall art did not come from the cooked pack (20), the light map had no light (21), it had no gradient (22), the palette material did not resolve (23), it did not grade the frame (24), the locale tables did not load (25), the HUD label was not translated (26), a localized lookup missed every locale (27), the focus chain never wrapped (28), the settings list never scrolled (29), the text field took no typed input (30), the settings name row drew its catalogue key instead of its translation (31), the viewport fit was not applied on resize (39), the letterbox was not painted (40), the settings panel did not decompose into nine pieces (41), the help paragraph did not wrap (42), the outlined/markup text did not run (43), or the AI guard never chased (44)"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    out="$(cd "$ROOT/projects/showcase" && MT_SMOKE_FRAMES=3600 timeout 180 xvfb-run -a "$bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 0 ]; then
        echo "showcase smoke: FAIL long run (rc=$run_rc) -- settings were not restored (32), the restored volume was not applied (33), the restored shake setting was ignored (34), the save round-trip was not byte-identical (2), nav pathing failed (36-38), or an 1800-tier Phase E/AI check failed (39-44)"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    # Replay pair: 1200 frames reach the scripted jump and the settings demo.
    # Both runs start from a clean settings file so they see the same defaults.
    rm -f "$settings_file" "$settings_file.tmp" "$replay_file"
    out="$(cd "$ROOT/projects/showcase" && MT_SMOKE_FRAMES=1200 MT_SHOWCASE_REPLAY_RECORD=tmp/showcase-replay.bin timeout 150 xvfb-run -a "$bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 0 ] || [ ! -f "$replay_file" ]; then
        echo "showcase smoke: FAIL replay record (rc=$run_rc)"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    rm -f "$settings_file" "$settings_file.tmp"
    out="$(cd "$ROOT/projects/showcase" && MT_SMOKE_FRAMES=1200 MT_SHOWCASE_REPLAY_PLAY=tmp/showcase-replay.bin timeout 150 xvfb-run -a "$bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 0 ]; then
        echo "showcase smoke: FAIL replay playback (rc=$run_rc)"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    # Sabotage: zero the whole input payload of the first frame with a nonzero
    # key byte.  The entry layout is digest-then-input; keys are the first 512
    # bytes of the input, so pointer/axis noise cannot be mistaken for input.
    if ! ruby -e '
path = ARGV[0]
d = File.binread(path)
magic, version, count, input_size = d.unpack("V4")
abort "bad header" unless magic == 0x5052544D && version == 1 && input_size > 0
entry = 4 + input_size
target = nil
count.times do |i|
  off = 16 + i * entry
  keys = d.byteslice(off + 4, 512)
  if keys && keys.bytes.any? { |b| b != 0 }
    target = i
    d[off + 4, input_size] = "\0".b * input_size
    break
  end
end
abort "no key input found" if target.nil?
File.binwrite(path, d)
' "$replay_file"; then
        echo "showcase smoke: FAIL replay sabotage setup"
        return 1
    fi
    rm -f "$settings_file" "$settings_file.tmp"
    out="$(cd "$ROOT/projects/showcase" && MT_SMOKE_FRAMES=1200 MT_SHOWCASE_REPLAY_PLAY=tmp/showcase-replay.bin timeout 150 xvfb-run -a "$bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 35 ]; then
        echo "showcase smoke: FAIL replay sabotage (rc=$run_rc, expected 35)"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    rm -f "$replay_file"
    rm -f "$settings_file" "$settings_file.tmp"
    echo "showcase smoke: ok (120 + 1800 + 3600 + replay 1200 record/play/sabotage, screens + camera + particles + atlas + input + save + settings persist/apply + input replay + nav pathing + viewport + nine-slice + text wrappers + fsm/blackboard/steering guard + physics+bodies+joint + controller + minimap + voice pitch + autotile + spawn data + map import + atlas pack + lighting + material + locale + settings UI)"
}

# Packed fonts and shaders need a real GPU context.  Build the smoke, run it
# under Xvfb, and fail if either loader rejects the vendored font/shader.
gates_packed_assets_smoke() {
    local bin="$ROOT/tmp/packed-assets-smoke"
    local build_log="$ROOT/tmp/packed-assets-build.log"
    local out run_rc
    if ! command -v xvfb-run >/dev/null 2>&1; then
        echo "packed assets smoke: xvfb-run is required"
        return 1
    fi
    if ! timeout 300 build/stage2/mtc build examples/packed_assets_smoke.mt -I . -o "$bin" >"$build_log" 2>&1; then
        echo "packed assets smoke: FAIL build"
        tail -5 "$build_log"
        return 1
    fi
    out="$(timeout 60 xvfb-run -a "$bin" 2>&1)"
    run_rc=$?
    if [ "$run_rc" -ne 0 ]; then
        echo "packed assets smoke: FAIL run (rc=$run_rc)"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    echo "packed assets smoke: ok (font + shader)"
}

# Shared plugins exercise the same build path a hot-reload host uses.  Build
# the plugin with --kind shared, then load it from a normal executable and
# assert the exported function's value.
gates_hot_reload_smoke() {
    local plugin="$ROOT/tmp/hot-reload-plugin.so"
    local host="$ROOT/tmp/hot-reload-host"
    local build_log="$ROOT/tmp/hot-reload-build.log"
    if ! timeout 300 build/stage2/mtc build examples/hot_reload_plugin.mt -I . --kind shared -o "$plugin" >"$build_log" 2>&1; then
        echo "hot reload smoke: FAIL plugin build"
        tail -5 "$build_log"
        return 1
    fi
    if ! timeout 300 build/stage2/mtc build examples/hot_reload_host.mt -I . -o "$host" >>"$build_log" 2>&1; then
        echo "hot reload smoke: FAIL host build"
        tail -5 "$build_log"
        return 1
    fi
    MT_HOT_PLUGIN="$plugin" timeout 30 "$host"
    local rc=$?
    if [ "$rc" -ne 12 ]; then
        echo "hot reload smoke: FAIL run (rc=$rc, expected 12)"
        return 1
    fi
    echo "hot reload smoke: ok (shared plugin returned 12)"
}

# A CI runner has no audio device.  raylib reports this as three specific
# warnings and the sound load then fails, which the games correctly treat as a
# startup error.  That is the environment talking, not the code, so the audio
# gates report `skipped` rather than pass vacuously or fail wrongly.  The pattern
# is deliberately narrow: a segfault or an assertion does not match it.
AUDIO_UNAVAILABLE_PATTERN='Failed to create buffer|Failed to create data conversion pipeline|Device could not be closed, not currently initialized'

gates_audio_unavailable() {
    grep -qE "$AUDIO_UNAVAILABLE_PATTERN" <<<"$1"
}

gates_audio_bank_smoke() {
    local bin="$ROOT/tmp/audio-bank-smoke"
    local build_log="$ROOT/tmp/audio-bank-build.log"
    if ! command -v xvfb-run >/dev/null 2>&1; then
        echo "audio bank smoke: xvfb-run is required"
        return 1
    fi
    if ! timeout 300 build/stage2/mtc build examples/audio_bank_smoke.mt -I . -o "$bin" >"$build_log" 2>&1; then
        echo "audio bank smoke: FAIL build"
        tail -5 "$build_log"
        return 1
    fi
    local out
    out="$(timeout 30 xvfb-run -a "$bin" 2>&1)"
    local rc=$?
    if [ "$rc" -ne 0 ]; then
        if gates_audio_unavailable "$out"; then
            echo "audio bank smoke: skipped (no audio device)"
            return 0
        fi
        echo "audio bank smoke: FAIL run (rc=$rc)"
        printf '%s\n' "$out" | tail -8
        return 1
    fi
    echo "audio bank smoke: ok (play/stop/unload)"
}

gates_assets_cook() {
    local out="$ROOT/tmp/assets-cook-smoke.mtpack"
    rm -f "$out"
    if ! timeout 180 build/stage2/mtc assets projects/tetris -o "$out" >/tmp/assets-cook.log 2>&1; then
        echo "assets cook: FAIL command"
        tail -5 /tmp/assets-cook.log
        return 1
    fi
    if [ ! -s "$out" ]; then
        echo "assets cook: FAIL missing output"
        return 1
    fi
    rm -f "$out"
    echo "assets cook: ok"
}

gates_ecs_audio_assets_smoke() {
    local bin="$ROOT/tmp/ecs-audio-assets-smoke"
    local pack_path="$ROOT/tmp/ecs-audio-assets.mtpack"
    local log="$ROOT/tmp/ecs-audio-assets.log"
    if ! command -v xvfb-run >/dev/null 2>&1; then
        echo "ecs audio assets smoke: xvfb-run is required"
        return 1
    fi
    if ! timeout 180 build/stage2/mtc assets projects/tetris -o "$pack_path" >"$log" 2>&1; then
        echo "ecs audio assets smoke: FAIL cook"
        tail -5 "$log"
        return 1
    fi
    if ! timeout 300 build/stage2/mtc build examples/ecs_audio_assets_smoke.mt -I . -o "$bin" >>"$log" 2>&1; then
        echo "ecs audio assets smoke: FAIL build"
        tail -5 "$log"
        return 1
    fi
    MT_ECS_ASSETS="$pack_path" timeout 60 xvfb-run -a "$bin" >>"$log" 2>&1
    local rc=$?
    if [ "$rc" -ne 0 ]; then
        if gates_audio_unavailable "$(tail -20 "$log")"; then
            rm -f "$pack_path"
            echo "ecs audio assets smoke: skipped (no audio device)"
            return 0
        fi
        echo "ecs audio assets smoke: FAIL run (rc=$rc)"
        tail -8 "$log"
        return 1
    fi
    rm -f "$pack_path"
    echo "ecs audio assets smoke: ok"
}

gates_neovim() {
    local script="tmp/nvim_hover_smoke.lua"
    local target="${NEOVIM_TARGET:-$HOME/Projects/MilkTea/SimpleGame/docs/language_baseline.mt}"
    if [ ! -f "$script" ]; then echo "skipped: no tmp/nvim_hover_smoke.lua (session-local)"; return 0; fi
    if [ ! -f "$target" ]; then echo "skipped: no $target (set NEOVIM_TARGET)"; return 0; fi
    nvim --headless -u NONE -l "$script" build/stage2/mtc "$target" "${NEOVIM_LINE:-1586}" "${NEOVIM_COL:-15}"
}

gates_valgrind() {
    local wrapper="tmp/mtc-vg-gates.sh" log="tmp/mtc-vg-gates.log"
    cat > "$wrapper" <<EOF
#!/usr/bin/env bash
exec valgrind --error-exitcode=99 --leak-check=full --show-leak-kinds=definite --errors-for-leak-kinds=none --log-file=$ROOT/$log $ROOT/build/stage2/mtc "\$@"
EOF
    chmod +x "$wrapper"
    # The wrapper is the self *binary* (spawned with the `lsp` argument), not a
    # server kind — passing it as `--server` would run it with no arguments.
    ruby tools/lsp_parity.rb record --server self --self "$wrapper" --out tmp/lsp-self-vg-gates.json --stress --timeout 120 >/dev/null 2>&1
    local rc=$?
    grep -A3 "ERROR SUMMARY" "$log" | tail -2
    [ $rc -eq 0 ] || return $rc
    ! grep -qE "ERROR SUMMARY: [1-9]" "$log" || return 1
    # The LSP's linter/render paths intentionally keep small arena temporaries;
    # a real request-path regression is orders of magnitude larger.  Keep the
    # stress corpus under a 16 KiB definite-leak budget.
    local lost
    lost=$(sed -n 's/.*definitely lost: \([0-9,]*\) bytes.*/\1/p' "$log" | tail -1 | tr -d ',')
    if [ -n "$lost" ] && [ "$lost" -gt 16384 ]; then
        echo "lsp leak budget exceeded: ${lost} bytes definitely lost (limit 16384)"
        return 1
    fi
    echo "definitely lost: ${lost:-0} bytes (budget 16384)"
}

# ── area → gate mapping ─────────────────────────────────────────────────────

gates_for_area() {
    case "$1" in
        analyzer)  echo "dev_tests refactor_guard bootstrap strict_c test_mt strict_types conformance golden_cli golden_diag golden_lint examples valgrind_lsp neovim" ;;
        linter)    echo "dev_tests refactor_guard bootstrap test_mt golden_cli golden_diag golden_lint format_lint" ;;
        lsp)       echo "dev_tests refactor_guard bootstrap strict_c lsp_conformance valgrind_lsp neovim soak" ;;
        codegen)   echo "dev_tests refactor_guard bootstrap strict_c test_mt split_build watch_smoke examples" ;;
        parser)    echo "dev_tests refactor_guard bootstrap golden_cli golden_diag" ;;
        loader)    echo "dev_tests refactor_guard bootstrap strict_c test_mt golden_cli examples" ;;
        cli)       echo "dev_tests refactor_guard bootstrap strict_c test_mt watch_smoke golden_cli" ;;
        ## A top-level compiler file with no narrower home (`ir.mt`, `strings.mt`,
        ## `debug_map.mt`, `sexpr.mt`, …) feeds every stage, so it earns the full
        ## behaviour set rather than silently planning nothing.
        compiler_core) echo "dev_tests refactor_guard bootstrap strict_c test_mt strict_types conformance split_build watch_smoke golden_cli golden_diag golden_lint examples" ;;
        formatter) echo "dev_tests refactor_guard bootstrap golden_format format_lint" ;;
        hygiene)   echo "format_lint" ;;
        bindings)  echo "dev_tests refactor_guard bootstrap bindings box2d_smoke sdcpp_smoke" ;;
        dap)       echo "dev_tests refactor_guard bootstrap dap" ;;
        std)       echo "strict_c examples golden_lint format_lint box2d_smoke" ;;
        examples)  echo "examples format_lint box2d_smoke sdcpp_smoke async_smoke tetris_smoke bounce_smoke arena_smoke collect_smoke showcase_smoke packed_assets_smoke hot_reload_smoke audio_bank_smoke assets_cook ecs_audio_assets_smoke" ;;
        tests)     echo "dev_build dev_tests refactor_guard format_lint" ;;
        wasm)      echo "dev_tests refactor_guard bootstrap test_mt golden_cli wasm_smoke" ;;
        docs_cli)  echo "dev_tests refactor_guard bootstrap test_mt golden_cli docs_smoke" ;;
        packages|toolchain) echo "dev_tests refactor_guard bootstrap test_mt golden_cli" ;;
        tools)     echo "tools_check guard_tests refactor_guard" ;;
        conformance) echo "tools_check conformance strict_types" ;;
        oracles)   echo "tools_check golden_cli golden_diag golden_lint golden_format" ;;
        refactor_tools) echo "tools_check guard_tests refactor_guard" ;;
        refactor)  echo "dev_tests refactor_guard test_mt golden_cli" ;;
        docs|other) echo "" ;;
        *)         echo "bootstrap test_mt" ;;
    esac
}

GATES=""
for area in $AREAS; do
    for g in $(gates_for_area "$area"); do
        case " $GATES " in *" $g "*) ;; *) GATES="$GATES $g" ;; esac
    done
done
# The dev build leads the iteration tier; a docs/tools-only change has no gates.
[ -n "$GATES" ] && GATES="dev_build$GATES"

ordered=""
for t in 1 2; do
    [ "$TIER" = "all" ] || [ "$TIER" = "$t" ] || continue
    for g in $GATES; do
        [ "$(gate_tier "$g")" = "$t" ] || continue
        if [ -n "$ONLY" ]; then
            case ",$ONLY," in *",$g,"*) ;; *) continue ;; esac
        fi
        case " $ordered " in *" $g "*) ;; *) ordered="$ordered $g" ;; esac
    done
done
ordered="${ordered# }"

if [ -z "$ordered" ]; then
    echo "gates.sh: nothing to run (areas: ${AREAS:-none})"
    exit 0
fi

[ "$QUIET" = 1 ] || {
    echo "areas: $AREAS"
    echo "gates:"
    for g in $ordered; do
        printf '  [%s] %-14s %s\n' "$(gate_tier "$g")" "$g" "$(gate_label "$g")"
    done
}

[ "$DO_RUN" = 1 ] || exit 0

mkdir -p tmp/gates
overall=0
for g in $ordered; do
    cmd="$(gate_cmd "$g")"
    [ "$QUIET" = 1 ] || echo "── $g: $cmd"
    eval "$cmd" > "tmp/gates/$g.log" 2>&1
    rc=$?
    summary="$(grep -E "$(gate_summary "$g")" "tmp/gates/$g.log" 2>/dev/null | tail -2 | tr '\n' ' | ' | cut -c1-160)"
    printf '%-14s rc=%-3s %s\n' "$g" "$rc" "$summary"
    if [ "$(gate_kind "$g")" = "hard" ] && [ "$rc" != 0 ]; then
        echo "gates.sh: HARD gate failed: $g (log: tmp/gates/$g.log)" >&2
        # The log is captured, so a CI failure with no summary used to show
        # nothing at all.  Print the tail: it is the only diagnosis a remote
        # run gives.
        echo "── $g log (last 40 lines) ──" >&2
        tail -40 "tmp/gates/$g.log" >&2
        overall=1
        break
    fi
done
exit $overall
