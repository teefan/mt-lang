# Authored CLI help text.  The release version below is the single source of
# truth: `tools/release.sh` refuses a help banner that does not carry it.

import std.stdio as stdio
import std.string as string
import std.terminal as terminal

## The CLI version string, printed by `mtc version`; `tools/release.sh` checks
## that the general help banner carries the same version.
public const VERSION: str = "0.50.0"

## One command in the help index and shell completion scripts.
public struct CommandSummary:
    name: str
    summary: str

## One usage line, grouped by its command for `mtc help --json`.
public struct UsageEntry:
    command: str
    text: str


## The self-host's command set in help order.
public function command_summary_count() -> ptr_uint:
    return 37


public function command_summary_at(index: ptr_uint) -> CommandSummary:
    if index == 0:
        return CommandSummary(name = "check", summary = "Type-check and lint source files")
    if index == 1:
        return CommandSummary(name = "build", summary = "Compile a source file or package")
    if index == 2:
        return CommandSummary(name = "run", summary = "Build and execute a program")
    if index == 3:
        return CommandSummary(name = "watch", summary = "Rebuild a program when its source files change")
    if index == 4:
        return CommandSummary(name = "assets", summary = "Cook a package build.assets directory into assets.mtpack")
    if index == 5:
        return CommandSummary(name = "pack", summary = "Pack a project into one file for AI review")
    if index == 6:
        return CommandSummary(name = "run-module", summary = "Resolve, build, and run a module by name")
    if index == 7:
        return CommandSummary(name = "test", summary = "Discover and run @[test] functions")
    if index == 8:
        return CommandSummary(name = "new", summary = "Scaffold a new package from a template")
    if index == 9:
        return CommandSummary(name = "init", summary = "Initialize a package in the current directory")
    if index == 10:
        return CommandSummary(name = "format", summary = "Format source files in place or check formatting")
    if index == 11:
        return CommandSummary(name = "lint", summary = "Lint source files and report warnings")
    if index == 12:
        return CommandSummary(name = "lex", summary = "Print the lexer token stream")
    if index == 13:
        return CommandSummary(name = "parse", summary = "Parse source and print the AST")
    if index == 14:
        return CommandSummary(name = "lower", summary = "Lower source to IR and print it")
    if index == 15:
        return CommandSummary(name = "emit-c", summary = "Compile source to C and print it")
    if index == 16:
        return CommandSummary(name = "debug", summary = "Print tokens, AST, facts, and diagnostics")
    if index == 17:
        return CommandSummary(name = "deps", summary = "Manage package dependencies")
    if index == 18:
        return CommandSummary(name = "toolchain", summary = "Manage the native toolchain")
    if index == 19:
        return CommandSummary(name = "bindgen", summary = "Generate a binding module from a C header")
    if index == 20:
        return CommandSummary(name = "cache", summary = "Inspect and manage the build cache")
    if index == 21:
        return CommandSummary(name = "docs", summary = "Read the documentation in the terminal or serve it")
    if index == 22:
        return CommandSummary(name = "std", summary = "Inspect standard library modules and declarations")
    if index == 23:
        return CommandSummary(name = "examples", summary = "Print sections of the compilable language tour")
    if index == 24:
        return CommandSummary(name = "snapshot", summary = "Render a highlighted HTML snapshot")
    if index == 25:
        return CommandSummary(name = "lsp", summary = "Start the Language Server Protocol server")
    if index == 26:
        return CommandSummary(name = "dap", summary = "Start the Debug Adapter Protocol server")
    if index == 27:
        return CommandSummary(name = "inspect", summary = "Inspect checked declarations and attributes as JSON")
    if index == 28:
        return CommandSummary(name = "query", summary = "Resolve symbols, relationships and project discovery")
    if index == 29:
        return CommandSummary(name = "context", summary = "Gather bounded source-linked context for a symbol")
    if index == 30:
        return CommandSummary(name = "impact", summary = "Predict or compare changes and map affected tests")
    if index == 31:
        return CommandSummary(name = "verify", summary = "Verify a project with quick, changed or full checks")
    if index == 32:
        return CommandSummary(name = "repair", summary = "Preview and apply one compiler-verified prefer-let repair")
    if index == 33:
        return CommandSummary(name = "rename", summary = "Preview and apply a same-file local semantic rename")
    if index == 34:
        return CommandSummary(
            name = "explain", summary = "Explain allocations, ownership, dispatch, lowering or contracts"
        )
    if index == 35:
        return CommandSummary(name = "refactor", summary = "Preview and apply multi-file semantic refactorings")
    return CommandSummary(name = "completions", summary = "Print a shell completion script")


public function usage_count() -> ptr_uint:
    return 50


public function usage_at(index: ptr_uint) -> UsageEntry:
    if index == 0:
        return UsageEntry(command = "lex", text = "       mtc lex PATH")
    if index == 1:
        return UsageEntry(
            command = "parse", text = "       mtc parse PATH|DIR [PATH|DIR ...] [--locked] [--frozen] [-I PATH]"
        )
    if index == 2:
        return UsageEntry(
            command = "format",
            text = "       mtc format PATH|DIR [PATH|DIR ...] [--check|--write] [--safe|--canonical|--preserve|--tidy] [--max-line-length N] [--timings]",
        )
    if index == 3:
        return UsageEntry(
            command = "lint",
            text = "       mtc lint PATH|DIR [--select RULES] [--ignore RULES] [--fix] [--ignore-generated] [--timings] [--locked] [--frozen] [-I PATH]",
        )
    if index == 4:
        return UsageEntry(command = "lint", text = "       mtc lint --init")
    if index == 5:
        return UsageEntry(
            command = "check",
            text = "       mtc check PATH|DIR [PATH|DIR ...] [--platform linux|windows|wasm|android] [--locked] [--frozen] [-Werror] [--format human|json] [--lower] [--strict-types|--permissive-types] [-I PATH]",
        )
    if index == 6:
        return UsageEntry(command = "debug", text = "       mtc debug PATH [--locked] [--frozen] [-I PATH]")
    if index == 7:
        return UsageEntry(
            command = "lower",
            text = "       mtc lower PATH|DIR [PATH|DIR ...] [--sexpr] [--verify-ir] [--locked] [--frozen] [-I PATH]",
        )
    if index == 8:
        return UsageEntry(
            command = "emit-c",
            text = "       mtc emit-c PATH|DIR [PATH|DIR ...] [--locked] [--frozen] [--verify-ir] [--split DIR] [-I PATH]",
        )
    if index == 9:
        return UsageEntry(
            command = "build",
            text = "       mtc build [PATH_OR_PACKAGE] [-o OUTPUT] [--cc COMPILER] [--keep-c C_PATH] [--profile debug|release] [--platform linux|windows|wasm|android] [--target TARGET] [--freestanding] [--linker-script PATH] [--bundle] [--archive] [--aab] [--locked] [--frozen] [--no-cache] [--debug-guards|--no-debug-guards] [--strict-types|--permissive-types] [--single-file] [--shared-runtime] [--jobs N] [--verify-ir] [--explain] [--clean] [-I PATH]",
        )
    if index == 10:
        return UsageEntry(
            command = "new",
            text = "       mtc new NAME [--template NAME] | mtc new --list [--json]",
        )
    if index == 11:
        return UsageEntry(
            command = "init",
            text = "       mtc init [--template NAME] | mtc init --list [--json]",
        )
    if index == 12:
        return UsageEntry(
            command = "run",
            text = "       mtc run [PATH_OR_PACKAGE] [-o OUTPUT] [--cc COMPILER] [--keep-c C_PATH] [--profile debug|release] [--platform linux|windows|wasm|android] [--target TARGET] [--freestanding] [--linker-script PATH] [--locked] [--frozen] [--strict-types|--permissive-types] [--single-file] [--shared-runtime] [--jobs N] [--verify-ir] [-I PATH] [--debug-guards|--no-debug-guards] [-- ARGS...]",
        )
    if index == 13:
        return UsageEntry(
            command = "watch",
            text = "       mtc watch [PATH] [--run [--restart]] [--interval MS] [--single-file] [--shared-runtime] [--jobs N] [--explain] [--aab] [-o OUTPUT] [--cc COMPILER] [--profile debug|release] [--platform linux|windows|wasm|android] [-I PATH]",
        )
    if index == 14:
        return UsageEntry(command = "assets", text = "       mtc assets PATH_OR_PACKAGE [-o OUTPUT]")
    if index == 15:
        return UsageEntry(
            command = "pack",
            text = "       mtc pack [PATH] [-o OUTPUT] [--style xml|markdown] [--ignore GLOBS] [--include GLOBS]",
        )
    if index == 16:
        return UsageEntry(
            command = "test",
            text = "       mtc test PATH|DIR [--cc COMPILER] [--profile debug|release] [--platform linux|windows|wasm|android] [--timeout SECONDS] [--mem MB] [--jobs N] [--sanitize] [-n SUBSTRING] [--format human|tap|junit] [--locked] [--frozen] [-I PATH]",
        )
    if index == 17:
        return UsageEntry(
            command = "run-module",
            text = "       mtc run-module MODULE [--cc COMPILER] [--profile debug|release] [--platform linux|windows|wasm|android] [--locked] [--frozen] [-I PATH] [-- ARGS...]",
        )
    if index == 18:
        return UsageEntry(command = "toolchain", text = "       mtc toolchain bootstrap")
    if index == 19:
        return UsageEntry(command = "toolchain", text = "       mtc toolchain doctor")
    if index == 20:
        return UsageEntry(command = "toolchain", text = "       mtc toolchain tools")
    if index == 21:
        return UsageEntry(
            command = "deps",
            text = "       mtc deps add [PATH_OR_PACKAGE] NAME[@VERSION_REQ] [--path PATH] [--git URL --rev REV [--subdir DIR]] [--version VERSION_REQ]",
        )
    if index == 22:
        return UsageEntry(command = "deps", text = "       mtc deps remove [PATH_OR_PACKAGE] NAME")
    if index == 23:
        return UsageEntry(command = "deps", text = "       mtc deps update [PATH_OR_PACKAGE] [NAME ...]")
    if index == 24:
        return UsageEntry(command = "deps", text = "       mtc deps tree [PATH_OR_PACKAGE]")
    if index == 25:
        return UsageEntry(command = "deps", text = "       mtc deps lock [PATH_OR_PACKAGE] [--check]")
    if index == 26:
        return UsageEntry(command = "deps", text = "       mtc deps publish [PATH_OR_PACKAGE] [--upstream]")
    if index == 27:
        return UsageEntry(command = "deps", text = "       mtc deps fetch [PATH_OR_PACKAGE]")
    if index == 28:
        return UsageEntry(
            command = "bindgen",
            text = "       mtc bindgen MODULE HEADER [-o OUTPUT] [--nullable-policy PATH] [--nullable-report PATH] [--link LIB] [--include HEADER] [--clang PATH] [--clang-arg ARG]",
        )
    if index == 29:
        return UsageEntry(command = "cache", text = "       mtc cache purge|status")
    if index == 30:
        return UsageEntry(
            command = "docs",
            text = "       mtc docs [--list [--json] | --print TOPIC | --search QUERY | --all | --open | --port PORT]",
        )
    if index == 31:
        return UsageEntry(command = "std", text = "       mtc std list [--json]")
    if index == 32:
        return UsageEntry(command = "std", text = "       mtc std show MODULE")
    if index == 33:
        return UsageEntry(command = "std", text = "       mtc std doc MODULE [SYMBOL] [--json]")
    if index == 34:
        return UsageEntry(command = "std", text = "       mtc std search QUERY [--json]")
    if index == 35:
        return UsageEntry(command = "examples", text = "       mtc examples list [--json]")
    if index == 36:
        return UsageEntry(command = "examples", text = "       mtc examples show SECTION")
    if index == 37:
        return UsageEntry(command = "snapshot", text = "       mtc snapshot INPUT.mt [--theme PATH] [-o OUTPUT]")
    if index == 38:
        return UsageEntry(command = "lsp", text = "       mtc lsp [--log-level LEVEL] [--stdio]")
    if index == 39:
        return UsageEntry(command = "dap", text = "       mtc dap [--backend KIND] [--adapter-path PATH]")
    if index == 40:
        return UsageEntry(
            command = "inspect",
            text = "       mtc inspect [PATH|PACKAGE] [--format json] [--platform linux|windows|wasm|android] [--locked] [--frozen] [-I PATH]",
        )
    if index == 41:
        return UsageEntry(
            command = "query",
            text = "       mtc query symbol|references|callers|callees|implementations NAME [PATH_OR_PACKAGE] | mtc query project [PATH_OR_PACKAGE] [--format human|json] [--select N] [--max-bytes N] [--path PATH] [--platform linux|windows|wasm|android] [--locked] [--frozen] [-I PATH]",
        )
    if index == 42:
        return UsageEntry(
            command = "context",
            text = "       mtc context NAME [PATH_OR_PACKAGE] [--depth N] [--max-bytes N] [--format human|markdown|json] [--select N] [--path PATH] [--platform linux|windows|wasm|android] [--locked] [--frozen] [-I PATH]",
        )
    if index == 43:
        return UsageEntry(
            command = "impact",
            text = "       mtc impact SYMBOL [PATH_OR_PACKAGE] | mtc impact --since REV [PATH_OR_PACKAGE] [--format human|json] [--select N] [--platform linux|windows|wasm|android] [--locked] [--frozen] [-I PATH]",
        )
    if index == 44:
        return UsageEntry(
            command = "verify",
            text = "       mtc verify [--quick|--changed [--since REV]|--full] [PATH_OR_PACKAGE] [--format human|json] [--path PATH] [--profile debug|release] [--platform linux|windows|wasm|android] [--locked] [--frozen] [--cc COMPILER] [--jobs N] [--timeout SECONDS] [--mem MB] [--no-cache] [-Werror] [-I PATH]",
        )
    if index == 45:
        return UsageEntry(
            command = "repair",
            text = "       mtc repair [PATH_OR_PACKAGE] [--format human|json] [--select N] [--apply PLAN_ID] [--path PATH] [--platform linux|windows|wasm|android] [--locked] [--frozen] [-I PATH]",
        )
    if index == 46:
        return UsageEntry(
            command = "rename",
            text = "       mtc rename PATH LINE COLUMN NEW_NAME [--format human|json] [--apply PLAN_ID] [--platform linux|windows|wasm|android] [--locked] [--frozen] [-I PATH]",
        )
    if index == 47:
        return UsageEntry(
            command = "explain",
            text = "       mtc explain allocations|ownership|dispatch|lowering|contracts NAME [PATH_OR_PACKAGE] [--format human|json] [--select N] [--path PATH] [--platform linux|windows|wasm|android] [--locked] [--frozen] [-I PATH]",
        )
    if index == 48:
        return UsageEntry(
            command = "refactor",
            text = "       mtc refactor move SYMBOL --to MODULE [PATH_OR_PACKAGE] [--format human|json] [--apply PLAN_ID] [--select N] [--path PATH] [--platform linux|windows|wasm|android] [--locked] [--frozen] [-I PATH]",
        )
    return UsageEntry(command = "completions", text = "       mtc completions bash|zsh|fish")


public function has_command(name: str) -> bool:
    var index: ptr_uint = 0
    while index < command_summary_count():
        if command_summary_at(index).name.equal(name):
            return true
        index += 1
    return false


## Emit one line of a help block to stdout, or to stderr when `to_err`.
function emit_line(to_err: bool, text: str) -> void:
    if to_err:
        let _ = terminal.write_stderr(text)
        let _ = terminal.write_stderr("\n")
    else:
        stdio.print_line(text)


function emit_command(to_err: bool, entry: CommandSummary) -> void:
    var line = string.String.create()
    defer: line.release()
    line.append("  ")
    line.append(entry.name)
    var pad = if entry.name.len < 13: 13 - entry.name.len else: 1
    while pad > 0:
        line.push_byte(32)
        pad -= 1
    line.append(entry.summary)
    emit_line(to_err, line.as_str())


function print_usage_block(to_err: bool) -> void:
    var index: ptr_uint = 0
    while index < usage_count():
        emit_line(to_err, usage_at(index).text)
        index += 1


## The general help (`mtc`, `mtc help`, `mtc --help`).
public function print_help(to_err: bool) -> void:
    emit_line(to_err, "mtc 0.50.0 — the Milk Tea compiler")
    emit_line(to_err, "")
    emit_line(to_err, "Usage: mtc <command> [options]")
    emit_line(to_err, "")
    emit_line(to_err, "Commands:")
    var command_index: ptr_uint = 0
    while command_index < command_summary_count():
        emit_command(to_err, command_summary_at(command_index))
        command_index += 1
    emit_line(to_err, "")
    emit_line(to_err, "Global options:")
    emit_line(to_err, "  -h, --help        Show this help (use `mtc help <command>` for command help)")
    emit_line(to_err, "  -V, --version     Print the compiler version")
    emit_line(to_err, "  -q, --quiet       Suppress informational output")
    emit_line(to_err, "  -v, --verbose     Print per-file progress")
    emit_line(to_err, "      --color WHEN  Colorize diagnostics: auto (default), always, never")
    emit_line(to_err, "")
    emit_line(to_err, "Run `mtc <command> --help` for detailed usage of a command.")
    emit_line(to_err, "Run `mtc help --json` for a machine-readable command index.")
    emit_line(to_err, "")
    print_usage_block(to_err)
    if to_err:
        let _ = terminal.flush_stderr()


## The usage block (unknown command, unsupported option).
public function print_usage(to_err: bool) -> void:
    print_usage_block(to_err)
    if to_err:
        let _ = terminal.flush_stderr()


## Per-command help for the cli command family.
function print_cli_command_help(command: str, to_err: bool) -> bool:
    if command == "assets":
        emit_line(to_err, "Usage: mtc assets PATH_OR_PACKAGE [-o OUTPUT]")
        emit_line(to_err, "")
        emit_line(to_err, "  Cook a package's build.assets entries into an MTAP pack.")
        emit_line(to_err, "  The default output is <package>/build/assets.mtpack.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    -o, --output OUTPUT          Output .mtpack path.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "pack":
        emit_line(
            to_err,
            "Usage: mtc pack [PATH] [-o OUTPUT] [--style xml|markdown] [--ignore GLOBS] [--include GLOBS]",
        )
        emit_line(to_err, "")
        emit_line(to_err, "  Pack a project tree into one document for an AI assistant or a reviewer.")
        emit_line(to_err, "  PATH defaults to the current directory; the pack goes to stdout unless")
        emit_line(to_err, "  -o names a file.")
        emit_line(to_err, "")
        emit_line(to_err, "  The document holds a file summary, the directory tree, and the full")
        emit_line(to_err, "  content of every text file.  A file that is not text is listed in the")
        emit_line(to_err, "  tree only.")
        emit_line(to_err, "")
        emit_line(to_err, "  Selection: built-in defaults (build/, dist/, out/, tmp/, .git/, logs,")
        emit_line(to_err, "  caches), then .git/info/exclude, the .gitignore files (deeper files win),")
        emit_line(to_err, "  --ignore, and --include.  Symlinks are never followed.")
        emit_line(to_err, "")
        emit_line(to_err, "  Secret guard: known credential files (.env, *.pem, *.key, ...) and")
        emit_line(to_err, "  text holding credential-shaped tokens are left out and reported on")
        emit_line(to_err, "  stderr.  --include forces one back in.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    -o, --output OUTPUT          Write the pack to OUTPUT instead of stdout.")
        emit_line(to_err, "    --style xml|markdown         Document style (default xml).")
        emit_line(to_err, "    --ignore GLOBS               Comma-separated gitignore-style patterns to")
        emit_line(to_err, "                                 exclude, relative to PATH; repeatable.")
        emit_line(to_err, "    --include GLOBS              Patterns to keep whatever the ignore rules")
        emit_line(to_err, "                                 and the secret guard say; repeatable.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "check":
        emit_line(
            to_err,
            "Usage: mtc check PATH|DIR [PATH|DIR ...] [--platform linux|windows|wasm|android] [--locked] [--frozen] [-Werror] [--format human|json] [--lower] [--strict-types|--permissive-types] [-I PATH]",
        )
        emit_line(to_err, "")
        emit_line(to_err, "  Run semantic analysis on one or more source files and report errors.")
        emit_line(to_err, "  Directories expand to platform-compatible .mt files.  Use `check .` for a")
        emit_line(to_err, "  package root, or name test and additional source files explicitly.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(
            to_err, "    --platform PLATFORM         linux (default) | windows | wasm | android; overrides package default."
        )
        emit_line(to_err, "    -Werror                     Treat warnings as errors.")
        emit_line(to_err, "    --format human|json         Human diagnostics (default) or one JSON document.")
        emit_line(to_err, "    --lower                     Lower the checked program and report lowering errors.")
        emit_line(
            to_err, "    --strict-types              Warn when assignability uses the permissive fallback (default)."
        )
        emit_line(to_err, "    --permissive-types          Disable strict assignability warnings.")
        emit_line(to_err, "    --locked / --frozen         Dependency resolution mode.")
        emit_line(to_err, "    -I, --include-path PATH     Add an extra module root.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "build":
        emit_line(to_err, "Usage: mtc build [PATH_OR_PACKAGE] [OPTIONS]")
        emit_line(to_err, "")
        emit_line(to_err, "  Compile a source file or package. Defaults to current directory if a")
        emit_line(to_err, "  package.toml is present.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    -o, --output OUTPUT          Output path for the compiled artifact.")
        emit_line(to_err, "    --cc COMPILER                C compiler to use (default: $CC or cc).")
        emit_line(
            to_err,
            "    --keep-c PATH                Write generated C to this path: a module unit tree in object mode, or one C file with --single-file.",
        )
        emit_line(to_err, "    --profile PROFILE            debug (default) | release.")
        emit_line(to_err, "    --platform PLATFORM          linux (default) | windows | wasm | android.")
        emit_line(
            to_err,
            "    --target TARGET              Target triple/profile (supported: x86_64-unknown-none).",
        )
        emit_line(
            to_err,
            "    --freestanding               Compile/link without a hosted C runtime (implies -ffreestanding -nostdlib).",
        )
        emit_line(
            to_err,
            "    --linker-script PATH         Link with a custom linker script (optional; overrides package.toml).",
        )
        emit_line(
            to_err,
            "    --bundle                     Package a native package build into a distributable directory.",
        )
        emit_line(
            to_err,
            "    --archive                    Also write a .tar.gz archive for the native bundle (implies --bundle).",
        )
        emit_line(
            to_err,
            "    --aab                        Build an Android App Bundle (.aab) instead of an APK.",
        )
        emit_line(to_err, "     --locked                     Resolve dependencies from package.lock.")
        emit_line(to_err, "     --frozen                     Require a current package.lock and use locked resolution.")
        emit_line(to_err, "     --no-cache                   Skip build cache, force rebuild from source.")
        emit_line(
            to_err,
            "     --debug-guards               Enable loop iteration and recursion guards (default: on in debug, off in release).",
        )
        emit_line(to_err, "     --no-debug-guards            Disable loop iteration and recursion guards.")
        emit_line(
            to_err, "     --strict-types               Warn when assignability uses the permissive fallback (default)."
        )
        emit_line(to_err, "     --permissive-types           Disable strict assignability warnings.")
        emit_line(
            to_err,
            "     --split                      Emit one self-contained C unit per module and compile them as separate objects (default).",
        )
        emit_line(
            to_err,
            "     --single-file                Compile one monolithic C translation unit instead of module objects.",
        )
        emit_line(
            to_err,
            "     --shared-runtime             Emit core runtime helpers once in a shared runtime object instead of per module.",
        )
        emit_line(
            to_err,
            "     --jobs N                     Compile this many module objects at once (default: CPU count, up to 8).",
        )
        emit_line(to_err, "     --verify-ir                  Verify the lowered IR before C generation.")
        emit_line(to_err, "     --explain                    Print the per-unit build/cache plan to stdout.")
        emit_line(to_err, "     --clean                      Remove existing build outputs and exit.")
        emit_line(to_err, "     -I, --include-path PATH      Add an extra module root.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "run":
        emit_line(to_err, "Usage: mtc run [PATH_OR_PACKAGE] [OPTIONS] [-- ARGS...]")
        emit_line(to_err, "")
        emit_line(to_err, "  Build and execute an executable target. For wasm targets this starts a")
        emit_line(to_err, "  local preview server, opens the generated HTML in your browser, and")
        emit_line(to_err, "  keeps serving until you press Ctrl-C. For android targets it builds an")
        emit_line(to_err, "  APK, installs it with adb (ANDROID_SERIAL selects a device), and launches")
        emit_line(to_err, "  the console or NativeActivity shell.")
        emit_line(to_err, "  Defaults to current directory if a package.toml is present.")
        emit_line(to_err, "  Arguments after -- are forwarded to the program as-is (console Android")
        emit_line(to_err, "  programs receive them as intent extras; native Android apps reject them).")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    -o, --output OUTPUT          Output path for the compiled binary.")
        emit_line(to_err, "    --cc COMPILER                C compiler to use (default: $CC or cc).")
        emit_line(
            to_err,
            "    --keep-c PATH                Write generated C to this path: a module unit tree in object mode, or one C file with --single-file.",
        )
        emit_line(to_err, "    --profile PROFILE            debug (default) | release.")
        emit_line(to_err, "    --platform PLATFORM          linux (default) | windows | wasm | android.")
        emit_line(
            to_err,
            "    --target TARGET              Target triple/profile (supported: x86_64-unknown-none).",
        )
        emit_line(
            to_err,
            "    --freestanding               Compile/link without a hosted C runtime (implies -ffreestanding -nostdlib).",
        )
        emit_line(
            to_err,
            "    --linker-script PATH         Link with a custom linker script (optional; overrides package.toml).",
        )
        emit_line(to_err, "     --locked                     Resolve dependencies from package.lock.")
        emit_line(to_err, "     --frozen                     Require a current package.lock and use locked resolution.")
        emit_line(to_err, "     --no-cache                   Skip build cache, force rebuild from source.")
        emit_line(
            to_err,
            "     --debug-guards               Enable loop iteration and recursion guards (default: on in debug, off in release).",
        )
        emit_line(to_err, "     --no-debug-guards            Disable loop iteration and recursion guards.")
        emit_line(
            to_err, "     --strict-types               Warn when assignability uses the permissive fallback (default)."
        )
        emit_line(to_err, "     --permissive-types           Disable strict assignability warnings.")
        emit_line(
            to_err,
            "     --split                      Emit one self-contained C unit per module and compile them as separate objects (default).",
        )
        emit_line(
            to_err,
            "     --single-file                Compile one monolithic C translation unit instead of module objects.",
        )
        emit_line(
            to_err,
            "     --shared-runtime             Emit core runtime helpers once in a shared runtime object instead of per module.",
        )
        emit_line(
            to_err,
            "     --jobs N                     Compile this many module objects at once (default: CPU count, up to 8).",
        )
        emit_line(to_err, "     --verify-ir                  Verify the lowered IR before C generation.")
        emit_line(to_err, "     -I, --include-path PATH      Add an extra module root.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "watch":
        emit_line(to_err, "Usage: mtc watch [PATH] [OPTIONS]")
        emit_line(to_err, "")
        emit_line(to_err, "  Poll source, include and asset files and rebuild when they change.")
        emit_line(to_err, "  Without PATH, a package root defaults to `.`.  Default outputs and debug")
        emit_line(to_err, "  metadata are placed under build/ (or the package build path).")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    --run                        Supervise the rebuilt program and stream its output.")
        emit_line(to_err, "                                 A failed rebuild leaves the previous child running;")
        emit_line(to_err, "                                 without --restart the child is replaced after it exits.")
        emit_line(
            to_err, "    --restart                    With --run, stop and reap the child before starting a new build."
        )
        emit_line(to_err, "    --interval MS                Poll interval in milliseconds (default: 500).")
        emit_line(
            to_err,
            "    --single-file                Compile one monolithic C translation unit instead of module objects.",
        )
        emit_line(
            to_err,
            "    --shared-runtime             Emit core runtime helpers once in a shared runtime object instead of per module.",
        )
        emit_line(
            to_err,
            "    --jobs N                     Compile this many module objects at once (default: CPU count, up to 8).",
        )
        emit_line(to_err, "    --explain                    Print the per-unit build/cache plan for each rebuild.")
        emit_line(to_err, "    -o, --output OUTPUT          Output path for the rebuilt binary.")
        emit_line(to_err, "    --cc COMPILER                C compiler to use (default: $CC or cc).")
        emit_line(to_err, "    --profile PROFILE            debug (default) | release.")
        emit_line(to_err, "    --platform PLATFORM          linux (default) | windows | wasm | android.")
        emit_line(to_err, "    --aab                        Build an Android App Bundle (.aab) instead of an APK.")
        emit_line(to_err, "    -I, --include-path PATH      Add an extra module root to watch.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "run-module":
        emit_line(to_err, "Usage: mtc run-module MODULE [OPTIONS] [-- ARGS...]")
        emit_line(to_err, "")
        emit_line(to_err, "  Resolve a standard-library module by name, build it, and run it.")
        emit_line(to_err, "  Like `python -m module.name`, this finds the module in the module")
        emit_line(to_err, "  roots (e.g., std/http/server.mt for `http/server`), compiles it, and")
        emit_line(to_err, "  forwards remaining arguments to the program.")
        emit_line(to_err, "")
        emit_line(to_err, "  Module name can use / or . separators (e.g., http/server or http.server).")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    --cc COMPILER                C compiler to use (default: $CC or cc).")
        emit_line(to_err, "    --profile PROFILE            debug (default) | release.")
        emit_line(to_err, "    --platform PLATFORM          linux (default) | windows | wasm | android.")
        emit_line(to_err, "    --locked                     Resolve dependencies from package.lock.")
        emit_line(to_err, "    --frozen                     Require a current package.lock and use locked resolution.")
        emit_line(to_err, "    -I, --include-path PATH      Add an extra module root.")
        emit_line(to_err, "")
        emit_line(to_err, "  Arguments after -- are forwarded to the module as-is.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    return false


## Per-command help for the project command family.
function print_project_command_help(command: str, to_err: bool) -> bool:
    if command == "test":
        emit_line(
            to_err,
            "Usage: mtc test PATH|DIR [--cc COMPILER] [--profile debug|release] [--platform linux|windows|wasm|android] [--timeout SECONDS] [--mem MB] [--jobs N] [--sanitize] [-n SUBSTRING] [--format human|tap|junit] [--locked] [--frozen] [-I PATH]",
        )
        emit_line(to_err, "")
        emit_line(to_err, "  Discover and run @[test] functions in a Milk Tea source file or directory.")
        emit_line(to_err, "")
        emit_line(to_err, "  Given a file, runs its @[test] functions. Given a directory (or a package")
        emit_line(to_err, "  root), recursively discovers every .mt file that contains @[test] functions,")
        emit_line(to_err, "  runs each as its own test binary, and prints an aggregate summary.")
        emit_line(to_err, "")
        emit_line(to_err, "  Functions annotated with @[test] must take no parameters and return void;")
        emit_line(to_err, "  a failing test aborts via the `assert`/`expect`/`expect_eq`/`expect_ne`")
        emit_line(to_err, "  intrinsics. `mtc test` synthesizes a runner that invokes each test in its")
        emit_line(to_err, "  own process (for isolation) and reports the results. A test file must not")
        emit_line(to_err, "  define `main`.")
        emit_line(to_err, "")
        emit_line(to_err, "  Each test binary runs under a wall-clock timeout and an address-space")
        emit_line(to_err, "  memory cap so a hanging or runaway test cannot stall or exhaust the host.")
        emit_line(to_err, "  Override them with --timeout SECONDS (default 30) and --mem MB (default 1024).")
        emit_line(to_err, "  --jobs N runs up to N test files concurrently, one isolated compiler process")
        emit_line(to_err, "  per shard (default 1); file order, filters and the summary are preserved.")
        emit_line(to_err, "  A file containing `# expect-error: <text>` is a compile-fail fixture: `mtc test`")
        emit_line(to_err, "  requires the compiler to reject it with a diagnostic containing that text.")
        emit_line(to_err, "  --sanitize builds test binaries with AddressSanitizer/UBSan (including leak")
        emit_line(to_err, "  detection); any sanitizer error fails the run.")
        emit_line(to_err, "  -n SUBSTRING runs only @[test] functions whose name contains SUBSTRING (and, in a")
        emit_line(to_err, "  directory, compile-fail fixtures whose filename matches).")
        emit_line(to_err, "  --format tap|junit emits machine-readable results (TAP / JUnit XML) instead of the")
        emit_line(to_err, "  human summary, for CI.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "new":
        emit_line(to_err, "Usage: mtc new NAME [--template NAME]")
        emit_line(to_err, "       mtc new --list [--json]")
        emit_line(to_err, "")
        emit_line(to_err, "  Create a new package from a starter template.")
        emit_line(to_err, "  NAME selects the target directory (or `.` for the current empty directory).")
        emit_line(to_err, "  The directory basename is normalized to a snake_case package name.")
        emit_line(to_err, "  Templates: app (default), empty, lib, cli, game2d.")
        emit_line(to_err, "  The target may be a new directory or an existing empty directory.")
        emit_line(to_err, "  --list prints available templates; --json emits machine-readable metadata.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "init":
        emit_line(to_err, "Usage: mtc init [--template NAME]")
        emit_line(to_err, "       mtc init --list [--json]")
        emit_line(to_err, "")
        emit_line(to_err, "  Initialize a package in the current directory from a starter template.")
        emit_line(to_err, "  Existing unrelated files are preserved; colliding target files are refused.")
        emit_line(to_err, "  Templates: app (default), empty, lib, cli, game2d.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "format":
        emit_line(to_err, "Usage: mtc format PATH|DIR [PATH|DIR ...] [OPTIONS]")
        emit_line(to_err, "")
        emit_line(to_err, "  Format Milk Tea source files.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    --check          Report files that need formatting without writing them.")
        emit_line(to_err, "    --write, -w      Rewrite files in place.")
        emit_line(to_err, "    --tidy           Source-preserving normalize, wrap, and blank lines (default).")
        emit_line(to_err, "    --safe           Alias for --tidy (source-preserving).")
        emit_line(to_err, "    --canonical      AST pretty printer; may drop blank lines and reflow code.")
        emit_line(to_err, "    --preserve       Preserve existing formatting where possible.")
        emit_line(to_err, "    --max-line-length N")
        emit_line(to_err, "                     Override the line length used by tidy mode.")
        emit_line(to_err, "    --timings        Print per-file format timing breakdown.")
        emit_line(to_err, "")
        emit_line(to_err, "  When formatting directories or multiple files, --check or --write is required.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    return false


## Per-command help for the source command family.
function print_source_command_help(command: str, to_err: bool) -> bool:
    if command == "lint":
        emit_line(to_err, "Usage: mtc lint PATH|DIR [OPTIONS]")
        emit_line(to_err, "       mtc lint --init")
        emit_line(to_err, "")
        emit_line(to_err, "  Lint Milk Tea source files and report warnings.")
        emit_line(to_err, "  Some rules and auto-fixes are semantic/import-aware, so lint can use")
        emit_line(to_err, "  the same dependency resolution mode as check/build.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    --init                  Create a default .mt-lint.yml in the current directory.")
        emit_line(to_err, "    --select RULES          Comma-separated list of rule codes to enable.")
        emit_line(to_err, "    --ignore RULES          Comma-separated list of rule codes to suppress.")
        emit_line(to_err, "    --fix                   Apply auto-fixable changes in place.")
        emit_line(to_err, "    --ignore-generated      Skip files that start with '# generated by mtc'.")
        emit_line(to_err, "    --timings               Print lint timing: per-file summary and per-rule breakdown.")
        emit_line(to_err, "    --locked                Use package.lock for semantic dependency resolution.")
        emit_line(
            to_err,
            "    --frozen                Require a current package.lock before semantic dependency resolution.",
        )
        emit_line(to_err, "    -I, --include-path PATH Add an extra module root for semantic resolution.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "lex":
        emit_line(to_err, "Usage: mtc lex PATH")
        emit_line(to_err, "")
        emit_line(to_err, "  Tokenize a source file and print the token stream.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "parse":
        emit_line(to_err, "Usage: mtc parse PATH|DIR [PATH|DIR ...] [--locked] [--frozen] [-I PATH]")
        emit_line(to_err, "")
        emit_line(to_err, "  Parse one or more source files and print the AST.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    --locked               Resolve dependencies from package.lock.")
        emit_line(to_err, "    --frozen               Require a current package.lock.")
        emit_line(to_err, "    -I, --include-path     Add an extra module root.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "lower":
        emit_line(
            to_err, "Usage: mtc lower PATH|DIR [PATH|DIR ...] [--sexpr] [--verify-ir] [--locked] [--frozen] [-I PATH]"
        )
        emit_line(to_err, "")
        emit_line(to_err, "  Lower one or more source files to IR and print it.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "emit-c":
        emit_line(
            to_err,
            "Usage: mtc emit-c PATH|DIR [PATH|DIR ...] [--locked] [--frozen] [--verify-ir] [--split DIR] [-I PATH]",
        )
        emit_line(to_err, "")
        emit_line(to_err, "  Compile one or more source files to C and print the output.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "debug":
        emit_line(to_err, "Usage: mtc debug PATH [--locked] [--frozen] [-I PATH]")
        emit_line(to_err, "")
        emit_line(to_err, "  Print debug information for a source file: tokens, AST, semantic facts,")
        emit_line(to_err, "  binding resolution, and diagnostics.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "inspect":
        emit_line(
            to_err,
            "Usage: mtc inspect PATH|PACKAGE [--format json] [--platform linux|windows|wasm|android] [--locked] [--frozen] [-I PATH]",
        )
        emit_line(to_err, "")
        emit_line(to_err, "  Type-check a source file or package and print its checked declarations,")
        emit_line(to_err, "  import edges, validated attributes, documentation comments and source")
        emit_line(to_err, "  ranges as one deterministic `mtc.inspect.v1` JSON document on stdout.")
        emit_line(to_err, "  Does not lower, link, execute user code, or query the AST text dump.")
        emit_line(to_err, "  Import roots, package manifests, lockfiles and generated artifacts are")
        emit_line(to_err, "  never modified; failures print diagnostics on stderr and exit nonzero.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    return false


## Per-command help for the tooling command family.
function print_tooling_command_help(command: str, to_err: bool) -> bool:
    if command == "deps":
        emit_line(to_err, "Usage: mtc deps SUBCOMMAND")
        emit_line(to_err, "")
        emit_line(to_err, "  Manage package dependencies and package.lock state.")
        emit_line(to_err, "")
        emit_line(to_err, "  Subcommands:")
        emit_line(to_err, "    add          Add or update a package dependency and refresh package.lock.")
        emit_line(to_err, "    remove       Remove a package dependency and refresh package.lock.")
        emit_line(to_err, "    update       Re-resolve dependencies and refresh package.lock.")
        emit_line(to_err, "    tree         Print the package dependency tree for a local package.")
        emit_line(to_err, "    lock         Write or verify a deterministic package.lock for a local package.")
        emit_line(
            to_err,
            "    publish      Publish an exact-version package into the local or configured upstream registry store.",
        )
        emit_line(to_err, "    fetch        Materialize cache-backed sources from package.lock explicitly.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "toolchain":
        emit_line(to_err, "Usage: mtc toolchain SUBCOMMAND")
        emit_line(to_err, "")
        emit_line(to_err, "  Manage the local native toolchain and upstream native library checkouts.")
        emit_line(to_err, "")
        emit_line(to_err, "  Subcommands:")
        emit_line(to_err, "    bootstrap    Download and prepare all upstream native libraries.")
        emit_line(to_err, "    doctor       Check that all required tools and libraries are available.")
        emit_line(to_err, "    tools        Build vendored tool binaries (e.g. tracy-profiler).")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "bindgen":
        emit_line(to_err, "Usage: mtc bindgen MODULE HEADER [OPTIONS]")
        emit_line(to_err, "")
        emit_line(to_err, "  Generate a Milk Tea binding module from a C header.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    -o, --output OUTPUT    Write the generated module to this file.")
        emit_line(
            to_err,
            "    --nullable-policy PATH Apply a JSON nullable policy of symbols documented as returning NULL.",
        )
        emit_line(to_err, "    --nullable-report PATH Write the remaining manual nullable policy report to this file.")
        emit_line(to_err, "    --link LIB             Link against this library (repeatable).")
        emit_line(to_err, "    --include HEADER       Extra #include directive (repeatable).")
        emit_line(to_err, "    --clang PATH           Clang binary to use (default: $CLANG or clang).")
        emit_line(to_err, "    --clang-arg ARG        Extra argument to pass to clang (repeatable).")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "cache":
        emit_line(to_err, "Usage: mtc cache SUBCOMMAND")
        emit_line(to_err, "")
        emit_line(to_err, "  Inspect and manage the build cache.")
        emit_line(to_err, "")
        emit_line(to_err, "  Subcommands:")
        emit_line(to_err, "    purge        Remove the entire build cache.")
        emit_line(to_err, "    status       Show cache directory, entry counts, and total size.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    return false


## Per-command help for the server command family.
function print_server_command_help(command: str, to_err: bool) -> bool:
    if command == "docs":
        emit_line(to_err, "Usage: mtc docs [--list [--json] | --print TOPIC | --search QUERY | --all]")
        emit_line(to_err, "       mtc docs [--open] [--port PORT]")
        emit_line(to_err, "")
        emit_line(to_err, "  Read the Milk Tea documentation in the terminal, or serve the local HTML")
        emit_line(to_err, "  site. The terminal modes are intended for agents and scripts: they print")
        emit_line(to_err, "  the shipped Markdown verbatim, with no pager, color, or HTTP server.")
        emit_line(to_err, "")
        emit_line(to_err, "  Modes:")
        emit_line(to_err, "    --list                List manual topics with slugs, sizes, and titles.")
        emit_line(to_err, "    --print TOPIC         Print one topic as Markdown. TOPIC is a slug or a")
        emit_line(to_err, "                          section number (for example match or 4.2).")
        emit_line(to_err, "    --search QUERY        Case-insensitive search over the manual; prints each")
        emit_line(to_err, "                          matching topic with its first matching line.")
        emit_line(to_err, "    --all                 Print the whole language manual as Markdown.")
        emit_line(to_err, "    --json                With --list or --search, emit JSON.")
        emit_line(to_err, "")
        emit_line(to_err, "  Server options (the default when no mode is given):")
        emit_line(to_err, "    --open, -o            Open the docs in your default browser.")
        emit_line(to_err, "    --port, -p PORT       Listen on a specific port (default: random).")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "std":
        emit_line(to_err, "Usage: mtc std list [--json]")
        emit_line(to_err, "       mtc std show MODULE")
        emit_line(to_err, "       mtc std doc MODULE [SYMBOL] [--json]")
        emit_line(to_err, "       mtc std search QUERY [--json]")
        emit_line(to_err, "")
        emit_line(to_err, "  Inspect the Milk Tea standard library shipped in std/.")
        emit_line(to_err, "")
        emit_line(to_err, "  list    Print every standard library module shipped in std/ with a short")
        emit_line(to_err, "          description and its path on disk, grouped by category, including")
        emit_line(to_err, "          imported-binding wrappers such as raylib or zstd. Raw std/c/*")
        emit_line(to_err, "          binding files are not listed.")
        emit_line(to_err, "  show    Print the source of a module. Accepts dotted or slashed names")
        emit_line(to_err, "          (mem.arena, mem/arena) and resolves platform variants such as")
        emit_line(to_err, "          fs to the active platform file. Generated modules stay")
        emit_line(to_err, "          viewable here (for example c.cjson or raylib).")
        emit_line(to_err, "  doc     Print public declaration signatures and `##` doc comments only,")
        emit_line(to_err, "          without function bodies; type declarations include their fields.")
        emit_line(to_err, "          SYMBOL limits the output to matching names; `push` also matches")
        emit_line(to_err, "          methods such as `Vec.push`.")
        emit_line(to_err, "  search  Search module names, descriptions, and public declaration names,")
        emit_line(to_err, "          signatures, and doc comments. Symbol matches win over prose")
        emit_line(to_err, "          matches within a module; cap at 20 modules / 8 matches.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    --json    Emit list, doc, or search output as JSON.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "examples":
        emit_line(to_err, "Usage: mtc examples list [--json]")
        emit_line(to_err, "       mtc examples show SECTION")
        emit_line(to_err, "")
        emit_line(to_err, "  Print sections of `examples/language_baseline.mt`, the compilable tour of")
        emit_line(to_err, "  the language shipped with release archives. SECTION is the numeric id")
        emit_line(to_err, "  (`16`) or the title slug (`async`).")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    --json    Emit the section index as JSON.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "snapshot":
        emit_line(to_err, "Usage: mtc snapshot INPUT.mt [OPTIONS]")
        emit_line(to_err, "")
        emit_line(to_err, "  Generate an HTML snapshot of a Milk Tea source file with VS Code syntax")
        emit_line(to_err, "  highlighting using the active TextMate grammar and the configured theme.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    --theme, -t PATH      VS Code theme JSON file (default: 2026 Dark).")
        emit_line(to_err, "    --output, -o PATH     Write HTML to PATH instead of stdout.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "lsp":
        emit_line(to_err, "Usage: mtc lsp [OPTIONS]")
        emit_line(to_err, "")
        emit_line(to_err, "  Start the Milk Tea Language Server. Reads JSON-RPC messages from stdin")
        emit_line(to_err, "  and writes responses to stdout. Stderr is reserved for logging.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    --log-level LEVEL     Log verbosity: trace, debug, info, warn, or")
        emit_line(to_err, "                          error (default: warn, set by extension).")
        emit_line(to_err, "    --stdio               Enable stdio transport (default).")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "dap":
        emit_line(to_err, "Usage: mtc dap [OPTIONS]")
        emit_line(to_err, "")
        emit_line(to_err, "  Start the Milk Tea Debug Adapter. Reads DAP messages from stdin")
        emit_line(to_err, "  and writes responses to stdout.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    --backend KIND        Debug backend kind (default: process).")
        emit_line(to_err, "    --adapter-path PATH   Path to an lldb-dap or cppdbg adapter")
        emit_line(to_err, "                          executable or adapter script.")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "query":
        emit_line(
            to_err,
            "Usage: mtc query symbol|references|callers|callees|implementations NAME [PATH_OR_PACKAGE] [options]",
        )
        emit_line(to_err, "       mtc query project [PATH_OR_PACKAGE] [options]")
        emit_line(to_err, "")
        emit_line(to_err, "  Resolve declared symbols and gather typed compiler facts.")
        emit_line(to_err, "  `symbol` is a name lookup: a bare name can return deterministic")
        emit_line(to_err, "  candidates; a qualified name resolves one identity. `--select INDEX`")
        emit_line(to_err, "  chooses a candidate without guessing a module string.")
        emit_line(to_err, "  `references` reports typed uses. `callers` and `callees` report")
        emit_line(to_err, "  direct call edges with stable origin ranges, certainty and reasons,")
        emit_line(to_err, "  plus explicit unresolved/indirect coverage gaps.")
        emit_line(to_err, "  `implementations` maps interfaces/interface methods to proven")
        emit_line(to_err, "  concrete implementations and lists unknown dynamic dispatch.")
        emit_line(to_err, "  `project` describes selected package/target scope, active modules,")
        emit_line(to_err, "  dependency identities and supported build/test scope without")
        emit_line(to_err, "  executing code or walking an unstructured source tree.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    --format human|json           Output format (default human).")
        emit_line(to_err, "    --path PATH                   Project file or package directory.")
        emit_line(to_err, "    --select N                    Choose the Nth candidate (1-based).")
        emit_line(to_err, "    --max-bytes N                 Bound project/callers/callees/")
        emit_line(to_err, "                                  implementations responses (minimum")
        emit_line(to_err, "                                  1536, default 32768).")
        emit_line(to_err, "    --platform PLATFORM           linux|windows|wasm|android.")
        emit_line(to_err, "    --locked, --frozen            Package lock resolution modes.")
        emit_line(to_err, "    -I PATH                       Additional module root (repeatable).")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "context":
        emit_line(to_err, "Usage: mtc context NAME [PATH_OR_PACKAGE] [options]")
        emit_line(to_err, "")
        emit_line(to_err, "  Print bounded, source-linked context for one unique symbol:")
        emit_line(to_err, "  declaration, signature, docs, direct callers/callees,")
        emit_line(to_err, "  type dependencies, relevant tests, nearby control flow, evidence")
        emit_line(to_err, "  edges and coverage gaps. Output is capped by --max-bytes (including")
        emit_line(to_err, "  the trailing newline); truncation and omitted counts are reported.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    --depth N                     Traversal depth (default 2, max 16).")
        emit_line(to_err, "    --max-bytes N                 Hard response cap (minimum 1536;")
        emit_line(to_err, "                                  default 8192).")
        emit_line(to_err, "    --format human|markdown|json  Output format (default human).")
        emit_line(to_err, "    --select N                    Choose the Nth candidate (1-based).")
        emit_line(to_err, "    --path PATH                   Project file or package directory.")
        emit_line(to_err, "    --platform PLATFORM           linux|windows|wasm|android.")
        emit_line(to_err, "    --locked, --frozen            Package lock resolution modes.")
        emit_line(to_err, "    -I PATH                       Additional module root (repeatable).")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "impact":
        emit_line(to_err, "Usage: mtc impact SYMBOL [PATH_OR_PACKAGE] [options]")
        emit_line(to_err, "       mtc impact --since REV [PATH_OR_PACKAGE] [options]")
        emit_line(to_err, "")
        emit_line(to_err, "  Predict possible effects of changing one symbol, or compare a Git")
        emit_line(to_err, "  revision with the working tree (staged, unstaged and untracked files).")
        emit_line(to_err, "  Reports changed symbols/files, reverse call/type/test closure, ABI")
        emit_line(to_err, "  evidence and an explicit full-selection fallback when coverage cannot")
        emit_line(to_err, "  be proven. Analysis is read-only and never runs old project code.")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    --since REV                   Compare Git REV with the working tree.")
        emit_line(to_err, "    --format human|json           Output format (default human).")
        emit_line(to_err, "    --select N                    Choose the Nth symbol candidate (1-based).")
        emit_line(to_err, "    --path PATH                   Project file or package directory.")
        emit_line(to_err, "    --platform PLATFORM           linux|windows|wasm|android.")
        emit_line(to_err, "    --locked, --frozen            Package lock resolution modes.")
        emit_line(to_err, "    -I PATH                       Additional module root (repeatable).")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "verify":
        emit_line(to_err, "Usage: mtc verify [--quick|--changed [--since REV]|--full] [PATH_OR_PACKAGE] [options]")
        emit_line(to_err, "")
        emit_line(to_err, "  Verify a project end to end.")
        emit_line(to_err, "  --quick    Read-only format check, semantic check and lint.")
        emit_line(to_err, "  --changed  Run quick checks over project scope, then build and run")
        emit_line(to_err, "             tests selected by conservative impact analysis against REV")
        emit_line(to_err, "             (default HEAD), with full fallback when coverage cannot be")
        emit_line(to_err, "             proven.")
        emit_line(to_err, "  --full     Quick checks plus the declared project build and every")
        emit_line(to_err, "             discovered test file for the selected target (default).")
        emit_line(to_err, "")
        emit_line(to_err, "  Options:")
        emit_line(to_err, "    --since REV                   Base Git revision for --changed (default HEAD).")
        emit_line(to_err, "    --format human|json           Output format (default human).")
        emit_line(to_err, "    --path PATH                   Project file or package directory.")
        emit_line(to_err, "    --profile debug|release       Build profile (default: package profile).")
        emit_line(to_err, "    --platform PLATFORM           linux|windows|wasm|android.")
        emit_line(to_err, "    --locked, --frozen            Package lock resolution modes.")
        emit_line(to_err, "    --cc COMPILER                 C compiler for build/test children.")
        emit_line(to_err, "    --jobs N                      Parallel build jobs passed to children.")
        emit_line(to_err, "    --timeout SECONDS             Per-test timeout (default 30).")
        emit_line(to_err, "    --mem MB                      Memory cap for child processes (default 2048).")
        emit_line(to_err, "    --no-cache                    Request fresh builds (verify uses --no-cache).")
        emit_line(to_err, "    -Werror                       Treat warnings as failures in check/lint.")
        emit_line(to_err, "    -I PATH                       Additional module root (repeatable).")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    if command == "completions":
        emit_line(to_err, "Usage: mtc completions bash|zsh|fish")
        emit_line(to_err, "")
        emit_line(to_err, "  Print a shell completion script to stdout. Source it (or install it into")
        emit_line(to_err, "  your shell's completion directory) to get tab-completion for mtc commands.")
        emit_line(to_err, "")
        emit_line(to_err, "  Examples:")
        emit_line(to_err, "    mtc completions bash > /etc/bash_completion.d/mtc")
        emit_line(to_err, "    mtc completions zsh  > ~/.zsh/completions/_mtc")
        emit_line(to_err, "    mtc completions fish > ~/.config/fish/completions/mtc.fish")
        if to_err:
            let _ = terminal.flush_stderr()
        return true
    return false


function emit_repair_help_head(to_err: bool) -> void:
    emit_line(to_err, "Usage: mtc repair [PATH_OR_PACKAGE] [options]")
    emit_line(to_err, "")
    emit_line(to_err, "  Preview or apply one compiler-verified local prefer-let repair.")
    emit_line(to_err, "  Preview is read-only and prints deterministic human or mtc.repair.v1")
    emit_line(to_err, "  JSON with the rule, target identity, relative path, original SHA-256,")
    emit_line(to_err, "  zero-based half-open byte range, expected text, replacement, bounded")
    emit_line(to_err, "  unified diff and plan identifier.")
    emit_line(to_err, "  Apply requires --apply PLAN_ID and rediscovers the exact authorized edit;")
    emit_line(to_err, "  stale, ambiguous, overlapping or unsupported edits are refused without")
    emit_line(to_err, "  modifying files.  Multiple preview candidates require --select INDEX.")


function emit_repair_help_tail(to_err: bool) -> void:
    emit_line(to_err, "")
    emit_line(to_err, "  Options:")
    emit_line(to_err, "    --apply PLAN_ID                 Apply exactly the previewed edit.")
    emit_line(to_err, "    --select N                      Choose the Nth candidate (1-based, preview only).")
    emit_line(to_err, "    --format human|json             Output format (default human).")
    emit_line(to_err, "    --path PATH                     Project file or package directory.")
    emit_line(to_err, "    --platform PLATFORM             linux|windows|wasm|android.")
    emit_line(to_err, "    --locked, --frozen              Package lock resolution modes.")
    emit_line(to_err, "    -I PATH                         Additional module root (repeatable).")


function print_repair_command_help(command: str, to_err: bool) -> bool:
    if not command.equal("repair"):
        return false
    emit_repair_help_head(to_err)
    emit_repair_help_tail(to_err)
    if to_err:
        let _ = terminal.flush_stderr()
    return true


function print_rename_command_help(command: str, to_err: bool) -> bool:
    if not command.equal("rename"):
        return false
    emit_line(to_err, "Usage: mtc rename PATH LINE COLUMN NEW_NAME [options]")
    emit_line(to_err, "       mtc rename LINE COLUMN NEW_NAME --path PATH [options]")
    emit_line(to_err, "")
    emit_line(to_err, "  Preview (default, read-only) or apply a same-file rename of one ordinary")
    emit_line(to_err, "  function-local let/var binding.  LINE and COLUMN are 1-based.  The")
    emit_line(to_err, "  deterministic mtc.rename.v1 plan carries the target identity, original")
    emit_line(to_err, "  SHA-256, ordered non-overlapping byte edits, a bounded diff, evidence and")
    emit_line(to_err, "  explicit refusal reasons.")
    emit_line(to_err, "  Apply requires --apply PLAN_ID, revalidates the exact bytes and refuses")
    emit_line(to_err, "  stale or replayed plans without writing.")
    emit_line(to_err, "")
    emit_line(to_err, "  Options:")
    emit_line(to_err, "    --apply PLAN_ID                 Apply exactly the previewed plan.")
    emit_line(to_err, "    --format human|json             Output format (default human).")
    emit_line(to_err, "    --path PATH                     Project file or package directory.")
    emit_line(to_err, "    --platform PLATFORM             linux|windows|wasm|android.")
    emit_line(to_err, "    --locked, --frozen              Package lock resolution modes.")
    emit_line(to_err, "    -I PATH                         Additional module root (repeatable).")
    if to_err:
        let _ = terminal.flush_stderr()
    return true


function print_explain_command_help(command: str, to_err: bool) -> bool:
    if not command.equal("explain"):
        return false
    emit_line(
        to_err,
        "Usage: mtc explain allocations|ownership|dispatch|lowering|contracts NAME [PATH_OR_PACKAGE] [options]",
    )
    emit_line(to_err, "")
    emit_line(to_err, "  Explain compiler decisions for one project function or method.")
    emit_line(to_err, "  `allocations` reports direct allocation sites from lowered IR and")
    emit_line(to_err, "  call paths through project functions to standard-library allocation")
    emit_line(to_err, "  boundaries. `ownership` reports parameter roles, locals, moves,")
    emit_line(to_err, "  raw-pointer transfers, implicit borrows and returned views from")
    emit_line(to_err, "  checked analyzer facts. `dispatch` classifies every call edge as")
    emit_line(to_err, "  static, dynamic or unknown with its mechanism and origin range.")
    emit_line(to_err, "  `lowering` prints the lowered IR instances matched to the symbol.")
    emit_line(to_err, "  `contracts` reports declared behavioral contracts and proof status.")
    emit_line(to_err, "  Output is deterministic, bounded and read-only; JSON uses schema")
    emit_line(to_err, "  `mtc.explain.v1` with canonical ranges, coverage gaps and completeness.")
    emit_line(to_err, "")
    emit_line(to_err, "  Options:")
    emit_line(to_err, "    --format human|json             Output format (default human).")
    emit_line(to_err, "    --select N                      Choose the Nth candidate (1-based).")
    emit_line(to_err, "    --path PATH                     Project file or package directory.")
    emit_line(to_err, "    --platform PLATFORM             linux|windows|wasm|android.")
    emit_line(to_err, "    --locked, --frozen              Package lock resolution modes.")
    emit_line(to_err, "    -I PATH                         Additional module root (repeatable).")
    if to_err:
        let _ = terminal.flush_stderr()
    return true


function print_refactor_command_help(command: str, to_err: bool) -> bool:
    if not command.equal("refactor"):
        return false
    emit_line(
        to_err,
        "Usage: mtc refactor move SYMBOL --to MODULE [PATH_OR_PACKAGE] [options]",
    )
    emit_line(to_err, "       mtc refactor change-signature SYMBOL [PATH_OR_PACKAGE] [options]")
    emit_line(to_err, "")
    emit_line(to_err, "  Preview (default, read-only) or apply a multi-file semantic refactoring.")
    emit_line(to_err, "  `move` relocates one public top-level function between modules in the")
    emit_line(to_err, "  same package, updates every proven reference and manages imports.")
    emit_line(to_err, "  `change-signature` renames parameters, appends defaulted parameters or")
    emit_line(to_err, "  changes parameter defaults and updates named-argument call sites.")
    emit_line(to_err, "  Plans use schema `mtc.refactor.v1`, carry deterministic file SHA-256")
    emit_line(to_err, "  digests, bounded diffs and explicit refusal diagnostics.  Apply requires")
    emit_line(to_err, "  `--apply PLAN_ID`, revalidates exact original bytes and rolls back all")
    emit_line(to_err, "  written files when any write, readback or validation fails.")
    emit_line(to_err, "")
    emit_line(to_err, "  Options:")
    emit_line(to_err, "    --to MODULE                     Destination module for `move`.")
    emit_line(to_err, "    --rename-param OLD=NEW          Rename a parameter and named-argument labels (repeatable).")
    emit_line(to_err, "    --add-param \"NAME: TYPE = EXPR\" Append a defaulted parameter (repeatable).")
    emit_line(to_err, "    --set-default NAME=EXPR         Set or replace a parameter default (repeatable).")
    emit_line(to_err, "    --preview                       Explicit preview mode (the default).")
    emit_line(to_err, "    --apply PLAN_ID                 Apply exactly the previewed plan.")
    emit_line(to_err, "    --select N                      Choose the Nth candidate (1-based, preview only).")
    emit_line(to_err, "    --format human|json             Output format (default human).")
    emit_line(to_err, "    --path PATH                     Project file or package directory.")
    emit_line(to_err, "    --platform PLATFORM             linux|windows|wasm|android.")
    emit_line(to_err, "    --locked, --frozen              Package lock resolution modes.")
    emit_line(to_err, "    -I PATH                         Additional module root (repeatable).")
    if to_err:
        let _ = terminal.flush_stderr()
    return true


## The per-command help (`mtc help <command>`, `mtc <command> --help`).
## Returns false when the command has no help block.
public function print_command_help(command: str, to_err: bool) -> bool:
    if print_refactor_command_help(command, to_err):
        return true
    if print_explain_command_help(command, to_err):
        return true
    if print_rename_command_help(command, to_err):
        return true
    if print_repair_command_help(command, to_err):
        return true
    if print_cli_command_help(command, to_err):
        return true
    if print_project_command_help(command, to_err):
        return true
    if print_source_command_help(command, to_err):
        return true
    if print_tooling_command_help(command, to_err):
        return true
    if print_server_command_help(command, to_err):
        return true
    return false
