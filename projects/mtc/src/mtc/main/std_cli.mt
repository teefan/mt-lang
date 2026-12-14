## `mtc std list|show|doc` — the standard-library catalog commands.
## Extracted from main.mt.

import std.env as env
import std.fs as fs
import std.path as path_ops
import std.str as str
import std.string as string
import std.stdio as stdio
import std.vec as vec

import mtc.std_catalog as std_catalog
import mtc.cli_help as cli_help
import mtc.docs_app as docs_app

import mtc.main as main

## Search result caps: keep a noisy query from dumping the whole library.
const STD_SEARCH_MAX_MODULES: ptr_uint = 20
const STD_SEARCH_MAX_MATCHES: ptr_uint = 8


## A standard-library catalog entry (name, doc summary, category, source path).
struct StdCatalogEntry:
    name: string.String
    description: string.String
    category: string.String
    path: string.String


## `mtc std list|show|doc` — list modules, print a module's source, or print
## declaration signatures and doc comments.
public function std_command(args: span[str]) -> int:
    if args.len < 2:
        main.eprint_line("missing std subcommand (expected list, show, or doc)")
        let _ = cli_help.print_command_help("std", true)
        return 1
    let sub = args[1]
    if sub == "list":
        var as_json = false
        var ai: ptr_uint = 2
        while ai < args.len:
            if args[ai] == "--json":
                as_json = true
            else:
                var unknown_opt = string.String.create()
                defer: unknown_opt.release()
                unknown_opt.append("unknown std list option ")
                unknown_opt.append(args[ai])
                main.eprint_line(unknown_opt.as_str())
                return 1
            ai += 1
        return std_list_command(as_json)
    if sub == "show":
        if args.len < 3:
            main.eprint_line("missing module name")
            let _ = cli_help.print_command_help("std", true)
            return 1
        return std_show_command(args[2])
    if sub == "doc":
        return std_doc_command(args)
    if sub == "search":
        return std_search_command(args)
    var unknown_sub = string.String.create()
    defer: unknown_sub.release()
    unknown_sub.append("unknown std subcommand ")
    unknown_sub.append(sub)
    main.eprint_line(unknown_sub.as_str())
    let _ = cli_help.print_command_help("std", true)
    return 1


## Locate the standard library directory: `$MILK_TEA_STD_ROOT` when set, else the
## `std/` directory under the current directory's project root.
function std_root_dir() -> Option[string.String]:
    match env.get("MILK_TEA_STD_ROOT"):
        Option.some as v:
            if fs.is_directory(v.value):
                return Option[string.String].some(value = string.String.from_str(v.value))
        Option.none:
            pass
    var cwd = string.String.create()
    defer: cwd.release()
    match fs.current_directory():
        Result.success as cwd_payload:
            cwd.release()
            cwd = cwd_payload.value
        Result.failure:
            pass
    var roots = vec.Vec[str].create()
    defer: roots.release()
    var owned_roots = vec.Vec[string.String].create()
    defer: owned_roots.release()
    if cwd.len() > 0:
        roots.push(cwd.as_str())
        main.add_module_roots(cwd.as_str(), ref_of(roots), ref_of(owned_roots))
    var i: ptr_uint = 0
    while i < roots.len():
        let rp = roots.get(i) else:
            break
        let root = unsafe: read(rp)
        var candidate = path_ops.join(root, "std")
        if fs.is_directory(candidate.as_str()):
            return Option[string.String].some(value = candidate)
        candidate.release()
        i += 1
    return Option[string.String].none


function std_list_command(as_json: bool) -> int:
    let root_opt = std_root_dir() else:
        stdio.print_line("std: cannot locate the standard library (set MILK_TEA_STD_ROOT)")
        return 1
    var root = root_opt
    defer: root.release()
    var entries = collect_std_entries(root.as_str())
    defer: release_std_entries(ref_of(entries))
    if as_json:
        emit_std_json(ref_of(entries))
        return 0
    print_std_entries(ref_of(entries))
    return 0


function std_module_not_found(name: str) -> void:
    var msg = string.String.create()
    defer: msg.release()
    msg.append("std module not found: ")
    msg.append(name)
    main.eprint_line(msg.as_str())


## Resolve `a.b.c` to `<root>/a/b/c.linux.mt` or `<root>/a/b/c.mt`.
## Module names are relative to `<root>`, so both `mem.arena` and the import
## spelling `std.mem.arena` are accepted; the optional `std.`/`std/` prefix is
## stripped before resolution.
public function std_resolve_module(root: str, name: str) -> Option[string.String]:
    var module_name = name
    if name.starts_with("std.") or name.starts_with("std/"):
        module_name = name.slice(4, name.len - 4)
    if module_name.len == 0 or module_name.contains_substring(".."):
        return Option[string.String].none
    var relative = string.String.create()
    defer: relative.release()
    var i: ptr_uint = 0
    while i < module_name.len:
        let b = module_name.byte_at(i)
        if b == '.':
            relative.push_byte('/')
        else:
            relative.push_byte(b)
        i += 1
    var base_path = path_ops.join(root, relative.as_str())
    defer: base_path.release()

    # `.linux`/`.windows`/`.wasm` variants are preferred over the shared file,
    # matching the compiler's import resolution.
    var variant_path = string.String.create()
    variant_path.append(base_path.as_str())
    variant_path.append(".linux.mt")
    if fs.is_file(variant_path.as_str()):
        return Option[string.String].some(value = variant_path)
    variant_path.release()

    var shared_path = string.String.create()
    shared_path.append(base_path.as_str())
    shared_path.append(".mt")
    if fs.is_file(shared_path.as_str()):
        return Option[string.String].some(value = shared_path)
    shared_path.release()
    return Option[string.String].none


function std_show_command(name: str) -> int:
    let root_opt = std_root_dir() else:
        stdio.print_line("std: cannot locate the standard library (set MILK_TEA_STD_ROOT)")
        return 1
    var root = root_opt
    defer: root.release()
    var path = std_resolve_module(root.as_str(), name) else:
        std_module_not_found(name)
        return 1
    defer: path.release()
    return print_std_source(path.as_str(), name)


function print_std_source(path: str, name: str) -> int:
    match fs.read_text(path):
        Result.success as payload:
            var content = payload.value
            defer: content.release()
            stdio.print_format(c"%.*s", int<-content.as_str().len, content.as_str().data)
            return 0
        Result.failure:
            std_module_not_found(name)
            return 1


## `mtc std doc MODULE [SYMBOL] [--json]`: signatures and `##` doc comments
## only, so an agent can read an API without pages of function bodies.
function std_doc_command(args: span[str]) -> int:
    if args.len < 3 or args[2].starts_with("-"):
        main.eprint_line("missing module name")
        let _ = cli_help.print_command_help("std", true)
        return 1
    let module_name = args[2]
    var symbol: str = ""
    var as_json = false
    var ai: ptr_uint = 3
    while ai < args.len:
        let arg = args[ai]
        if arg == "--json":
            as_json = true
        else if arg.starts_with("-"):
            var unknown = string.String.create()
            defer: unknown.release()
            unknown.append("std doc: unknown option ")
            unknown.append(arg)
            main.eprint_line(unknown.as_str())
            return 1
        else if symbol.len == 0:
            symbol = arg
        else:
            var extra = string.String.create()
            defer: extra.release()
            extra.append("std doc: unexpected argument ")
            extra.append(arg)
            main.eprint_line(extra.as_str())
            return 1
        ai += 1

    let root_opt = std_root_dir() else:
        stdio.print_line("std: cannot locate the standard library (set MILK_TEA_STD_ROOT)")
        return 1
    var root = root_opt
    defer: root.release()
    var path = std_resolve_module(root.as_str(), module_name) else:
        std_module_not_found(module_name)
        return 1
    defer: path.release()

    match fs.read_text(path.as_str()):
        Result.failure:
            std_module_not_found(module_name)
            return 1
        Result.success as payload:
            var source = payload.value
            defer: source.release()
            var declarations = docs_app.extract_declarations(source.as_str())
            defer: docs_app.release_declarations(ref_of(declarations))

            var matches: ptr_uint = 0
            var index: ptr_uint = 0
            while index < declarations.len():
                let entry = declarations.get(index) else:
                    break
                if std_doc_matches(unsafe: read(entry), symbol):
                    matches += 1
                index += 1
            if matches == 0:
                var message = string.String.create()
                defer: message.release()
                message.append("std doc: symbol ")
                message.append(symbol)
                message.append(" not found in ")
                message.append(module_name)
                main.eprint_line(message.as_str())
                return 1

            var summary = string.String.create()
            defer: summary.release()
            match std_catalog.std_registry_lookup(module_name):
                Option.some as info:
                    summary.append(info.value.description)
                Option.none:
                    pass

            if as_json:
                emit_std_doc_json(
                    module_name,
                    path.as_str(),
                    summary.as_str(),
                    source.as_str(),
                    ref_of(declarations),
                    symbol,
                )
            else:
                print_std_doc(
                    module_name,
                    path.as_str(),
                    summary.as_str(),
                    source.as_str(),
                    ref_of(declarations),
                    symbol,
                )
            return 0


function std_doc_matches(declaration: docs_app.Declaration, symbol: str) -> bool:
    if symbol.len == 0:
        return true
    let name = declaration.name.as_str()
    if name.equal(symbol):
        return true
    if name.len <= symbol.len:
        return false
    let offset = name.len - symbol.len
    if not name.slice(offset, symbol.len).equal(symbol):
        return false
    return name.byte_at(offset - 1) == 46


function print_std_doc(
    module_name: str,
    path: str,
    summary: str,
    source: str,
    declarations: ref[vec.Vec[docs_app.Declaration]],
    symbol: str,
) -> void:
    stdio.print_format(c"# std.%.*s", int<-module_name.len, module_name.data)
    if summary.len > 0:
        stdio.print_format(c" — %.*s", int<-summary.len, summary.data)
    stdio.print_line("")
    stdio.print_format(c"# %.*s\n", int<-path.len, path.data)

    var index: ptr_uint = 0
    while index < declarations.len():
        let entry = declarations.get(index) else:
            break
        let declaration = unsafe: read(entry)
        if std_doc_matches(declaration, symbol):
            stdio.print_line("")
            stdio.print_format(
                c"## %.*s [%.*s]\n",
                int<-declaration.name.as_str().len,
                declaration.name.as_str().data,
                int<-declaration.kind.as_str().len,
                declaration.kind.as_str().data,
            )
            var signature = declaration_signature(source, declaration)
            defer: signature.release()
            stdio.print_format(c"%.*s\n", int<-signature.as_str().len, signature.as_str().data)
            if declaration.has_doc:
                stdio.print_format(
                    c"%.*s\n",
                    int<-declaration.doc.as_str().len,
                    declaration.doc.as_str().data,
                )
        index += 1


function emit_std_doc_json(
    module_name: str,
    path: str,
    summary: str,
    source: str,
    declarations: ref[vec.Vec[docs_app.Declaration]],
    symbol: str,
) -> void:
    var buffer = string.String.create()
    defer: buffer.release()
    buffer.append("{\"module\":")
    append_json_string(ref_of(buffer), module_name)
    buffer.append(",\"path\":")
    append_json_string(ref_of(buffer), path)
    buffer.append(",\"summary\":")
    if summary.len > 0:
        append_json_string(ref_of(buffer), summary)
    else:
        buffer.append("null")
    buffer.append(",\"declarations\":[")
    var first = true
    var index: ptr_uint = 0

    while index < declarations.len():
        let entry = declarations.get(index) else:
            break
        let declaration = unsafe: read(entry)
        if std_doc_matches(declaration, symbol):
            if not first:
                buffer.push_byte(',')
            first = false
            buffer.append("{\"kind\":")
            append_json_string(ref_of(buffer), declaration.kind.as_str())
            buffer.append(",\"name\":")
            append_json_string(ref_of(buffer), declaration.name.as_str())
            var signature = declaration_signature(source, declaration)
            defer: signature.release()
            buffer.append(",\"signature\":")
            append_json_string(ref_of(buffer), signature.as_str())
            buffer.append(",\"doc\":")
            if declaration.has_doc:
                append_json_string(ref_of(buffer), declaration.doc.as_str())
            else:
                buffer.append("null")
            buffer.push_byte('}')
        index += 1
    buffer.append("]}")
    stdio.print_format(c"%.*s\n", int<-buffer.as_str().len, buffer.as_str().data)


## The full signature of a declaration: the stored first line plus any
## continuation lines for a multi-line parameter list, stopping at the block
## colon.  Bodies are never included.
public function declaration_signature(source: str, declaration: docs_app.Declaration) -> string.String:
    var result = string.String.from_str(declaration.line.as_str())
    let first = declaration.line.as_str()
    var depth = bracket_delta(first)
    if depth <= 0 and not first.ends_with("->") and not first.ends_with(","):
        return result

    let base_indent = leading_spaces(source_line_at(source, declaration.start_byte))
    var pos = declaration.start_byte
    while pos < source.len and source.byte_at(pos) != 10:
        pos += 1
    if pos < source.len:
        pos += 1

    var gathered: ptr_uint = 0
    while pos < source.len and gathered < 16:
        let line = strip_indent(source_line_at(source, pos), base_indent)
        let trimmed = line.trim_ascii_whitespace()
        if trimmed.len > 0:
            result.push_byte(10)
            result.append(line)
            depth += bracket_delta(line)
            gathered += 1
            if depth <= 0 and trimmed.ends_with(":"):
                break
        var next = pos
        while next < source.len and source.byte_at(next) != 10:
            next += 1
        if next < source.len:
            pos = next + 1
        else:
            pos = source.len
    return result


function source_line_at(source: str, start: ptr_uint) -> str:
    if start >= source.len:
        return ""
    var end = start
    while end < source.len and source.byte_at(end) != 10:
        end += 1
    return source.slice(start, end - start)


function leading_spaces(line: str) -> ptr_uint:
    var count: ptr_uint = 0
    while count < line.len and line.byte_at(count) == 32:
        count += 1
    return count


## Drop up to `count` leading spaces, preserving the relative indentation of a
## continuation line under a declaration.
function strip_indent(line: str, count: ptr_uint) -> str:
    var removed: ptr_uint = 0
    while removed < count and removed < line.len and line.byte_at(removed) == 32:
        removed += 1
    return line.slice(removed, line.len - removed)


function bracket_delta(line: str) -> int:
    var depth: int = 0
    var index: ptr_uint = 0
    while index < line.len:
        let current = line.byte_at(index)
        if current == 40 or current == 91:
            depth += 1
        else if current == 41 or current == 93:
            depth -= 1
        index += 1
    return depth


## `mtc std search QUERY [--json]`: search hand-written module names,
## descriptions, declaration names, signatures, and doc comments.
function std_search_command(args: span[str]) -> int:
    if args.len < 3 or args[2].starts_with("-"):
        main.eprint_line("missing search query")
        let _ = cli_help.print_command_help("std", true)
        return 1
    let query = args[2]
    if query.len == 0:
        main.eprint_line("search query must not be empty")
        return 1
    var as_json = false
    var ai: ptr_uint = 3
    while ai < args.len:
        if args[ai] == "--json":
            as_json = true
        else:
            var unknown = string.String.create()
            defer: unknown.release()
            unknown.append("std search: unknown option ")
            unknown.append(args[ai])
            main.eprint_line(unknown.as_str())
            return 1
        ai += 1

    let root_opt = std_root_dir() else:
        stdio.print_line("std: cannot locate the standard library (set MILK_TEA_STD_ROOT)")
        return 1
    var root = root_opt
    defer: root.release()
    var entries = collect_std_entries(root.as_str())
    defer: release_std_entries(ref_of(entries))
    if as_json:
        emit_std_search_json(query, ref_of(entries))
    else:
        print_std_search(query, ref_of(entries))
    return 0


function std_search_decl_symbol_match(declaration: docs_app.Declaration, source: str, query: str) -> bool:
    if docs_app.ascii_contains_ignore_case(declaration.name.as_str(), query):
        return true
    if docs_app.ascii_contains_ignore_case(declaration.line.as_str(), query):
        return true
    var signature = declaration_signature(source, declaration)
    defer: signature.release()
    return docs_app.ascii_contains_ignore_case(signature.as_str(), query)


function std_search_decl_doc_match(declaration: docs_app.Declaration, query: str) -> bool:
    if not declaration.has_doc:
        return false
    return docs_app.ascii_contains_ignore_case(declaration.doc.as_str(), query)


function std_first_line(value: str) -> str:
    var end: ptr_uint = 0
    while end < value.len and value.byte_at(end) != 10:
        end += 1
    return value.slice(0, end)


function print_std_search(query: str, entries: ref[vec.Vec[StdCatalogEntry]]) -> void:
    stdio.print_format(
        c"mtc %.*s — std search \"%.*s\"\n",
        int<-cli_help.VERSION.len,
        cli_help.VERSION.data,
        int<-query.len,
        query.data,
    )
    var matched: ptr_uint = 0
    var truncated = false
    var index: ptr_uint = 0
    while index < entries.len():
        let entry_ptr = entries.get(index) else:
            break
        let entry = unsafe: read(entry_ptr)
        let module_hit = (
            docs_app.ascii_contains_ignore_case(entry.name.as_str(), query)
            or docs_app.ascii_contains_ignore_case(entry.description.as_str(), query)
        )

        var source = string.String.create()
        defer: source.release()
        match fs.read_text(entry.path.as_str()):
            Result.failure:
                index += 1
                continue
            Result.success as payload:
                source.release()
                source = payload.value

        if not module_hit and not docs_app.ascii_contains_ignore_case(source.as_str(), query):
            index += 1
            continue

        var declarations = docs_app.extract_declarations(source.as_str())
        defer: docs_app.release_declarations(ref_of(declarations))
        var symbol_count: ptr_uint = 0
        var doc_count: ptr_uint = 0
        var di: ptr_uint = 0
        while di < declarations.len():
            let declaration_ptr = declarations.get(di) else:
                break
            let declaration = unsafe: read(declaration_ptr)
            if std_search_decl_symbol_match(declaration, source.as_str(), query):
                symbol_count += 1
            else if std_search_decl_doc_match(declaration, query):
                doc_count += 1
            if symbol_count > STD_SEARCH_MAX_MATCHES and doc_count > STD_SEARCH_MAX_MATCHES:
                break
            di += 1

        # Symbol matches are the precise answer; fall back to prose only when
        # the query names nothing in this module.
        let use_docs = symbol_count == 0
        let match_count = if use_docs: doc_count else: symbol_count
        if not module_hit and match_count == 0:
            index += 1
            continue
        if matched > 0:
            stdio.print_line("")
        stdio.print_format(c"%.*s", int<-entry.name.len, entry.name.data)
        if entry.description.len() > 0:
            stdio.print_format(c" — %.*s", int<-entry.description.len, entry.description.data)
        stdio.print_line("")

        if match_count == 0:
            stdio.print_line("  (module name or description match)")
        else:
            var printed: ptr_uint = 0
            var pi: ptr_uint = 0
            while pi < declarations.len() and printed < STD_SEARCH_MAX_MATCHES:
                let declaration_ptr = declarations.get(pi) else:
                    break
                let declaration = unsafe: read(declaration_ptr)
                let selected = if use_docs:
                    std_search_decl_doc_match(declaration, query)
                else:
                    std_search_decl_symbol_match(declaration, source.as_str(), query)
                if selected:
                    stdio.print_format(
                        c"  %.*s [%.*s]  line %zu\n",
                        int<-declaration.name.as_str().len,
                        declaration.name.as_str().data,
                        int<-declaration.kind.as_str().len,
                        declaration.kind.as_str().data,
                        declaration.start_line + 1,
                    )
                    stdio.print_format(
                        c"    %.*s\n",
                        int<-declaration.line.as_str().len,
                        declaration.line.as_str().data,
                    )
                    if declaration.has_doc:
                        let doc_line = std_first_line(declaration.doc.as_str())
                        stdio.print_format(c"    %.*s\n", int<-doc_line.len, doc_line.data)
                    printed += 1
                pi += 1
            if match_count > printed:
                stdio.print_format(
                    c"  ... more matches; use `mtc std doc %.*s`\n",
                    int<-entry.name.len,
                    entry.name.data,
                )

        matched += 1
        if matched >= STD_SEARCH_MAX_MODULES:
            truncated = true
            break
        index += 1

    if matched == 0:
        stdio.print_line("No std modules match the query.")
        return
    stdio.print_line("")
    stdio.print_format(c"%zu module(s) matched.\n", matched)
    if truncated:
        stdio.print_line("(results truncated; refine the query.)")


function emit_std_search_json(query: str, entries: ref[vec.Vec[StdCatalogEntry]]) -> void:
    var modules = string.String.create()
    defer: modules.release()
    modules.push_byte('[')
    var matched: ptr_uint = 0
    var truncated = false
    var index: ptr_uint = 0
    while index < entries.len():
        let entry_ptr = entries.get(index) else:
            break
        let entry = unsafe: read(entry_ptr)
        let module_hit = (
            docs_app.ascii_contains_ignore_case(entry.name.as_str(), query)
            or docs_app.ascii_contains_ignore_case(entry.description.as_str(), query)
        )

        var source = string.String.create()
        defer: source.release()
        match fs.read_text(entry.path.as_str()):
            Result.failure:
                index += 1
                continue
            Result.success as payload:
                source.release()
                source = payload.value

        if not module_hit and not docs_app.ascii_contains_ignore_case(source.as_str(), query):
            index += 1
            continue

        var declarations = docs_app.extract_declarations(source.as_str())
        defer: docs_app.release_declarations(ref_of(declarations))
        var symbol_count: ptr_uint = 0
        var doc_count: ptr_uint = 0
        var di: ptr_uint = 0
        while di < declarations.len():
            let declaration_ptr = declarations.get(di) else:
                break
            let declaration = unsafe: read(declaration_ptr)
            if std_search_decl_symbol_match(declaration, source.as_str(), query):
                symbol_count += 1
            else if std_search_decl_doc_match(declaration, query):
                doc_count += 1
            if symbol_count > STD_SEARCH_MAX_MATCHES and doc_count > STD_SEARCH_MAX_MATCHES:
                break
            di += 1

        let use_docs = symbol_count == 0
        let match_count = if use_docs: doc_count else: symbol_count
        if not module_hit and match_count == 0:
            index += 1
            continue
        if matched > 0:
            modules.push_byte(',')
        modules.append("{\"name\":")
        append_json_string(ref_of(modules), entry.name.as_str())
        modules.append(",\"description\":")
        if entry.description.len() > 0:
            append_json_string(ref_of(modules), entry.description.as_str())
        else:
            modules.append("null")
        modules.append(",\"matches\":[")
        var first_match = true
        var printed: ptr_uint = 0
        var pi: ptr_uint = 0
        while pi < declarations.len() and printed < STD_SEARCH_MAX_MATCHES:
            let declaration_ptr = declarations.get(pi) else:
                break
            let declaration = unsafe: read(declaration_ptr)
            let selected = if use_docs:
                std_search_decl_doc_match(declaration, query)
            else:
                std_search_decl_symbol_match(declaration, source.as_str(), query)
            if selected:
                if not first_match:
                    modules.push_byte(',')
                first_match = false
                modules.append("{\"kind\":")
                append_json_string(ref_of(modules), declaration.kind.as_str())
                modules.append(",\"name\":")
                append_json_string(ref_of(modules), declaration.name.as_str())
                var signature = declaration_signature(source.as_str(), declaration)
                defer: signature.release()
                modules.append(",\"signature\":")
                append_json_string(ref_of(modules), signature.as_str())
                modules.append(",\"line\":")
                modules.append_format(f"#{declaration.start_line + 1}")
                modules.append(",\"doc\":")
                if declaration.has_doc:
                    append_json_string(ref_of(modules), declaration.doc.as_str())
                else:
                    modules.append("null")
                modules.push_byte('}')
                printed += 1
            pi += 1
        modules.push_byte(']')
        modules.push_byte('}')
        matched += 1
        if matched >= STD_SEARCH_MAX_MODULES:
            truncated = true
            break
        index += 1

    modules.push_byte(']')
    var buffer = string.String.create()
    defer: buffer.release()
    buffer.append("{\"version\":")
    append_json_string(ref_of(buffer), cli_help.VERSION)
    buffer.append(",\"query\":")
    append_json_string(ref_of(buffer), query)
    buffer.append(",\"modules\":")
    buffer.append(modules.as_str())
    buffer.append(",\"truncated\":")
    if truncated:
        buffer.append("true")
    else:
        buffer.append("false")
    buffer.push_byte('}')
    stdio.print_format(c"%.*s\n", int<-buffer.as_str().len, buffer.as_str().data)


function collect_std_entries(root: str) -> vec.Vec[StdCatalogEntry]:
    var entries = vec.Vec[StdCatalogEntry].create()
    match fs.list_entries(root):
        Result.success as names_payload:
            var names = names_payload.value
            defer: names.release()
            var i: ptr_uint = 0
            while i < names.len():
                let name = names.get(i) else:
                    break
                var full = path_ops.join(root, name)
                defer: full.release()
                if name.ends_with(".mt") and fs.is_file(full.as_str()):
                    std_add_entry(ref_of(entries), full.as_str(), std_logical_name(name))
                else if fs.is_directory(full.as_str()) and not name.equal("c"):
                    match fs.list_entries(full.as_str()):
                        Result.success as sub_payload:
                            var subs = sub_payload.value
                            defer: subs.release()
                            var si: ptr_uint = 0
                            while si < subs.len():
                                let sname = subs.get(si) else:
                                    break
                                if sname.ends_with(".mt"):
                                    var sfull = path_ops.join(full.as_str(), sname)
                                    if fs.is_file(sfull.as_str()):
                                        var logical = string.String.create()
                                        logical.append(name)
                                        logical.push_byte('.')
                                        logical.append(std_logical_name(sname))
                                        std_add_entry(ref_of(entries), sfull.as_str(), logical.as_str())
                                        logical.release()
                                    sfull.release()
                                si += 1
                        Result.failure:
                            pass
                i += 1
        Result.failure:
            pass
    entries.sort_by(std_entry_compare)
    return entries


function std_entry_compare(left: ptr[StdCatalogEntry], right: ptr[StdCatalogEntry]) -> int:
    let l = unsafe: read(left).name.as_str()
    let r = unsafe: read(right).name.as_str()
    return l.compare(r)


## The logical module name of a `std/*.mt` file: the stem with any platform
## suffix (`.linux`/`.windows`/`.wasm`) removed.
function std_logical_name(filename: str) -> str:
    let stem = filename.slice(0, filename.len - 3)
    if stem.ends_with(".linux"):
        return stem.slice(0, stem.len - 6)
    if stem.ends_with(".windows"):
        return stem.slice(0, stem.len - 8)
    if stem.ends_with(".wasm"):
        return stem.slice(0, stem.len - 5)
    return stem


## Add (or replace) an entry for a module file.  Generated modules are skipped;
## the shared file beats platform variants, and among variants the host platform
## (linux) wins.
function std_add_entry(entries: ref[vec.Vec[StdCatalogEntry]], path: str, name: str) -> void:
    match fs.read_text(path):
        Result.success as payload:
            var content = payload.value
            defer: content.release()
            let text = content.as_str()
            if text.starts_with("# generated by mtc"):
                return
            var description = string.String.create()
            defer: description.release()
            var category = string.String.create()
            defer: category.release()
            match std_catalog.std_registry_lookup(name):
                Option.some as info:
                    category.append(info.value.category)
                    description.append(info.value.description)
                Option.none:
                    description.append(std_doc_summary(text))
            # Replace an existing entry when this path is preferred.
            var existing: ptr[StdCatalogEntry]?= null
            var idx: ptr_uint = 0
            while idx < entries.len():
                let ep = entries.get(idx) else:
                    break
                if unsafe: read(ep).name.as_str() == name:
                    existing = ep
                    break
                idx += 1
            if existing != null:
                let old_path = unsafe: read(existing).path.as_str()
                if not std_path_preferred(path, old_path):
                    return
                var old = unsafe: read(existing)
                old.description.release()
                old.category.release()
                old.path.release()
                old.description = string.String.from_str(description.as_str())
                old.category = string.String.from_str(category.as_str())
                old.path = string.String.from_str(path)
                unsafe:
                    read(existing) = old
                return
            entries.push(StdCatalogEntry(
                name = string.String.from_str(name),
                description = string.String.from_str(description.as_str()),
                category = string.String.from_str(category.as_str()),
                path = string.String.from_str(path),
            ))
        Result.failure:
            pass


## Prefer a shared file over any platform variant; among variants the host
## platform (linux) wins, then the alphabetically smaller path.
function std_path_preferred(candidate: str, current: str) -> bool:
    let (c_variant, c_platform) = std_path_rank(candidate)
    let (u_variant, u_platform) = std_path_rank(current)
    if c_variant != u_variant:
        return c_variant < u_variant
    if c_platform != u_platform:
        return c_platform < u_platform
    return candidate.compare(current) < 0


function std_path_rank(path: str) -> (int, int):
    var is_variant = false
    var platform = 0
    if path.ends_with(".linux.mt"):
        is_variant = true
        platform = 0
    else if path.ends_with(".windows.mt"):
        is_variant = true
        platform = 1
    else if path.ends_with(".wasm.mt"):
        is_variant = true
        platform = 2
    if is_variant:
        return (1, platform)
    return (0, 0)


## The first `##` doc-comment line of a module, or an empty string.
function std_doc_summary(source: str) -> str:
    var pos: ptr_uint = 0
    while pos < source.len:
        var line_end = pos
        while line_end < source.len and source.byte_at(line_end) != 10:
            line_end += 1
        let line = source.slice(pos, line_end - pos)
        var trimmed = line
        while trimmed.len > 0 and (trimmed.byte_at(0) == 32 or trimmed.byte_at(0) == 9):
            trimmed = trimmed.slice(1, trimmed.len - 1)
        if trimmed.len > 0:
            if trimmed.starts_with("##"):
                var text = trimmed.slice(2, trimmed.len - 2)
                while text.len > 0 and text.byte_at(0) == 32:
                    text = text.slice(1, text.len - 1)
                while text.len > 0 and (text.byte_at(text.len - 1) == 32 or text.byte_at(text.len - 1) == 13):
                    text = text.slice(0, text.len - 1)
                return text
            break
        pos = line_end + 1
    return ""


function release_std_entries(entries: ref[vec.Vec[StdCatalogEntry]]) -> void:
    var i: ptr_uint = 0
    while i < entries.len():
        let ep = entries.get(i) else:
            break
        unsafe:
            var e = read(ep)
            e.name.release()
            e.description.release()
            e.category.release()
            e.path.release()
        i += 1
    entries.release()


function append_padded(buf: ref[string.String], text: str, width: ptr_uint) -> void:
    buf.append(text)
    var pad = if text.len < width: width - text.len else: 0
    while pad > 0:
        buf.push_byte(' ')
        pad -= 1


## Print one aligned catalog row.
function print_std_entry_line(
    name: str,
    description: str,
    path: str,
    name_width: ptr_uint,
    description_width: ptr_uint,
) -> void:
    var line = string.String.create()
    defer: line.release()
    line.append("  ")
    append_padded(ref_of(line), name, name_width)
    line.append("  ")
    let text = if description.len > 0: description else: "(no description)"
    append_padded(ref_of(line), text, description_width)
    line.append("  ")
    line.append(path)
    stdio.print_format(c"%.*s\n", int<-line.as_str().len, line.as_str().data)


function print_std_entries(entries: ref[vec.Vec[StdCatalogEntry]]) -> void:
    var name_width: ptr_uint = 0
    var description_width: ptr_uint = 0
    var i: ptr_uint = 0
    while i < entries.len():
        let ep = entries.get(i) else:
            break
        unsafe:
            let e = read(ep)
            if e.name.as_str().len > name_width:
                name_width = e.name.as_str().len
            if e.description.as_str().len > description_width:
                description_width = e.description.as_str().len
        i += 1
    var ci: ptr_uint = 0
    while ci < std_catalog.std_category_order_count():
        let category = std_catalog.std_category_order_at(ci)
        var printed_header = false
        var ei: ptr_uint = 0
        while ei < entries.len():
            let ep = entries.get(ei) else:
                break
            unsafe:
                let e = read(ep)
                if e.category.as_str() == category and category.len > 0:
                    if not printed_header:
                        stdio.print_format(c"%.*s:\n", int<-category.len, category.data)
                        printed_header = true
                    print_std_entry_line(
                        e.name.as_str(),
                        e.description.as_str(),
                        e.path.as_str(),
                        name_width,
                        description_width,
                    )
            ei += 1
        if printed_header:
            stdio.print_line("")
        ci += 1

    var printed_other = false
    var oi: ptr_uint = 0
    while oi < entries.len():
        let ep = entries.get(oi) else:
            break
        unsafe:
            let e = read(ep)
            if e.category.as_str().len == 0:
                if not printed_other:
                    stdio.print_line("Other:")
                    printed_other = true
                print_std_entry_line(
                    e.name.as_str(),
                    e.description.as_str(),
                    e.path.as_str(),
                    name_width,
                    description_width,
                )
        oi += 1
    if printed_other:
        stdio.print_line("")


public function append_json_string(buf: ref[string.String], text: str) -> void:
    buf.push_byte('"')
    var i: ptr_uint = 0
    while i < text.len:
        let b = text.byte_at(i)
        if b == 34:
            buf.append("\\\"")
        else if b == 92:
            buf.append("\\\\")
        else if b == 10:
            buf.append("\\n")
        else if b == 13:
            buf.append("\\r")
        else if b == 9:
            buf.append("\\t")
        else:
            buf.push_byte(b)
        i += 1
    buf.push_byte('"')


function emit_std_json(entries: ref[vec.Vec[StdCatalogEntry]]) -> void:
    var buf = string.String.create()
    defer: buf.release()
    buf.push_byte('[')
    var i: ptr_uint = 0
    while i < entries.len():
        let ep = entries.get(i) else:
            break
        unsafe:
            let e = read(ep)
            if i > 0:
                buf.push_byte(',')
            buf.append("{\"name\":")
            append_json_string(ref_of(buf), e.name.as_str())
            buf.append(",\"description\":")
            if e.description.as_str().len > 0:
                append_json_string(ref_of(buf), e.description.as_str())
            else:
                buf.append("null")
            buf.append(",\"category\":")
            if e.category.as_str().len > 0:
                append_json_string(ref_of(buf), e.category.as_str())
            else:
                buf.append("null")
            buf.append(",\"path\":")
            append_json_string(ref_of(buf), e.path.as_str())
            buf.push_byte('}')
        i += 1
    buf.push_byte(']')
    stdio.print_format(c"%.*s\n", int<-buf.as_str().len, buf.as_str().data)
