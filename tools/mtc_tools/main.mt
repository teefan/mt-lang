import std.stdio as io
import common as common_mod
import cmd_golden_lint as golden_lint_mod
import cmd_golden_diag as golden_diag_mod
import cmd_conformance as conformance_mod
import cmd_strict_types_census as census_mod
import cmd_golden_format as golden_format_mod
import cmd_rebind_binding as rebind_mod


function print_usage() -> void:
    io.print_err_line("usage: mtc-tools <command> [args...]")
    io.print_err_line("commands: golden-lint, golden-diag, golden-format, conformance, strict-types-census")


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
    if command == "-h" or command == "--help":
        print_usage()
        return 0
    var message = common_mod.build_message(array[str, 3]("error: unknown tool command ", command, ""))
    io.print_err_line(message.as_str())
    print_usage()
    return 2
