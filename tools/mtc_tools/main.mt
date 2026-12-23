import std.stdio as io
import common as common_mod
import cmd_golden_lint as golden_lint_mod
import cmd_golden_diag as golden_diag_mod
import cmd_conformance as conformance_mod
import cmd_strict_types_census as census_mod
import cmd_golden_format as golden_format_mod
import cmd_rebind_binding as rebind_mod
import cmd_docs_smoke as docs_smoke_mod
import cmd_wasm_smoke as wasm_smoke_mod
import cmd_android_smoke as android_smoke_mod
import cmd_golden_cli as golden_cli_mod
import cmd_split_build as split_build_mod
import cmd_watch_smoke as watch_smoke_mod
import cmd_lsp_snapshot as lsp_snapshot_mod
import cmd_lsp_soak as lsp_soak_mod
import cmd_lsp_conformance as lsp_conformance_mod
import cmd_dap_smoke as dap_smoke_mod
import cmd_dap_async_probe as dap_async_probe_mod
import cmd_refactor_guard as refactor_guard_mod
import cmd_guard_tests as guard_tests_mod
import cmd_services_smoke as services_smoke_mod


function print_usage() -> void:
    io.print_err_line("usage: mtc-tools <command> [args...]")
    io.print_err_line(
        "commands: golden_lint, golden_diag, golden_format, golden_cli, conformance, strict_types_census, rebind_binding, refactor_guard, guard_tests, lsp_conformance, lsp_snapshot, lsp_soak, dap_smoke, dap_async_probe, split_build, watch_smoke, docs_smoke, wasm_smoke, android_smoke, services_smoke"
    )


function main(args: span[str]) -> int:
    if args.len < 2:
        print_usage()
        return 2
    let command = unsafe: read(args.data + 1)
    if command == "golden-lint" or command == "golden_lint":
        return golden_lint_mod.run(args)
    if command == "golden-diag" or command == "golden_diag":
        return golden_diag_mod.run(args)
    if command == "golden-format" or command == "golden_format":
        return golden_format_mod.run(args)
    if command == "conformance":
        return conformance_mod.run(args)
    if command == "strict-types-census" or command == "strict_types_census":
        return census_mod.run(args)
    if command == "rebind-binding" or command == "rebind_binding":
        return rebind_mod.run(args)
    if command == "docs-smoke" or command == "docs_smoke":
        return docs_smoke_mod.run(args)
    if command == "wasm-smoke" or command == "wasm_smoke":
        return wasm_smoke_mod.run(args)
    if command == "android-smoke" or command == "android_smoke":
        return android_smoke_mod.run(args)
    if command == "golden-cli" or command == "golden_cli":
        return golden_cli_mod.run(args)
    if command == "split-build" or command == "split_build":
        return split_build_mod.run(args)
    if command == "watch-smoke" or command == "watch_smoke":
        return watch_smoke_mod.run(args)
    if command == "lsp-snapshot" or command == "lsp_snapshot":
        return lsp_snapshot_mod.run(args)
    if command == "lsp-soak" or command == "lsp_soak":
        return lsp_soak_mod.run(args)
    if command == "lsp-conformance" or command == "lsp_conformance":
        return lsp_conformance_mod.run(args)
    if command == "dap-smoke" or command == "dap_smoke":
        return dap_smoke_mod.run(args)
    if command == "dap-async-probe" or command == "dap_async_probe":
        return dap_async_probe_mod.run(args)
    if command == "refactor-guard" or command == "refactor_guard":
        return refactor_guard_mod.run(args)
    if command == "guard-tests" or command == "guard_tests":
        return guard_tests_mod.run(args)
    if command == "services-smoke" or command == "services_smoke":
        return services_smoke_mod.run(args)
    if command == "-h" or command == "--help":
        print_usage()
        return 0
    var message = common_mod.build_message(array[str, 3]("error: unknown tool command ", command, ""))
    io.print_err_line(message.as_str())
    print_usage()
    return 2
