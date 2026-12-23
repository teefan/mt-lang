## `mtc context NAME` — bounded symbol context with JSON, Markdown and concise
## human output.

import std.string as string
import std.vec as vec

import mtc.loader.path_resolver as resolver
import mtc.main as main
import mtc.query.context as context_mod
import mtc.query.output as output_mod
import mtc.query.project as project_mod


function context_error(prefix: str, detail: str) -> int:
    var line = string.String.create()
    defer: line.release()
    line.append(prefix)
    line.append(detail)
    main.eprint_line(line.as_str())
    return 1


public function context_command(args: span[str]) -> int:
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var positionals = vec.Vec[str].create()
    defer: positionals.release()
    var format_text = "human"
    var path_opt: Option[str] = Option[str].none
    var platform = resolver.Platform.linux
    var platform_explicit = false
    var locked = false
    var frozen = false
    var select_opt: Option[ptr_uint] = Option[ptr_uint].none
    var depth: ptr_uint = 2
    var max_bytes: ptr_uint = 8192
    var index: ptr_uint = 1
    var seen_separator = false
    while index < args.len:
        let arg = args[index]
        if not seen_separator and (arg == "-I" or arg == "--include-path"):
            if index + 1 >= args.len:
                return context_error("context: ", "-I requires a directory")
            roots.push(args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--":
            seen_separator = true
            index += 1
            continue
        if not seen_separator and arg == "--format":
            if index + 1 >= args.len:
                return context_error("context: ", "--format requires json, markdown, or human")
            format_text = args[index + 1]
            index += 2
            if format_text != "json" and format_text != "markdown" and format_text != "human":
                return context_error("context: ", "--format must be json, markdown, or human")
            continue
        if not seen_separator and arg.starts_with("--format="):
            format_text = arg.slice(9, arg.len - 9)
            index += 1
            if format_text != "json" and format_text != "markdown" and format_text != "human":
                return context_error("context: ", "--format must be json, markdown, or human")
            continue
        if not seen_separator and arg == "--depth":
            if index + 1 >= args.len:
                return context_error("context: ", "--depth requires a positive integer")
            let parsed = main.parse_positive_int(args[index + 1]) else:
                return context_error("context: ", "--depth requires a positive integer")
            if parsed > context_mod.MAX_CONTEXT_DEPTH:
                return context_error("context: ", "--depth must be at most 16")
            depth = parsed
            index += 2
            continue
        if not seen_separator and arg.starts_with("--depth="):
            let parsed = main.parse_positive_int(arg.slice(8, arg.len - 8)) else:
                return context_error("context: ", "--depth requires a positive integer")
            if parsed > context_mod.MAX_CONTEXT_DEPTH:
                return context_error("context: ", "--depth must be at most 16")
            depth = parsed
            index += 1
            continue
        if not seen_separator and arg == "--max-bytes":
            if index + 1 >= args.len:
                return context_error("context: ", "--max-bytes requires a positive integer")
            let parsed = main.parse_positive_int(args[index + 1]) else:
                return context_error("context: ", "--max-bytes requires a positive integer")
            max_bytes = parsed
            index += 2
            continue
        if not seen_separator and arg.starts_with("--max-bytes="):
            let parsed = main.parse_positive_int(arg.slice(12, arg.len - 12)) else:
                return context_error("context: ", "--max-bytes requires a positive integer")
            max_bytes = parsed
            index += 1
            continue
        if not seen_separator and arg == "--path":
            if index + 1 >= args.len:
                return context_error("context: ", "--path requires a path")
            path_opt = Option[str].some(value = args[index + 1])
            index += 2
            continue
        if not seen_separator and arg == "--platform":
            if index + 1 >= args.len:
                return context_error("context: ", "--platform requires a value")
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
        if not seen_separator and arg == "--select":
            if index + 1 >= args.len:
                return context_error("context: ", "--select requires a positive integer")
            let parsed = main.parse_positive_int(args[index + 1]) else:
                return context_error("context: ", "--select requires a positive integer")
            select_opt = Option[ptr_uint].some(value = parsed)
            index += 2
            continue
        if not seen_separator and arg.starts_with("--select="):
            let parsed = main.parse_positive_int(arg.slice(9, arg.len - 9)) else:
                return context_error("context: ", "--select requires a positive integer")
            select_opt = Option[ptr_uint].some(value = parsed)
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
            return context_error("context: unknown option ", arg)
        positionals.push(arg)
        index += 1

    if positionals.len() < 1:
        return context_error("context: ", "expected a symbol name")
    if positionals.len() > 2:
        return context_error("context: ", "unexpected extra operand")
    let query_ptr = positionals.get(0) else:
        return 1
    let query = unsafe: read(query_ptr)
    if path_opt.is_some() and positionals.len() > 1:
        return context_error("context: ", "pass the path either positionally or with --path")
    var operand: Option[str] = path_opt
    if positionals.len() == 2:
        let second_ptr = positionals.get(1) else:
            return 1
        operand = Option[str].some(value = unsafe: read(second_ptr))
    match project_mod.resolve_target(
        operand, roots.as_span(), platform, platform_explicit, locked, frozen,
    ):
        Result.failure as failure:
            var error = failure.error
            defer: error.release()
            let json_mode = format_text == "json"
            if json_mode:
                var label = project_mod.target_label_for(platform, "")
                defer: label.release()
                var doc_out = string.String.create()
                defer: doc_out.release()
                output_mod.write_bare_failure_document(
                    ref_of(doc_out), context_mod.CONTEXT_SCHEMA, label.as_str(),
                    "context/target-error", error.as_str(),
                )
                output_mod.print_json_line(doc_out.as_str())
            else:
                main.eprint_line(error.as_str())
            return 1
        Result.success as resolved:
            var target = resolved.value
            defer: target.release()
            return context_mod.run_context_target(
                query, format_text, max_bytes, depth, select_opt, ref_of(target),
            )
