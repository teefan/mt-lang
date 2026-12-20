## `mtc pack [PATH] [-o OUTPUT] [--style xml|markdown] [--ignore GLOBS]
## [--include GLOBS]`: pack a project tree into one document for AI review.

import std.fs as fs
import std.path as path_ops
import std.string as string

import mtc.main as main
import mtc.pack.collect as collect
import mtc.pack.ignore as ignore
import mtc.pack.output as output


public function pack_command(args: span[str]) -> int:
    var operand = ""
    var output_path = ""
    var style = output.Style.xml
    var cli_ignore = ignore.Rules.create()
    defer: cli_ignore.release()
    var cli_include = ignore.Rules.create()
    defer: cli_include.release()
    var ai: ptr_uint = 1
    while ai < args.len:
        let arg = args[ai]
        if arg == "--":
            # What follows is the operand, even when it starts with a dash.
            let rest = args.len - ai - 1
            if rest > 1 or (rest == 1 and operand.len > 0):
                return fail_detail("unexpected argument ", args[args.len - 1])
            if rest == 1:
                operand = args[ai + 1]
            break
        if arg == "-o" or arg == "--output":
            if ai + 1 >= args.len:
                return fail_detail("missing value for ", arg)
            output_path = args[ai + 1]
            ai += 2
            continue
        if arg == "--style":
            if ai + 1 >= args.len:
                return fail("missing value for --style")
            let parsed = output.style_from_name(args[ai + 1]) else:
                return fail_detail("style must be xml or markdown, not ", args[ai + 1])
            style = parsed
            ai += 2
            continue
        if arg == "--ignore" or arg == "--include":
            if ai + 1 >= args.len:
                return fail_detail("missing value for ", arg)
            if arg == "--ignore":
                add_patterns(ref_of(cli_ignore), args[ai + 1])
            else:
                add_patterns(ref_of(cli_include), args[ai + 1])
            ai += 2
            continue
        if arg.starts_with("-"):
            return fail_detail("unknown option ", arg)
        if operand.len > 0:
            return fail_detail("unexpected argument ", arg)
        operand = arg
        ai += 1

    let root = if operand.len > 0: operand else: "."
    var skip = string.String.create()
    defer: skip.release()
    if output_path.len > 0:
        let resolved = absolute_output_path(output_path) else:
            return fail_detail("cannot resolve the output path ", output_path)
        skip.release()
        skip = resolved
    var selection = collect.Selection.create()
    match collect.collect(root, ref_of(cli_ignore), ref_of(cli_include), skip.as_str()):
        Result.failure as failed:
            selection.release()
            var reason = failed.error
            return fail_owned(ref_of(reason))
        Result.success as selected:
            selection.release()
            selection = selected.value
    defer: selection.release()

    var sink = output.Sink.to_stdout()
    if output_path.len > 0:
        let opened = output.Sink.open(output_path) else:
            return fail_detail("cannot open the output file ", output_path)
        sink = opened
    let rendered = output.render(ref_of(sink), style, ref_of(selection), root)
    let closed = sink.close()
    if not rendered or not closed:
        return fail("could not write the pack")
    if not main.cli_is_quiet():
        report(output_path, ref_of(selection))
    return 0


## The summary on stderr: what was packed, and what the secret guard refused.
function report(output_path: str, selection: ref[collect.Selection]) -> void:
    var text_files: ptr_uint = 0
    var total: ptr_uint = 0
    var index: ptr_uint = 0
    while index < selection.entries.len():
        let entry = selection.entries.get(index) else:
            break
        let is_text = unsafe: read(entry).text
        let size = unsafe: read(entry).size
        if is_text:
            text_files += 1
            total += size
        index += 1

    var line = string.String.create()
    defer: line.release()
    line.append("pack: ")
    if output_path.len > 0:
        line.append("wrote ")
        line.append(output_path)
        line.append(": ")
    line.append_format(f"#{text_files} files, #{total} bytes")
    if selection.non_text > 0:
        line.append_format(f", #{selection.non_text} non-text files listed without content")
    main.eprint_line(line.as_str())

    if selection.guarded.len() == 0:
        return
    line.clear()
    line.append_format(f"pack: #{selection.guarded.len()} file(s) left out by the secret guard (pass --include to keep one):")
    main.eprint_line(line.as_str())
    var guarded_index: ptr_uint = 0
    while guarded_index < selection.guarded.len():
        let guarded = selection.guarded.get(guarded_index) else:
            break
        line.clear()
        line.append("  ")
        line.append(unsafe: read(guarded).rel.as_str())
        line.append(": ")
        line.append(unsafe: read(guarded).reason)
        main.eprint_line(line.as_str())
        guarded_index += 1


## The absolute path of an output that may not exist yet.  Its parent is
## resolved, so a pack written inside the tree recognizes itself.
function absolute_output_path(path: str) -> Option[string.String]:
    var base = output_directory(path_ops.dirname(path)) else as error:
        error.release()
        return Option[string.String].none
    let joined = path_ops.join(base.as_str(), path_ops.basename(path))
    base.release()
    return Option[string.String].some(value = joined)


function output_directory(parent: str) -> Result[string.String, fs.Error]:
    if parent == ".":
        return fs.current_directory()
    return fs.canonicalize(parent)


## Comma-separated patterns, each relative to the pack root.
function add_patterns(rules: ref[ignore.Rules], list: str) -> void:
    var rest = list
    while true:
        let comma = rest.find_byte(44) else:
            read(rules).add_line(rest, "")
            return
        read(rules).add_line(rest.slice(0, comma), "")
        rest = rest.slice(comma + 1, rest.len - comma - 1)


function fail(detail: str) -> int:
    return fail_detail("", detail)


function fail_detail(prefix: str, detail: str) -> int:
    var message = string.String.create()
    message.append("pack: ")
    message.append(prefix)
    message.append(detail)
    main.eprint_line(message.as_str())
    message.release()
    return 1


## Releases `detail`.
function fail_owned(detail: ref[string.String]) -> int:
    var message = string.String.from_str("pack: ")
    message.append(detail.as_str())
    detail.release()
    main.eprint_line(message.as_str())
    message.release()
    return 1
