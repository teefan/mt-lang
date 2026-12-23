## `mtc verify` — quick, changed and full verification CLI adapter.

import std.string as string
import std.vec as vec

import mtc.loader.path_resolver as resolver
import mtc.main as main
import mtc.query.output as output_mod
import mtc.query.project as project_mod
import mtc.query.verify as verify_mod


function verify_option_error(prefix: str, detail: str) -> int:
    var line = string.String.create()
    defer: line.release()
    line.append(prefix)
    line.append(detail)
    main.eprint_line(line.as_str())
    return 1


public function verify_command(args: span[str]) -> int:
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var positionals = vec.Vec[str].create()
    defer: positionals.release()
    var mode_text = "full"
    var mode_set = false
    var format_text = "human"
    var since_text = ""
    var path_opt: Option[str] = Option[str].none
    var platform = resolver.Platform.linux
    var platform_explicit = false
    var locked = false
    var frozen = false
    var profile_opt: Option[str] = Option[str].none
    var cc_text = ""
    var jobs: ptr_uint = 0
    var timeout_sec: ptr_uint = 30
    var mem_mb: ptr_uint = 2048
    var werror = false
    var strict_types = true
    var index: ptr_uint = 1
    var seen_separator = false
    while index < args.len:
        let arg = args[index]
        if not seen_separator and (arg == "-I" or arg == "--include-path"):
            if index + 1 >= args.len:
                return verify_option_error("verify: ", "-I requires a directory")
            roots.push(args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--":
            seen_separator = true
            index += 1
            continue
        if not seen_separator and (arg == "--quick" or arg == "--changed" or arg == "--full"):
            var requested = "full"
            if arg == "--quick":
                requested = "quick"
            else if arg == "--changed":
                requested = "changed"
            if mode_set and mode_text != requested:
                return verify_option_error("verify: ", "--quick, --changed and --full are mutually exclusive")
            mode_text = requested
            mode_set = true
            index += 1
            continue
        if not seen_separator and arg == "--since":
            if index + 1 >= args.len:
                return verify_option_error("verify: ", "--since requires a Git revision")
            since_text = args[index + 1]
            index += 2
            continue
        if not seen_separator and arg.starts_with("--since="):
            since_text = arg.slice(8, arg.len - 8)
            index += 1
            continue
        if not seen_separator and arg == "--format":
            if index + 1 >= args.len:
                return verify_option_error("verify: ", "--format requires human or json")
            format_text = args[index + 1]
            index += 2
            if format_text != "human" and format_text != "json":
                return verify_option_error("verify: ", "--format must be human or json")
            continue
        if not seen_separator and arg.starts_with("--format="):
            format_text = arg.slice(9, arg.len - 9)
            index += 1
            if format_text != "human" and format_text != "json":
                return verify_option_error("verify: ", "--format must be human or json")
            continue
        if not seen_separator and arg == "--path":
            if index + 1 >= args.len:
                return verify_option_error("verify: ", "--path requires a path")
            path_opt = Option[str].some(value = args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--platform":
            if index + 1 >= args.len:
                return verify_option_error("verify: ", "--platform requires a value")
            match main.parse_platform_name(args[index + 1]):
                Option.some as parsed:
                    platform = parsed.value
                    platform_explicit = true
                Option.none:
                    return 1
            index += 2
            continue
        if not seen_separator and arg.starts_with("--platform="):
            match main.parse_platform_name(arg.slice(11, arg.len - 11)):
                Option.some as parsed:
                    platform = parsed.value
                    platform_explicit = true
                Option.none:
                    return 1
            index += 1
            continue
        if not seen_separator and arg == "--profile":
            if index + 1 >= args.len:
                return verify_option_error("verify: ", "--profile requires debug or release")
            profile_opt = Option[str].some(value = args[index + 1])
            index += 2
            if profile_opt.unwrap() != "debug" and profile_opt.unwrap() != "release":
                return verify_option_error("verify: ", "--profile must be debug or release")
            continue
        if not seen_separator and arg.starts_with("--profile="):
            let value = arg.slice(10, arg.len - 10)
            if value != "debug" and value != "release":
                return verify_option_error("verify: ", "--profile must be debug or release")
            profile_opt = Option[str].some(value = value)
            index += 1
            continue
        if not seen_separator and arg == "--cc":
            if index + 1 >= args.len:
                return verify_option_error("verify: ", "--cc requires a compiler")
            cc_text = args[index + 1]
            index += 2
            continue
        if not seen_separator and arg == "--jobs":
            if index + 1 >= args.len:
                return verify_option_error("verify: ", "--jobs requires a positive integer")
            let parsed = main.parse_positive_int(args[index + 1]) else:
                return verify_option_error("verify: ", "--jobs requires a positive integer")
            jobs = parsed
            index += 2
            continue
        if not seen_separator and arg.starts_with("--jobs="):
            let parsed = main.parse_positive_int(arg.slice(7, arg.len - 7)) else:
                return verify_option_error("verify: ", "--jobs requires a positive integer")
            jobs = parsed
            index += 1
            continue
        if not seen_separator and arg == "--timeout":
            if index + 1 >= args.len:
                return verify_option_error("verify: ", "--timeout requires a positive integer")
            let parsed = main.parse_positive_int(args[index + 1]) else:
                return verify_option_error("verify: ", "--timeout requires a positive integer")
            timeout_sec = parsed
            index += 2
            continue
        if not seen_separator and arg.starts_with("--timeout="):
            let parsed = main.parse_positive_int(arg.slice(10, arg.len - 10)) else:
                return verify_option_error("verify: ", "--timeout requires a positive integer")
            timeout_sec = parsed
            index += 1
            continue
        if not seen_separator and arg == "--mem":
            if index + 1 >= args.len:
                return verify_option_error("verify: ", "--mem requires a positive integer")
            let parsed = main.parse_positive_int(args[index + 1]) else:
                return verify_option_error("verify: ", "--mem requires a positive integer")
            mem_mb = parsed
            index += 2
            continue
        if not seen_separator and arg.starts_with("--mem="):
            let parsed = main.parse_positive_int(arg.slice(6, arg.len - 6)) else:
                return verify_option_error("verify: ", "--mem requires a positive integer")
            mem_mb = parsed
            index += 1
            continue
        if not seen_separator and arg == "--no-cache":
            index += 1
            continue
        if not seen_separator and (arg == "-Werror" or arg == "--werror"):
            werror = true
            index += 1
            continue
        if not seen_separator and arg == "--strict-types":
            strict_types = true
            index += 1
            continue
        if not seen_separator and arg == "--permissive-types":
            strict_types = false
            index += 1
            continue
        if not seen_separator and arg == "--locked":
            locked = true
            index += 1
            continue
        if not seen_separator and arg == "--frozen":
            frozen = true
            index += 1
            continue
        if not seen_separator and arg.starts_with("-"):
            return verify_option_error("verify: unknown option ", arg)
        positionals.push(arg)
        index += 1

    if since_text.len > 0 and mode_text != "changed":
        return verify_option_error("verify: ", "--since is supported only with --changed")
    if positionals.len() > 1:
        return verify_option_error("verify: ", "unexpected extra operand")
    if path_opt.is_some() and positionals.len() > 0:
        return verify_option_error("verify: ", "pass the path either positionally or with --path")
    if mode_text == "changed" and since_text.len == 0:
        since_text = "HEAD"

    var operand: Option[str] = path_opt
    if positionals.len() == 1:
        let first_ptr = positionals.get(0) else:
            return 1
        operand = Option[str].some(value = unsafe: read(first_ptr))
    let json_mode = format_text == "json"
    var fail_label = project_mod.target_label_for(platform, "")
    defer: fail_label.release()
    var target = project_mod.resolve_target(
        operand, roots.as_span(), platform, platform_explicit, locked, frozen,
    ) else as error:
        defer: error.release()
        return verify_mod.emit_verify_bare_failure(
            json_mode, fail_label.as_str(), "verify/target-error", error.as_str(),
        )
    defer: target.release()
    var profile_text = target.profile_default.as_str()
    match profile_opt:
        Option.some as chosen:
            profile_text = chosen.value
        Option.none:
            pass
    var options = verify_mod.VerifyOptions(
        mode = mode_text,
        json_mode = json_mode,
        since = since_text,
        profile = profile_text,
        include_paths = roots.as_span(),
        locked = locked,
        frozen = frozen,
        jobs = jobs,
        timeout_sec = timeout_sec,
        mem_mb = mem_mb,
        werror = werror,
        cc = cc_text,
        strict_types = strict_types,
    )
    return verify_mod.run_verify(ref_of(target), ref_of(options))
