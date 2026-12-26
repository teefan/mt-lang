#!/usr/bin/env bash
# gates.sh — pick (and optionally run) the gate set a change actually needs.
#
# The tiered gate program keeps iteration cheap and the expensive proofs
# deliberate:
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
source "$SCRIPT_DIR/valgrind_gate.sh"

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
        ## Deleted framework projects (session 283): the paths only appear in the
        ## removal diff, which needs no gate of its own.
        projects/arena/*|projects/bounce/*|projects/collect/*|projects/showcase/*) echo removed ;;
        projects/mtc/src/mtc/linter/*)            echo linter ;;
        projects/mtc/src/mtc/lsp/*)               echo lsp ;;
        projects/mtc/src/mtc/lowering/*|projects/mtc/src/mtc/c_backend/*|projects/mtc/src/mtc/c_naming.mt|projects/mtc/src/mtc/pretty_printer/*) echo codegen ;;
        projects/mtc/src/mtc/parser/*)            echo parser ;;
        projects/mtc/src/mtc/lexer/*)             echo parser ;;
        projects/mtc/src/mtc/loader/package_manifest.mt|projects/mtc/src/mtc/loader/path_resolver.mt) echo loader; echo android ;;
        projects/mtc/src/mtc/loader/*)            echo loader ;;
        projects/mtc/src/mtc/formatter/*)         echo formatter ;;
        projects/mtc/src/mtc/dap/*)               echo dap ;;
        projects/mtc/src/mtc/imported_bindings/*|projects/mtc/src/mtc/bindgen.mt|projects/mtc/src/mtc/bindgen/*|bindings/*|lib/milk_tea/bindings/*) echo bindings ;;
        projects/mtc/src/mtc/packages/*)          echo packages ;;
        projects/mtc/src/mtc/docs_cli.mt|projects/mtc/src/mtc/docs_app.mt|projects/mtc/src/mtc/docs_public/*) echo docs_cli ;;
        projects/mtc/src/mtc/wasm*.mt|projects/mtc/src/mtc/wasm/*) echo wasm ;;
        projects/mtc/src/mtc/android_pack.mt|tools/mtc_tools/cmd_android_smoke.mt) echo android ;;
        projects/mtc/src/mtc/toolchain_cli.mt)    echo toolchain ;;
        projects/mtc/src/mtc/build.mt)             echo cli; echo android ;;
        projects/mtc/src/mtc/main/build_cli.mt)     echo cli; echo android ;;
        projects/mtc/src/mtc/main.mt|projects/mtc/src/mtc/build*.mt|projects/mtc/src/mtc/build_cache.mt) echo cli ;;
        projects/mtc/src/mtc/query/*|projects/mtc/src/mtc/main/query_cli.mt|projects/mtc/src/mtc/main/context_cli.mt|projects/mtc/src/mtc/main/impact_cli.mt|projects/mtc/src/mtc/main/verify_cli.mt) echo services ;;
        tools/mtc_tools/cmd_services_smoke.mt)    echo services ;;
        projects/mtc/src/mtc/main/*)              echo cli ;;
        projects/mtc/src/mtc/pack/*)              echo cli ;;
        projects/mtc/src/mtc/*)                   echo compiler_core ;;
        projects/mtc/test/*|test/mt/*|test/reflection_review/*) echo tests ;;
        tools/golden/*|tools/mtc_tools/cmd_golden_*|tools/mtc_tools/golden_cli_*) echo oracles ;;
        tools/mtc_tools/refactor_guard.mt|tools/mtc_tools/cmd_refactor_guard.mt|tools/mtc_tools/cmd_guard_tests.mt) echo refactor_tools ;;
        conformance/*|tools/mtc_tools/cmd_conformance.mt|tools/mtc_tools/cmd_strict_types_census.mt) echo conformance ;;
        tools/mtc_tools/cmd_split_build.mt|tools/mtc_tools/cmd_watch_smoke.mt|tools/mtc_tools/split_build_*.mt|tools/mtc_tools/watch_smoke_*.mt) echo codegen ;;
        tools/mtc_tools/cmd_rebind_binding.mt) echo bindings ;;
        tools/mtc_tools/cmd_lsp_*.mt|tools/mtc_tools/lsp_*.mt|tools/mtc_tools/jsonrpc.mt) echo lsp ;;
        tools/mtc_tools/cmd_dap_*.mt|tools/mtc_tools/dap_*.mt) echo dap ;;
        tools/mtc_tools/cmd_wasm_smoke.mt) echo wasm ;;
        tools/mtc_tools/smoke_http_*.mt) echo wasm; echo docs_cli ;;
        tools/mtc_tools/cmd_docs_smoke.mt) echo docs_cli ;;
        std/fs.mt|std/c/fs.mt|std/c/fs_support.h|std/c/android_compat.h|std/fs/durable.mt|std/fs/durable.linux.mt|std/c/durable.mt|std/c/durable_support.h|std/android.mt|std/c/android.mt|std/c/android_support.h|std/crypto.mt|std/c/crypto.mt|std/c/crypto.android.mt|std/c/crypto_support.h|std/tls.mt|std/c/tls.mt|std/c/tls.android.mt|std/c/tls_mbedtls_support.h|std/c/tls.windows.mt|std/c/net.mt|std/c/net_support.h|std/http.mt|std/http/*|std/gzip.mt|std/c/zlib.mt|std/c/zlib_support.h|std/sqlite3.mt|std/c/sqlite3.mt) echo std; echo android ;;
        projects/mtc/src/mtc/upstream_sources.mt) echo bindings; echo android ;;
        std/*)                                    echo std ;;
        examples/*)                               echo examples ;;
        docs/*)                                   echo docs ;;
        skills/*)                                 echo docs ;;
        ## Top-level prose needs no gate run; `other` stays reserved for a path
        ## nobody classified, which the area check now rejects.
        *.md|LICENSE|AUTHORS|.gitattributes|.gitignore) echo docs ;;
        vendor/bootstrap/*)                       echo bootstrap ;;
        tools/refactor_baseline.json) echo refactor_tools ;;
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
        bootstrap|test_mt|dev_build|dev_tests|dap|tools_check|bindings|wasm_smoke|docs_smoke|services_smoke|android_smoke|refactor_guard|guard_tests|golden_cli|golden_diag|golden_lint|golden_format|examples|format_lint|strict_c|box2d_smoke|clay_smoke|clay_visual|sdcpp_smoke|gen_editor_smoke|async_smoke|tetris_smoke|packed_assets_smoke|hot_reload_smoke|audio_bank_smoke|assets_cook|ecs_audio_assets_smoke|lsp_conformance|strict_types|conformance|split_build|watch_smoke|reflection_review) echo hard ;;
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
        test_mt)        echo "test/mt under stage2 (250 files / 0 failed, 4 workers)" ;;
        reflection_review) echo "independent reflection review regressions (rounds 2-5)" ;;
        golden_cli)     echo "recorded CLI oracle (300 cases)" ;;
        golden_diag)    echo "recorded diagnostics oracle (std+examples)" ;;
        golden_lint)    echo "recorded lint oracle (corpus)" ;;
        golden_format)  echo "recorded formatter oracle (all modes)" ;;
        format_lint)    echo "repository format + default-lint hygiene (919 files)" ;;
        strict_c)       echo "compiler self-build under cc -Werror (zero default C warnings)" ;;
        wasm_smoke)     echo "wasm preview end-to-end (HTTP/signal smoke)" ;;
        docs_smoke)     echo "docs server end-to-end (routes/SIGINT smoke)" ;;
        services_smoke) echo "query/context/impact/verify services end-to-end smoke" ;;
        android_smoke)  echo "android APK build/verify/device smoke (skips without SDK/NDK)" ;;
        refactor_guard) echo "structural guard: layering/naming/markers (strict ratchet)" ;;
        strict_types)  echo "strict assignability census (zero remaining)" ;;
        conformance)   echo "spec-derived conformance cases" ;;
        split_build)   echo "multi-TU split build + split-compiler suites" ;;
        watch_smoke)   echo "watch loop: leaf rebuild + object reuse + no-growth soak" ;;
        guard_tests)    echo "refactor guard unit tests" ;;
        examples)       echo "example emit-c/check sweep: every examples/**/*.mt (325)" ;;
        box2d_smoke)    echo "box2d 3.2 headless binding smoke (build + run)" ;;
        clay_smoke)     echo "clay layout headless smoke (build + run clay_api_smoke)" ;;
        clay_visual)    echo "clay raylib + sdl3 finite visual runs under Xvfb" ;;
        sdcpp_smoke)    echo "stable-diffusion.cpp headless binding smoke (build + run)" ;;
        gen_editor_smoke) echo "generative-image editor surface probe (build + run, no weights)" ;;
        async_smoke)    echo "async example run smoke (CPS resume + loop guard)" ;;
        tetris_smoke)   echo "tetris runtime smoke under Xvfb (build + 5 frames)" ;;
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
        tools_check)    echo "native tool build + shell syntax check" ;;
        *)              echo "$1" ;;
    esac
}

gate_cmd() {
    case "$1" in
        dev_build)     echo "\"$(tools/bootstrap.sh --print-stage0)\" build projects/mtc -I . --no-cache -o tmp/mtc-dev && tmp/mtc-dev lower --verify-ir projects/mtc/src/mtc/main.mt -I . >/dev/null" ;;
        dev_tests)     echo "gates_dev_tests" ;;
        bootstrap)     echo "tools/bootstrap.sh --fast" ;;
        test_mt)       echo "build/stage2/mtc test test/mt -I . --jobs 4" ;;
        reflection_review) echo "test/reflection_review/run_all.sh build/stage2/mtc" ;;
        golden_cli)    echo "tools/mtc-tools golden_cli --expect tools/golden/cli.json -q" ;;
        golden_diag)   echo "tools/mtc-tools golden_diag check std examples --expect tools/golden/diag.json -q" ;;
        golden_lint)   echo "tools/mtc-tools golden_lint --expect tools/golden/lint.json -q" ;;
        golden_format) echo "tools/mtc-tools golden_format all -j 4 --expect tools/golden/format.json -q" ;;
        format_lint)   echo "tools/format_lint.sh" ;;
        strict_c)      echo "gates_strict_c" ;;
        examples)      echo "gates_examples" ;;
        box2d_smoke)   echo "gates_box2d_smoke" ;;
        clay_smoke)    echo "gates_clay_smoke" ;;
        clay_visual)   echo "gates_clay_visual" ;;
        sdcpp_smoke)   echo "gates_sdcpp_smoke" ;;
        gen_editor_smoke) echo "gates_gen_editor_smoke" ;;
        async_smoke)   echo "gates_async_smoke" ;;
        assets_cook)   echo "gates_assets_cook" ;;
        tetris_smoke)  echo "gates_tetris_smoke" ;;
        packed_assets_smoke) echo "gates_packed_assets_smoke" ;;
        hot_reload_smoke) echo "gates_hot_reload_smoke" ;;
        audio_bank_smoke) echo "gates_audio_bank_smoke" ;;
        ecs_audio_assets_smoke) echo "gates_ecs_audio_assets_smoke" ;;
        lsp_conformance) echo "tools/mtc-tools lsp_conformance --bin build/stage2/mtc" ;;
        valgrind_lsp)  echo "if command -v valgrind >/dev/null; then gates_valgrind; else echo 'skipped: valgrind not installed'; fi" ;;
        neovim)        echo "gates_neovim" ;;
        soak)          echo "tools/mtc-tools lsp_soak --quiet" ;;
        bindings)      echo "build/stage2/mtc imported-bindings --all --check && tools/mtc-tools rebind_binding stable_diffusion --check --self build/stage2/mtc" ;;
        dap)           echo "tools/mtc-tools dap_smoke && tools/mtc-tools dap_async_probe" ;;
        wasm_smoke)    echo "tools/mtc-tools wasm_smoke --self build/stage2/mtc" ;;
        docs_smoke)    echo "tools/mtc-tools docs_smoke --self build/stage2/mtc" ;;
        services_smoke) echo "tools/mtc-tools services_smoke --self build/stage2/mtc" ;;
        android_smoke) echo "tools/mtc-tools android_smoke --self build/stage2/mtc" ;;
        refactor_guard) echo "tools/mtc-tools refactor_guard --check --strict --ratchet -q" ;;
        strict_types)  echo "tools/mtc-tools strict_types_census --self build/stage2/mtc --fail-on-warning -q --jobs 4" ;;
        conformance)   echo "tools/mtc-tools conformance --self build/stage2/mtc" ;;
        split_build)   echo "tools/mtc-tools split_build --self build/stage2/mtc --jobs 4" ;;
        watch_smoke)   echo "tools/mtc-tools watch_smoke --self build/stage2/mtc --soak 100" ;;
        guard_tests)   echo "tools/mtc-tools guard_tests" ;;
        tools_check)   echo "tools/build_tools.sh && bash -n tools/gates.sh tools/bootstrap.sh tools/build_tools.sh tools/mtc-tools tools/format_lint.sh tools/release.sh tools/release_smoke.sh tools/release_container_smoke.sh && echo 'tools syntax ok'" ;;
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
        clay_smoke)     echo "^clay smoke:" ;;
        clay_visual)    echo "^clay visual:" ;;
        sdcpp_smoke)    echo "^stable-diffusion smoke:" ;;
        gen_editor_smoke) echo "^generative editor probe:" ;;
        async_smoke)    echo "^async smoke:" ;;
        android_smoke)  echo "^android smoke:" ;;
        assets_cook)    echo "^assets cook:" ;;
        ecs_audio_assets_smoke) echo "^ecs audio assets smoke:" ;;
        tetris_smoke)   echo "^tetris smoke:" ;;
        packed_assets_smoke) echo "^packed assets smoke:" ;;
        hot_reload_smoke) echo "^hot reload smoke:" ;;
        audio_bank_smoke) echo "^audio bank smoke:" ;;
        lsp_conformance) echo "^lsp conformance:" ;;
        valgrind_lsp)   echo "ERROR SUMMARY|definitely lost|memory error|skipped" ;;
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

# Headless Clay layout binding smoke: builds the vendored clay adapter and runs
# the command/geometry API check.  No window or display is needed; the first run
# also compiles clay.h and libmt_clay.a, so allow a cold build.
gates_clay_smoke() {
    local bin="tmp/clay-smoke"
    timeout 300 build/stage2/mtc build examples/clay_api_smoke.mt -I . -o "$bin" || return 1
    timeout 60 bash -c "ulimit -v 20000000; ./$bin"
}

# Clay renderer smoke: build the raylib and SDL3 visual examples and run a fixed
# finite frame count under Xvfb.  Both open a real window; the SDL3 program is
# pinned to the software renderer for determinism.  The finite modes exit 0 after
# CLAY_FRAMES and print "clay raylib: OK" / "clay sdl3: OK".  The wide virtual
# screen matters: the fixed-size desktop layout is ~800px and Clay viewport-culls
# elements past a narrow (640px) default Xvfb display, which would falsely fail the
# far-right scrollbar fill check.
gates_clay_visual() {
    local rc=0 frames f bin build_log out run_rc marker
    if ! command -v xvfb-run >/dev/null 2>&1; then
        echo "clay visual: xvfb-run is required"
        return 1
    fi
    frames="${CLAY_VISUAL_FRAMES:-90}"
    for f in examples/clay_raylib.mt examples/clay_sdl3.mt; do
        [ -e "$f" ] || continue
        bin="$ROOT/tmp/clay-visual-$(basename "$f" .mt)"
        build_log="$ROOT/tmp/clay-visual-$(basename "$f" .mt)-build.log"
        if ! timeout 420 build/stage2/mtc build "$f" -I . -o "$bin" >"$build_log" 2>&1; then
            echo "clay visual: FAIL build $(basename "$f")"
            tail -8 "$build_log"
            rc=1
            continue
        fi
        if [[ "$f" == *clay_sdl3* ]]; then
            out="$(cd "$ROOT" && CLAY_FRAMES="$frames" SDL_VIDEODRIVER=x11 SDL_RENDER_DRIVER=software timeout 150 xvfb-run -a -s "-screen 0 1280x1024x24" "$bin" 2>&1)"
        else
            out="$(cd "$ROOT" && CLAY_FRAMES="$frames" LIBGL_ALWAYS_SOFTWARE=1 timeout 150 xvfb-run -a -s "-screen 0 1280x1024x24" "$bin" 2>&1)"
        fi
        run_rc=$?
        marker="$(printf '%s\n' "$out" | grep -E "clay (raylib|sdl3): OK" | tail -1)"
        if [ "$run_rc" -ne 0 ] || [ -z "$marker" ]; then
            echo "clay visual: FAIL run $(basename "$f") (rc=$run_rc)"
            printf '%s\n' "$out" | tail -10
            rc=1
        else
            echo "clay visual: ok $(basename "$f") ($marker)"
        fi
    done
    if [ "$rc" -eq 0 ]; then
        echo "clay visual: ok (raylib + sdl3, ${frames} frames each)"
    fi
    return $rc
}

# Headless stable-diffusion.cpp binding smoke: the first run also builds the
# vendored stable-diffusion.cpp library (CUDA on a GPU host, CPU in CI), so
# allow the cold build.
gates_sdcpp_smoke() {
    local bin="tmp/sdcpp-smoke"
    timeout 1200 build/stage2/mtc build examples/stable_diffusion_smoke.mt -I . -o "$bin" || return 1
    timeout 60 bash -c "ulimit -v 20000000; ./$bin"
}

# Downstream editor API probe: loads the vendored stable-diffusion.cpp library,
# creates synthetic image tensors, applies every typed load/generation option,
# and expects the model-load error.  A parsing, key-mapping, lifetime, or link
# regression fails here before the separate ImageTea repository sees it.
gates_gen_editor_smoke() {
    local bin="tmp/gen-editor-smoke"
    timeout 1200 build/stage2/mtc build examples/generative_editor_probe.mt -I . -o "$bin" || return 1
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

# Packed-asset smoke: builds and runs the packed font + shader probe under
# Xvfb to verify the MTAP reader and asset decoding paths end to end.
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
    local target="${NEOVIM_TARGET:-$ROOT/examples/language_baseline.mt}"
    if [ ! -f "$script" ]; then echo "skipped: no tmp/nvim_hover_smoke.lua (session-local)"; return 0; fi
    if [ ! -f "$target" ]; then echo "skipped: no $target (set NEOVIM_TARGET)"; return 0; fi
    nvim --headless -u NONE -l "$script" build/stage2/mtc "$target" "${NEOVIM_LINE:-1968}" "${NEOVIM_COL:-15}"
}

gates_valgrind() {
    local wrapper="tmp/mtc-vg-gates.sh" log="tmp/mtc-vg-gates.log"
    # A stale log from an earlier run would otherwise be read as this run's
    # evidence (and an absent one used to count as zero leaked bytes).
    rm -f "$wrapper" "$log"
    cat > "$wrapper" <<EOF
#!/usr/bin/env bash
exec valgrind --error-exitcode=99 --leak-check=full --show-leak-kinds=definite --errors-for-leak-kinds=none --log-file=$ROOT/$log $ROOT/build/stage2/mtc "\$@"
EOF
    chmod +x "$wrapper"
    # The wrapper is the compiler *binary* (spawned with the `lsp` argument);
    # passing it through `--self` drives it with the server argument.
    tools/mtc-tools lsp_snapshot record --self "$wrapper" --out tmp/lsp-self-vg-gates.json --stress --timeout 120 >/dev/null 2>&1
    local rc=$?
    if [ $rc -ne 0 ]; then
        echo "lsp stress driver failed (rc=$rc)"
        return 1
    fi
    # The LSP's linter/render paths keep small arena temporaries; a real
    # request-path regression is orders of magnitude larger.  Keep the stress
    # corpus under a 16 KiB definite-leak budget, and require a complete
    # Valgrind report with zero memory errors.
    valgrind_gate_verdict "$log" 16384
}

# ── area → gate mapping ─────────────────────────────────────────────────────

gates_for_area() {
    case "$1" in
        analyzer)  echo "dev_tests refactor_guard bootstrap strict_c test_mt strict_types conformance golden_cli golden_diag golden_lint examples valgrind_lsp neovim" ;;
        linter)    echo "dev_tests refactor_guard bootstrap test_mt golden_cli golden_diag golden_lint format_lint" ;;
        lsp)       echo "dev_tests refactor_guard bootstrap strict_c lsp_conformance valgrind_lsp neovim soak" ;;
        codegen)   echo "dev_tests refactor_guard bootstrap strict_c test_mt reflection_review split_build watch_smoke examples" ;;
        parser)    echo "dev_tests refactor_guard bootstrap golden_cli golden_diag" ;;
        loader)    echo "dev_tests refactor_guard bootstrap strict_c test_mt golden_cli examples" ;;
        cli)       echo "dev_tests refactor_guard bootstrap strict_c test_mt watch_smoke golden_cli services_smoke" ;;
        ## A top-level compiler file with no narrower home (`ir.mt`, `strings.mt`,
        ## `debug_map.mt`, `sexpr.mt`, …) feeds every stage, so it earns the full
        ## behaviour set rather than silently planning nothing.
        compiler_core) echo "dev_tests refactor_guard bootstrap strict_c test_mt reflection_review strict_types conformance split_build watch_smoke golden_cli golden_diag golden_lint examples" ;;
        formatter) echo "dev_tests refactor_guard bootstrap golden_format format_lint" ;;
        hygiene)   echo "format_lint" ;;
        bindings)  echo "dev_tests refactor_guard bootstrap bindings box2d_smoke clay_smoke sdcpp_smoke gen_editor_smoke" ;;
        dap)       echo "dev_tests refactor_guard bootstrap dap" ;;
        std)       echo "strict_c examples golden_lint format_lint box2d_smoke clay_smoke gen_editor_smoke" ;;
        examples)  echo "examples format_lint box2d_smoke sdcpp_smoke gen_editor_smoke clay_smoke clay_visual async_smoke tetris_smoke packed_assets_smoke hot_reload_smoke audio_bank_smoke assets_cook ecs_audio_assets_smoke" ;;
        tests)     echo "dev_build dev_tests refactor_guard format_lint" ;;
        wasm)      echo "dev_tests refactor_guard bootstrap test_mt golden_cli wasm_smoke" ;;
        android)   echo "dev_tests refactor_guard bootstrap test_mt golden_cli android_smoke format_lint" ;;
        docs_cli)  echo "dev_tests refactor_guard bootstrap test_mt golden_cli docs_smoke" ;;
        services)  echo "dev_tests refactor_guard bootstrap strict_c test_mt golden_cli format_lint services_smoke" ;;
        packages|toolchain) echo "dev_tests refactor_guard bootstrap test_mt golden_cli" ;;
        tools)     echo "tools_check guard_tests services_smoke refactor_guard" ;;
        conformance) echo "tools_check conformance strict_types" ;;
        oracles)   echo "tools_check golden_cli golden_diag golden_lint golden_format" ;;
        refactor_tools) echo "tools_check guard_tests refactor_guard" ;;
        refactor)  echo "dev_tests refactor_guard test_mt golden_cli" ;;
        docs|other|removed) echo "" ;;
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
