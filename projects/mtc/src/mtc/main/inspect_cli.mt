## `mtc inspect PATH|PACKAGE --format json` — semantic inspection CLI.
##
## Emits one `mtc.inspect.v1` JSON document to stdout on success.  Failures
## write structured `error[code]: message -- path:line:column` lines to stderr,
## leave stdout empty, and exit 1.

import std.fmt as fmt
import std.fs as fs
import std.string as string
import std.stdio as stdio
import std.vec as vec

import mtc.cli_help as cli_help
import mtc.inspect as inspect_mod
import mtc.inspect.context as inspect_ctx
import mtc.loader.module_loader as loader
import mtc.loader.package_manifest as package_manifest
import mtc.loader.path_resolver as resolver
import mtc.main as main
import mtc.query.project as project_mod
import mtc.query.snapshot as snapshot_mod
import mtc.semantic.analyzer as analyzer


function option_error(message: str) -> int:
    main.eprint_line(message)
    return 1


function parse_inspect_value(arg: str) -> bool:
    return arg.equal("json")


function extract_option_value(
    arg: str,
    args: span[str],
    index: ref[ptr_uint],
    prefix: str,
) -> Option[str]:
    if arg.equal(prefix):
        if read(index) + 1 >= args.len:
            return Option[str].none()
        read(index) += 2
        return Option[str].some(value = args[read(index) - 1])
    if arg.starts_with(prefix) and arg.len > prefix.len + 1 and arg.byte_at(prefix.len) == 61:
        let value = arg.slice(prefix.len + 1, arg.len - prefix.len - 1)
        read(index) += 1
        return Option[str].some(value = value)
    return Option[str].none()


function print_outcome_diagnostics(outcome: ref[inspect_mod.Outcome]) -> void:
    var index: ptr_uint = 0
    while index < outcome.diagnostics.len():
        let item = outcome.diagnostics.get(index) else:
            break
        let diagnostic = unsafe: read(item)
        var line = string.String.create()
        defer: line.release()
        line.append("error[")
        line.append(diagnostic.code.as_str())
        line.append("]: ")
        line.append(diagnostic.message.as_str())
        if diagnostic.path.as_str().len > 0:
            line.append(" -- ")
            line.append(diagnostic.path.as_str())
            line.push_byte(58)
            fmt.append_ptr_uint(ref_of(line), diagnostic.line)
            line.push_byte(58)
            fmt.append_ptr_uint(ref_of(line), diagnostic.column)
        main.eprint_line(line.as_str())
        index += 1


function resolve_platform_default(
    path: str,
    explicit_platform: bool,
    platform: ref[resolver.Platform],
    android_abi: ref[string.String],
) -> int:
    var abs_owned = loader.absolute_path(path)
    defer: abs_owned.release()
    match package_manifest.load_package_manifest_for(abs_owned.as_str()):
        Result.failure as failure:
            if explicit_platform:
                var error = failure.error
                error.release()
                return 0
            main.eprint_line(failure.error.as_str())
            failure.error.release()
            return 1
        Result.success as loaded:
            match loaded.value:
                Option.some as package_opt:
                    var package = package_opt.value
                    defer: package.release()
                    if not explicit_platform:
                        match main.parse_platform_name(package.platform):
                            Option.some as parsed:
                                read(platform) = parsed.value
                            Option.none:
                                return 1
                    if package.android_abis.len() > 0:
                        var joined = string.String.create()
                        var abi_index: ptr_uint = 0
                        while abi_index < package.android_abis.len():
                            let item = package.android_abis.get(abi_index) else:
                                break
                            if abi_index > 0:
                                joined.push_byte('+')
                            joined.append(unsafe: read(item).as_str())
                            abi_index += 1
                        read(android_abi).release()
                        read(android_abi) = joined
                Option.none:
                    pass
    return 0


function inspect_library_package_full(
    input: str,
    include_paths: span[str],
    platform: resolver.Platform,
    platform_explicit: bool,
    locked: bool,
    frozen: bool,
    android_abi: str,
) -> int:
    let target_opt = project_mod.resolve_target(
        Option[str].some(value = input), include_paths, platform,
        platform_explicit, locked, frozen,
    ) else as error:
        defer: error.release()
        main.eprint_line(error.as_str())
        return 1
    var target = target_opt
    defer: target.release()
    analyzer.set_strict_attribute_validation(false)
    var snapshot = snapshot_mod.open_snapshot(ref_of(target))
    analyzer.set_strict_attribute_validation(true)
    defer: snapshot.release()
    var outcome = inspect_mod.inspect_loaded_program_with_abi(
        ref_of(snapshot.program),
        target.path_root.as_str(),
        target.root_module.as_str(),
        target.entry_rel.as_str(),
        "__mt_snapshot_root",
        platform,
        android_abi,
    )
    defer: outcome.release()
    if outcome.ok:
        stdio_print_json(outcome.json.as_str())
        return 0
    print_outcome_diagnostics(ref_of(outcome))
    if outcome.diagnostics.len() == 0:
        main.eprint_line("inspect failed")
    return 1


public function inspect_command(args: span[str]) -> int:
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var owned_roots = vec.Vec[string.String].create()
    defer: owned_roots.release()
    var rest = vec.Vec[str].create()
    defer: rest.release()
    let tail = unsafe: span[str](data = args.data + 1, len = args.len - 1)
    main.split_include_pairs(tail, ref_of(roots), ref_of(rest))
    var query_roots = vec.Vec[str].create()
    defer: query_roots.release()
    var query_root_index: ptr_uint = 0
    while query_root_index < roots.len():
        let query_root_ptr = roots.get(query_root_index) else:
            break
        query_roots.push(unsafe: read(query_root_ptr))
        query_root_index += 1

    var platform = resolver.Platform.linux
    var platform_explicit = false
    var locked = false
    var frozen = false
    var operand: Option[str] = Option[str].none
    var index: ptr_uint = 0
    var seen_separator = false
    while index < rest.len():
        let arg_ptr = rest.get(index) else:
            break
        let arg = unsafe: read(arg_ptr)
        if not seen_separator and arg.equal("--"):
            seen_separator = true
            index += 1
            continue
        if not seen_separator and (arg.equal("--format") or arg.starts_with("--format=")):
            let value = extract_option_value(arg, rest.as_span(), ref_of(index), "--format") else:
                return option_error("inspect: --format requires a value")
            if not parse_inspect_value(value):
                return option_error("inspect: --format must be json")
            continue
        if arg.equal("--locked"):
            locked = true
            index += 1
            continue
        if arg.equal("--frozen"):
            frozen = true
            index += 1
            continue
        if not seen_separator and (arg.equal("--platform") or arg.starts_with("--platform=")):
            let value = extract_option_value(arg, rest.as_span(), ref_of(index), "--platform") else:
                return option_error("inspect: --platform requires a value")
            match main.parse_platform_name(value):
                Option.some as parsed:
                    platform = parsed.value
                    platform_explicit = true
                Option.none:
                    return 1
            continue
        if not seen_separator and (arg.equal("-I") or arg.equal("--include-path")):
            return option_error("inspect: -I requires a directory")
        if not seen_separator and arg.starts_with("-"):
            var message = string.String.create()
            defer: message.release()
            message.append("inspect: unknown option ")
            message.append(arg)
            return option_error(message.as_str())
        match operand:
            Option.none:
                operand = Option[str].some(value = arg)
            Option.some:
                return option_error("inspect: accepts a single source path or package")
        index += 1

    var input: str = ""
    match operand:
        Option.some as given:
            input = given.value
        Option.none:
            if fs.is_file("package.toml"):
                input = "."
            else:
                main.eprint_line("missing source file path")
                cli_help.print_usage(true)
                return 1

    main.add_module_roots(input, ref_of(roots), ref_of(owned_roots))
    if main.apply_package_resolution(
        input, locked, frozen, ref_of(roots), ref_of(owned_roots)
    ) != 0:
        return 1
    var android_abi = string.String.create()
    defer: android_abi.release()
    if resolve_platform_default(input, platform_explicit, ref_of(platform), ref_of(android_abi)) != 0:
        return 1

    var entry_owner = string.String.create()
    defer: entry_owner.release()
    var source_root_owner = string.String.create()
    defer: source_root_owner.release()
    var effective: str = ""
    var resolved_library_entry = false
    var library_full_package = false
    if fs.is_directory(input):
        var abs_input = loader.absolute_path(input)
        defer: abs_input.release()
        match package_manifest.load_package_manifest_for(abs_input.as_str()):
            Result.success as loaded:
                match loaded.value:
                    Option.some as package_opt:
                        var package = package_opt.value
                        defer: package.release()
                        if package.kind == package_manifest.PackageKind.library:
                            match package_manifest.find_library_umbrella(
                                package.source_root.as_str(), package.name.as_str(), platform,
                            ):
                                Option.some as umbrella_opt:
                                    var umbrella = umbrella_opt.value
                                    defer: umbrella.release()
                                    entry_owner.append(umbrella.as_str())
                                    effective = entry_owner.as_str()
                                    resolved_library_entry = true
                                Option.none:
                                    match package_manifest.find_library_primary(
                                        package.source_root.as_str(), package.name.as_str(), platform,
                                    ):
                                        Option.some as primary_opt:
                                            var primary = primary_opt.value
                                            defer: primary.release()
                                            entry_owner.append(primary.as_str())
                                            effective = entry_owner.as_str()
                                            resolved_library_entry = true
                                            library_full_package = true
                                        Option.none:
                                            pass
                    Option.none:
                        pass
            Result.failure as failure:
                var error = failure.error
                error.release()
    if not resolved_library_entry:
        let resolved = main.effective_source_path(
            input, ref_of(roots), ref_of(entry_owner), ref_of(source_root_owner)
        ) else:
            return 1
        effective = resolved
    if not fs.exists(effective):
        var missing = string.String.create()
        defer: missing.release()
        missing.append("source file not found: ")
        missing.append(input)
        main.eprint_line(missing.as_str())
        return 1
    if library_full_package:
        return inspect_library_package_full(
            input, query_roots.as_span(), platform, platform_explicit,
            locked, frozen, android_abi.as_str(),
        )

    var outcome = inspect_mod.inspect_path_with_abi(
        effective, roots.as_span(), platform, android_abi.as_str()
    )
    defer: outcome.release()
    if outcome.ok:
        let json_text = outcome.json.as_str()
        stdio_print_json(json_text)
        return 0
    print_outcome_diagnostics(ref_of(outcome))
    if outcome.diagnostics.len() == 0:
        main.eprint_line("inspect failed")
    return 1


function stdio_print_json(json_text: str) -> void:
    stdio.print_format(c"%.*s\n", int<-json_text.len, json_text.data)
