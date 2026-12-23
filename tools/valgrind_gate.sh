#!/usr/bin/env bash
# valgrind_gate.sh — shared verdict logic for the `valgrind_lsp` gate.
#
# The gate used to read the last `definitely lost:` line with sed and treat an
# absent value as zero, so a truncated, stale or missing log could pass as a
# clean run.  The verdict below requires a complete Valgrind report: an
# ERROR SUMMARY, zero memory errors, and either the explicit all-freed result
# or a LEAK SUMMARY with a definite-loss figure inside the budget.
#
# Usage:
#   source tools/valgrind_gate.sh
#   valgrind_gate_verdict LOG BUDGET_BYTES
#
# Running the file directly executes its self-test.

valgrind_gate_verdict() {
    local log="$1" budget="$2" errors lost
    if [ ! -s "$log" ]; then
        echo "missing or empty valgrind log: $log"
        return 1
    fi
    if ! grep -qE '^==[0-9]+== ERROR SUMMARY: [0-9]+ errors' "$log"; then
        echo "no ERROR SUMMARY in $log (truncated log)"
        return 1
    fi
    errors=$(sed -n 's/^==[0-9]*== ERROR SUMMARY: \([0-9]*\) errors.*/\1/p' "$log" | tail -1)
    if [ "${errors:-0}" -ne 0 ]; then
        echo "valgrind reported $errors memory error(s)"
        return 1
    fi
    if grep -q 'All heap blocks were freed -- no leaks are possible' "$log"; then
        echo "definitely lost: 0 bytes (budget $budget)"
        return 0
    fi
    lost=$(sed -n 's/.*definitely lost: \([0-9,]*\) bytes.*/\1/p' "$log" | tail -1 | tr -d ',')
    if [ -z "$lost" ]; then
        echo "no LEAK SUMMARY in $log (truncated log)"
        return 1
    fi
    if [ "$lost" -gt "$budget" ]; then
        echo "lsp leak budget exceeded: $lost bytes definitely lost (limit $budget)"
        return 1
    fi
    echo "definitely lost: $lost bytes (budget $budget)"
    return 0
}

## Self-test: real zero, measured residual, the exact budget, one byte over,
## memory errors, truncated logs, and missing/empty logs.
valgrind_gate_self_test() {
    local dir rc failed=0 case_name expected_rc message
    dir=$(mktemp -d)
    trap 'rm -rf "$dir"' RETURN

    write_log() {
        printf '%s\n' "$2" > "$dir/$1"
    }
    # A complete report with the explicit all-freed result.
    write_log all_freed "==1== HEAP SUMMARY:
==1==     in use at exit: 0 bytes in 0 blocks
==1==   total heap usage: 10 allocs, 10 frees, 100 bytes allocated
==1==
==1== All heap blocks were freed -- no leaks are possible
==1==
==1== ERROR SUMMARY: 0 errors from 0 contexts (suppressed: 0 from 0)"
    # Complete reports with a definite-loss figure.
    local report="==1== HEAP SUMMARY:
==1==     in use at exit: 2,000 bytes in 20 blocks
==1== LEAK SUMMARY:
==1==    definitely lost: 1,720 bytes in 150 blocks
==1==    indirectly lost: 0 bytes in 0 blocks
==1==      possibly lost: 0 bytes in 0 blocks
==1==    still reachable: 280 bytes in 5 blocks
==1== ERROR SUMMARY: 0 errors from 0 contexts (suppressed: 0 from 0)"
    write_log lost_1720 "$report"
    write_log lost_16384 "${report//1,720 bytes in 150 blocks/16,384 bytes in 200 blocks}"
    write_log lost_16385 "${report//1,720 bytes in 150 blocks/16,385 bytes in 201 blocks}"
    write_log memory_error "==1== LEAK SUMMARY:
==1==    definitely lost: 0 bytes in 0 blocks
==1== ERROR SUMMARY: 2 errors from 1 contexts (suppressed: 0 from 0)"
    write_log truncated_no_summary "==1== Memcheck, a memory error detector
==1==    at 0x401234: main (probe.c:7)"
    write_log truncated_errors_only "==1== ERROR SUMMARY: 0 errors from 0 contexts (suppressed: 0 from 0)"
    write_log zero_summary "==1== LEAK SUMMARY:
==1==    definitely lost: 0 bytes in 0 blocks
==1== ERROR SUMMARY: 0 errors from 0 contexts (suppressed: 0 from 0)"
    : > "$dir/empty"

    check() {
        case_name="$1" expected_rc="$2"
        shift 2
        if valgrind_gate_verdict "$@" >/dev/null; then rc=0; else rc=1; fi
        if [ "$rc" = "$expected_rc" ]; then
            echo "ok   $case_name (rc=$rc)"
        else
            echo "FAIL $case_name: expected rc=$expected_rc, got rc=$rc"
            failed=1
        fi
    }
    check all_freed 0 "$dir/all_freed" 16384
    check zero_summary 0 "$dir/zero_summary" 16384
    check lost_1720 0 "$dir/lost_1720" 16384
    check lost_16384 0 "$dir/lost_16384" 16384
    check lost_16385 1 "$dir/lost_16385" 16384
    check memory_error 1 "$dir/memory_error" 16384
    check truncated_no_summary 1 "$dir/truncated_no_summary" 16384
    check truncated_errors_only 1 "$dir/truncated_errors_only" 16384
    check empty_log 1 "$dir/empty" 16384
    check missing_log 1 "$dir/does-not-exist" 16384

    if [ "$failed" = 0 ]; then
        echo "valgrind gate self-test: all cases passed"
        return 0
    fi
    echo "valgrind gate self-test: FAILED"
    return 1
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    valgrind_gate_self_test
    exit $?
fi
