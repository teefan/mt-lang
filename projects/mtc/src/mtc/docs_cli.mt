## `mtc docs` terminal modes and `mtc examples`: the LLM-facing retrieval
## surface over the shipped Markdown manual and the compilable language tour.
##
## `mtc docs --list` prints topic slugs, sizes, and titles; `--print TOPIC`
## emits one manual section as Markdown; `--all` emits the whole manual.  With
## no mode flag the command still serves the HTML documentation site.
##
## `mtc examples list/show` slices `examples/language_baseline.mt` (shipped as
## `docs/examples/language_baseline.mt` in release archives) by its section
## markers, so an agent can retrieve a known-compiling snippet.

import std.fs as fs
import std.path as path_ops
import std.stdio as stdio
import std.string as string
import std.str as text
import std.vec as vec

import mtc.cli_help as cli_help
import mtc.docs_app as docs_app
import mtc.main as main

## One manual section: a level-2 (`##`) topic or a level-3 (`###`) subtopic.
## `end_line`/`end_byte` are exclusive and point at the next heading at the
## same or a higher level.
public struct Topic:
    level: ptr_uint
    number: string.String
    title: string.String
    slug: string.String
    start_line: ptr_uint
    end_line: ptr_uint
    start_byte: ptr_uint
    end_byte: ptr_uint

## One section of the compilable language baseline.
public struct ExampleSection:
    id: string.String
    title: string.String
    slug: string.String
    start_line: ptr_uint
    end_line: ptr_uint
    start_byte: ptr_uint
    end_byte: ptr_uint

## One manual topic that contains at least one case-insensitive match.
public struct TopicMatch:
    topic_index: ptr_uint
    count: ptr_uint
    line: ptr_uint
    byte: ptr_uint

const SPACES: str = "                                                "


extending Topic:
    public editable function release() -> void:
        this.number.release()
        this.title.release()
        this.slug.release()


extending ExampleSection:
    public editable function release() -> void:
        this.id.release()
        this.title.release()
        this.slug.release()


public function release_topics(values: ref[vec.Vec[Topic]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let value = values.get(index) else:
            break
        unsafe:
            read(value).release()
        index += 1
    values.release()


public function release_examples(values: ref[vec.Vec[ExampleSection]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let value = values.get(index) else:
            break
        unsafe:
            read(value).release()
        index += 1
    values.release()


## `mtc docs [--list [--json] | --print TOPIC | --search QUERY | --all]` and
## the server mode.
public function run(args: span[str]) -> int:
    var port: int = 0
    var open_flag = false
    var server_option_seen = false
    var mode: ptr_uint = 0
    var print_topic_arg: str = ""
    var search_query: str = ""
    var as_json = false

    var ai: ptr_uint = 1
    while ai < args.len:
        let arg = args[ai]
        if arg == "--port" or arg == "-p":
            server_option_seen = true
            if ai + 1 < args.len:
                port = parse_docs_port(args[ai + 1])
                ai += 2
            else:
                ai += 1
            continue
        if arg == "--open" or arg == "-o":
            open_flag = true
            server_option_seen = true
            ai += 1
            continue
        if arg == "--list":
            if mode != 0:
                return docs_usage_error("docs: --list, --print, --search, and --all are mutually exclusive")
            mode = 1
            ai += 1
            continue
        if arg == "--all":
            if mode != 0:
                return docs_usage_error("docs: --list, --print, --search, and --all are mutually exclusive")
            mode = 3
            ai += 1
            continue
        if arg == "--print":
            if mode != 0:
                return docs_usage_error("docs: --list, --print, --search, and --all are mutually exclusive")
            if ai + 1 >= args.len:
                return docs_usage_error("docs: --print needs a topic slug or section number")
            print_topic_arg = args[ai + 1]
            mode = 2
            ai += 2
            continue
        if arg == "--search":
            if mode != 0:
                return docs_usage_error("docs: --list, --print, --search, and --all are mutually exclusive")
            if ai + 1 >= args.len:
                return docs_usage_error("docs: --search needs a query")
            search_query = args[ai + 1]
            if search_query.len == 0:
                return docs_usage_error("docs: --search needs a non-empty query")
            mode = 4
            ai += 2
            continue
        if arg == "--json":
            as_json = true
            ai += 1
            continue
        var unknown = string.String.create()
        defer: unknown.release()
        unknown.append("docs: unknown option ")
        unknown.append(arg)
        return docs_usage_error(unknown.as_str())

    if as_json and mode != 1 and mode != 4:
        return docs_usage_error("docs: --json is only valid with --list or --search")
    if mode != 0 and server_option_seen:
        return docs_usage_error("docs: --open and --port are only valid in server mode")

    if mode == 0:
        var root = docs_app.repo_root() else:
            main.eprint_line("docs: documentation root not found")
            return 1
        defer: root.release()
        return docs_app.serve(root.as_str(), port, open_flag)

    var path = manual_path() else:
        main.eprint_line("docs: language manual not found (docs/language-manual.md beside the compiler)")
        return 1
    defer: path.release()

    match fs.read_text(path.as_str()):
        Result.failure:
            main.eprint_line("docs: could not read docs/language-manual.md")
            return 1
        Result.success as payload:
            var source = payload.value
            defer: source.release()
            let source_text = source.as_str()

            if mode == 3:
                stdio.print_format(c"%.*s", int<-source_text.len, source_text.data)
                return 0

            var topics = parse_topics(source_text)
            defer: release_topics(ref_of(topics))

            if mode == 1:
                if as_json:
                    print_topic_json(ref_of(topics))
                else:
                    print_topic_list(ref_of(topics))
                return 0

            if mode == 4:
                if as_json:
                    print_topic_search_json(search_query, ref_of(topics), source_text)
                else:
                    print_topic_search(search_query, ref_of(topics), source_text)
                return 0

            match find_topic(ref_of(topics), print_topic_arg):
                Option.some as found:
                    let entry = topics.get(found.value) else:
                        return 1
                    let topic = unsafe: read(entry)
                    let section = source_text.slice(topic.start_byte, topic.end_byte - topic.start_byte)
                    stdio.print_format(c"%.*s", int<-section.len, section.data)
                    if section.len > 0 and section.byte_at(section.len - 1) != 10:
                        stdio.print_line("")
                    return 0
                Option.none:
                    var message = string.String.create()
                    defer: message.release()
                    message.append("docs: unknown topic ")
                    message.append(print_topic_arg)
                    main.eprint_line(message.as_str())
                    main.eprint_line("Run `mtc docs --list` to see the available topics.")
                    return 1


## `mtc examples list [--json]` / `mtc examples show SECTION`.
public function examples_command(args: span[str]) -> int:
    if args.len < 2:
        return examples_usage_error("examples: missing subcommand (expected list or show)")
    let sub = args[1]
    if sub == "list":
        var as_json = false
        var ai: ptr_uint = 2
        while ai < args.len:
            if args[ai] == "--json":
                as_json = true
            else:
                var unknown = string.String.create()
                defer: unknown.release()
                unknown.append("examples: unknown option ")
                unknown.append(args[ai])
                return examples_usage_error(unknown.as_str())
            ai += 1
        return examples_list(as_json)
    if sub == "show":
        if args.len < 3:
            return examples_usage_error("examples: show needs a section id or slug")
        if args.len > 3:
            return examples_usage_error("examples: show accepts one section id or slug")
        return examples_show(args[2])
    var unknown = string.String.create()
    defer: unknown.release()
    unknown.append("examples: unknown subcommand ")
    unknown.append(sub)
    return examples_usage_error(unknown.as_str())


function docs_usage_error(message: str) -> int:
    main.eprint_line(message)
    let _ = cli_help.print_command_help("docs", true)
    return 1


function examples_usage_error(message: str) -> int:
    main.eprint_line(message)
    let _ = cli_help.print_command_help("examples", true)
    return 1


function parse_docs_port(value: str) -> int:
    if value.len == 0:
        return 0
    var result: int = 0
    var index: ptr_uint = 0
    while index < value.len:
        let ch = value.byte_at(index)
        if ch < 48 or ch > 57:
            return 0
        result = result * 10 + int<-(ch - 48)
        if result > 65535:
            return 0
        index += 1
    return result


## The installed/checkout manual, resolved from the compiler binary so the
## command works from any working directory.
function manual_path() -> Option[string.String]:
    let root_opt = docs_app.repo_root() else:
        return Option[string.String].none
    var root = root_opt
    defer: root.release()
    var path = path_ops.join(root.as_str(), "docs/language-manual.md")
    if fs.is_file(path.as_str()):
        return Option[string.String].some(value = path)
    path.release()
    return Option[string.String].none


## The language baseline: release archives store it under `docs/examples/`, a
## checkout keeps the source under `examples/`.
function baseline_path() -> Option[string.String]:
    let root_opt = docs_app.repo_root() else:
        return Option[string.String].none
    var root = root_opt
    defer: root.release()

    var released = path_ops.join(root.as_str(), "docs/examples/language_baseline.mt")
    if fs.is_file(released.as_str()):
        return Option[string.String].some(value = released)
    released.release()

    var checkout = path_ops.join(root.as_str(), "examples/language_baseline.mt")
    if fs.is_file(checkout.as_str()):
        return Option[string.String].some(value = checkout)
    checkout.release()
    return Option[string.String].none


function line_end_at(source: str, start: ptr_uint) -> ptr_uint:
    var end = start
    while end < source.len and source.byte_at(end) != 10:
        end += 1
    return end


function line_at(source: str, start: ptr_uint) -> str:
    if start >= source.len:
        return ""
    var end = line_end_at(source, start)
    var line = source.slice(start, end - start)
    if line.ends_with("\r"):
        line = line.slice(0, line.len - 1)
    return line


function heading_level(line: str) -> ptr_uint:
    var hashes: ptr_uint = 0
    while hashes < line.len and line.byte_at(hashes) == 35:
        hashes += 1
    if hashes < 2 or hashes > 3:
        return 0
    if hashes >= line.len or line.byte_at(hashes) != 32:
        return 0
    return hashes


## Split `4.2 Match`, `4.3a Parallel For`, or `24b Lifetime refs` into the
## section number and the human title.  The trailing dot in `1. Title` is
## punctuation, not part of the number.
function split_heading_text(value: str, number: ref[string.String], title: ref[string.String]) -> void:
    var scan: ptr_uint = 0
    if value.len > 0 and value.byte_at(0) >= 48 and value.byte_at(0) <= 57:
        while scan < value.len:
            let current = value.byte_at(scan)
            if (current >= 48 and current <= 57) or current == 46:
                scan += 1
                continue
            break
        if scan < value.len and value.byte_at(scan) >= 97 and value.byte_at(scan) <= 122:
            scan += 1
        var number_end = scan
        if number_end > 0 and value.byte_at(number_end - 1) == 46:
            if number_end == value.len or value.byte_at(number_end) == 32:
                number_end -= 1
        number.assign(value.slice(0, number_end))
    while scan < value.len and value.byte_at(scan) == 32:
        scan += 1
    title.assign(value.slice(scan, value.len - scan))


## ASCII slug for a topic title: lowercase alphanumeric runs joined by single
## hyphens.  This is the stable retrieval key printed by `--list`.
public function slugify_title(title: str) -> string.String:
    var result = string.String.create()
    var pending_separator = false
    var index: ptr_uint = 0
    while index < title.len:
        var current = title.byte_at(index)
        if current >= 65 and current <= 90:
            current += 32
        let alphanumeric = (current >= 97 and current <= 122) or (current >= 48 and current <= 57)
        if alphanumeric:
            if pending_separator and result.len() > 0:
                result.push_byte('-')
            pending_separator = false
            result.push_byte(current)
        else:
            pending_separator = true
        index += 1
    return result


## Index the manual's `##`/`###` headings.  Fenced code blocks are skipped so
## `##` documentation comments inside examples are not mistaken for headings.
public function parse_topics(source: str) -> vec.Vec[Topic]:
    var topics = vec.Vec[Topic].create()
    var in_fence = false
    var pos: ptr_uint = 0
    var line_number: ptr_uint = 0

    while pos < source.len:
        let line = line_at(source, pos)
        let trimmed = line.trim_ascii_whitespace()
        if trimmed.starts_with("```"):
            in_fence = not in_fence
        else if not in_fence:
            let level = heading_level(trimmed)
            if level > 0:
                let heading = trimmed.slice(level, trimmed.len - level).trim_ascii_whitespace()
                var number = string.String.create()
                var title = string.String.create()
                split_heading_text(heading, ref_of(number), ref_of(title))
                var slug = slugify_title(title.as_str())
                if slug.len() == 0:
                    slug.release()
                    slug = string.String.from_str("section")
                topics.push(Topic(
                    level = level,
                    number = number,
                    title = title,
                    slug = slug,
                    start_line = line_number,
                    end_line = 0,
                    start_byte = pos,
                    end_byte = source.len,
                ))
        let next = line_end_at(source, pos)
        if next < source.len:
            pos = next + 1
        else:
            pos = source.len
        line_number += 1

    var index: ptr_uint = 0
    while index < topics.len():
        let entry = topics.get(index) else:
            break
        let level = unsafe: read(entry).level
        var next_index = index + 1
        var end_byte = source.len
        var end_line = line_number
        while next_index < topics.len():
            let candidate = topics.get(next_index) else:
                break
            if unsafe: read(candidate).level <= level:
                end_byte = unsafe: read(candidate).start_byte
                end_line = unsafe: read(candidate).start_line
                break
            next_index += 1
        unsafe:
            var topic = read(entry)
            topic.end_byte = end_byte
            topic.end_line = end_line
            read(entry) = topic
        index += 1

    if topics.len() > 0:
        let first = topics.get(0) else:
            return topics
        let first_start = unsafe: read(first).start_byte
        if first_start > 0:
            let first_line = unsafe: read(first).start_line
            let _ = topics.insert(0, Topic(
                level = 2,
                number = string.String.create(),
                title = string.String.from_str("Preface"),
                slug = string.String.from_str("preface"),
                start_line = 0,
                end_line = first_line,
                start_byte = 0,
                end_byte = first_start,
            ))
    return topics


public function find_topic(topics: ref[vec.Vec[Topic]], needle: str) -> Option[ptr_uint]:
    var needle_slug = slugify_title(needle)
    defer: needle_slug.release()
    var index: ptr_uint = 0
    while index < topics.len():
        let entry = topics.get(index) else:
            break
        let topic = unsafe: read(entry)
        if equals_ignore_case(topic.slug.as_str(), needle):
            return Option[ptr_uint].some(value = index)
        if equals_ignore_case(topic.number.as_str(), needle):
            return Option[ptr_uint].some(value = index)
        if equals_ignore_case(topic.slug.as_str(), needle_slug.as_str()):
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none


## Case-insensitive line search over the manual.  Each matching line is
## attributed to the deepest topic that contains it, so a parent section and
## its subsection never report the same hit twice.
public function collect_topic_matches(
    topics: ref[vec.Vec[Topic]],
    source: str,
    query: str,
) -> vec.Vec[TopicMatch]:
    var matches = vec.Vec[TopicMatch].create()
    if query.len == 0:
        return matches

    var counts = vec.Vec[ptr_uint].create()
    defer: counts.release()
    var first_bytes = vec.Vec[ptr_uint].create()
    defer: first_bytes.release()
    var first_lines = vec.Vec[ptr_uint].create()
    defer: first_lines.release()

    var index: ptr_uint = 0
    while index < topics.len():
        counts.push(0)
        first_bytes.push(0)
        first_lines.push(0)
        index += 1

    var topic_index: ptr_uint = 0
    var pos: ptr_uint = 0
    var line_number: ptr_uint = 0
    while pos < source.len:
        var next_topic = topic_index + 1
        while next_topic < topics.len():
            let entry = topics.get(next_topic) else:
                break
            if unsafe: read(entry).start_line <= line_number:
                topic_index = next_topic
                next_topic += 1
            else:
                break

        let line = line_at(source, pos)
        if docs_app.ascii_contains_ignore_case(line, query):
            let count_ptr = counts.get(topic_index) else:
                break
            let count = unsafe: read(count_ptr)
            if count == 0:
                let byte_ptr = first_bytes.get(topic_index) else:
                    break
                let line_ptr = first_lines.get(topic_index) else:
                    break
                unsafe:
                    read(byte_ptr) = pos
                    read(line_ptr) = line_number
            unsafe:
                read(count_ptr) = count + 1

        let next = line_end_at(source, pos)
        if next < source.len:
            pos = next + 1
        else:
            pos = source.len
        line_number += 1

    index = 0
    while index < topics.len():
        let count_ptr = counts.get(index) else:
            break
        let count = unsafe: read(count_ptr)
        if count > 0:
            let byte_ptr = first_bytes.get(index) else:
                break
            let line_ptr = first_lines.get(index) else:
                break
            matches.push(TopicMatch(
                topic_index = index,
                count = count,
                line = unsafe: read(line_ptr),
                byte = unsafe: read(byte_ptr),
            ))
        index += 1
    return matches


function print_topic_search(query: str, topics: ref[vec.Vec[Topic]], source: str) -> void:
    var matches = collect_topic_matches(topics, source, query)
    defer: matches.release()
    stdio.print_format(
        c"mtc %.*s — %zu topics match \"%.*s\"\n",
        int<-cli_help.VERSION.len,
        cli_help.VERSION.data,
        matches.len(),
        int<-query.len,
        query.data,
    )
    if matches.len() == 0:
        stdio.print_line("No topics match the query.")
        return

    var index: ptr_uint = 0
    while index < matches.len():
        let entry = matches.get(index) else:
            break
        let hit = unsafe: read(entry)
        let topic_ptr = topics.get(hit.topic_index) else:
            break
        let topic = unsafe: read(topic_ptr)
        stdio.print_format(c"  %.*s", int<-topic.slug.len, topic.slug.data)
        let pad = if topic.slug.len < 42: 42 - topic.slug.len else: 2
        stdio.print_format(c"%.*s", int<-pad, SPACES.data)
        stdio.print_format(c"%zu match", hit.count)
        if hit.count != 1:
            stdio.print_format(c"es")
        stdio.print_format(c"  ")
        if topic.number.len > 0:
            stdio.print_format(c"%.*s ", int<-topic.number.len, topic.number.data)
        stdio.print_format(c"%.*s\n", int<-topic.title.len, topic.title.data)

        let line = line_at(source, hit.byte).trim_ascii_whitespace()
        let limit: ptr_uint = 120
        let shown = if line.len > limit: line.slice(0, limit) else: line
        stdio.print_format(c"      %.*s", int<-shown.len, shown.data)
        if line.len > limit:
            stdio.print_line("...")
        else:
            stdio.print_line("")
        index += 1


function print_topic_search_json(query: str, topics: ref[vec.Vec[Topic]], source: str) -> void:
    var matches = collect_topic_matches(topics, source, query)
    defer: matches.release()
    var buffer = string.String.create()
    defer: buffer.release()
    buffer.append("{\"version\":")
    append_json_string(ref_of(buffer), cli_help.VERSION)
    buffer.append(",\"query\":")
    append_json_string(ref_of(buffer), query)
    buffer.append(",\"results\":[")
    var index: ptr_uint = 0
    while index < matches.len():
        let entry = matches.get(index) else:
            break
        let hit = unsafe: read(entry)
        let topic_ptr = topics.get(hit.topic_index) else:
            break
        let topic = unsafe: read(topic_ptr)
        if index > 0:
            buffer.push_byte(',')
        buffer.append("{\"slug\":")
        append_json_string(ref_of(buffer), topic.slug.as_str())
        buffer.append(",\"number\":")
        if topic.number.len > 0:
            append_json_string(ref_of(buffer), topic.number.as_str())
        else:
            buffer.append("null")
        buffer.append(",\"title\":")
        append_json_string(ref_of(buffer), topic.title.as_str())
        buffer.append(",\"matches\":")
        buffer.append_format(f"#{hit.count}")
        buffer.append(",\"line\":")
        buffer.append_format(f"#{hit.line + 1}")
        let line = line_at(source, hit.byte).trim_ascii_whitespace()
        let limit: ptr_uint = 200
        let shown = if line.len > limit: line.slice(0, limit) else: line
        buffer.append(",\"snippet\":")
        append_json_string(ref_of(buffer), shown)
        buffer.push_byte('}')
        index += 1
    buffer.append("]}")
    stdio.print_format(c"%.*s\n", int<-buffer.as_str().len, buffer.as_str().data)


## Index the baseline's `# ===` section markers.  Marker IDs are the numbers
## before the title (`1`, `8b`, `27b`).
public function parse_examples(source: str) -> vec.Vec[ExampleSection]:
    var sections = vec.Vec[ExampleSection].create()
    var pos: ptr_uint = 0
    var line_number: ptr_uint = 0
    var has_last = false
    var last_index: ptr_uint = 0

    while pos < source.len:
        let line = line_at(source, pos)
        if line.trim_ascii_whitespace().starts_with("# ==="):
            let title_start = line_end_at(source, pos) + 1
            if title_start < source.len:
                let title_line = line_at(source, title_start)
                let title_trimmed = title_line.trim_ascii_whitespace()
                if title_trimmed.starts_with("# ") and not title_trimmed.starts_with("# ==="):
                    let close_start = line_end_at(source, title_start) + 1
                    let close_line = line_at(source, close_start)
                    if close_line.trim_ascii_whitespace().starts_with("# ==="):
                        if has_last:
                            set_example_end(ref_of(sections), last_index, pos, line_number)
                        let body = title_trimmed.slice(2, title_trimmed.len - 2).trim_ascii_whitespace()
                        var id = string.String.create()
                        var title = string.String.create()
                        split_example_title(body, ref_of(id), ref_of(title))
                        if title.len() == 0:
                            title.assign(id.as_str())
                        var slug = slugify_title(title.as_str())
                        if slug.len() == 0:
                            slug.release()
                            slug = string.String.from_str("section")
                        sections.push(ExampleSection(
                            id = id,
                            title = title,
                            slug = slug,
                            start_line = line_number,
                            end_line = 0,
                            start_byte = pos,
                            end_byte = 0,
                        ))
                        last_index = sections.len() - 1
                        has_last = true
        let next = line_end_at(source, pos)
        if next < source.len:
            pos = next + 1
        else:
            pos = source.len
        line_number += 1

    if has_last:
        set_example_end(ref_of(sections), last_index, source.len, line_number)
    return sections


function split_example_title(value: str, id: ref[string.String], title: ref[string.String]) -> void:
    var scan: ptr_uint = 0
    while scan < value.len and value.byte_at(scan) != 32:
        scan += 1
    id.assign(value.slice(0, scan))
    while scan < value.len and value.byte_at(scan) == 32:
        scan += 1
    title.assign(value.slice(scan, value.len - scan))


function set_example_end(
    sections: ref[vec.Vec[ExampleSection]],
    index: ptr_uint,
    end_byte: ptr_uint,
    end_line: ptr_uint,
) -> void:
    let entry = sections.get(index) else:
        return
    unsafe:
        var section = read(entry)
        section.end_byte = end_byte
        section.end_line = end_line
        read(entry) = section


public function find_example(sections: ref[vec.Vec[ExampleSection]], needle: str) -> Option[ptr_uint]:
    var needle_slug = slugify_title(needle)
    defer: needle_slug.release()
    var index: ptr_uint = 0
    while index < sections.len():
        let entry = sections.get(index) else:
            break
        let section = unsafe: read(entry)
        if equals_ignore_case(section.slug.as_str(), needle):
            return Option[ptr_uint].some(value = index)
        if equals_ignore_case(section.id.as_str(), needle):
            return Option[ptr_uint].some(value = index)
        if equals_ignore_case(section.slug.as_str(), needle_slug.as_str()):
            return Option[ptr_uint].some(value = index)
        index += 1
    return Option[ptr_uint].none


function examples_list(as_json: bool) -> int:
    var path = baseline_path() else:
        main.eprint_line("examples: language_baseline.mt not found (docs/examples/ or examples/)")
        return 1
    defer: path.release()

    match fs.read_text(path.as_str()):
        Result.failure:
            main.eprint_line("examples: could not read examples/language_baseline.mt")
            return 1
        Result.success as payload:
            var source = payload.value
            defer: source.release()
            var sections = parse_examples(source.as_str())
            defer: release_examples(ref_of(sections))
            if as_json:
                print_examples_json(path.as_str(), ref_of(sections))
            else:
                print_examples_list(path.as_str(), ref_of(sections))
            return 0


function examples_show(name: str) -> int:
    var path = baseline_path() else:
        main.eprint_line("examples: language_baseline.mt not found (docs/examples/ or examples/)")
        return 1
    defer: path.release()

    match fs.read_text(path.as_str()):
        Result.failure:
            main.eprint_line("examples: could not read examples/language_baseline.mt")
            return 1
        Result.success as payload:
            var source = payload.value
            defer: source.release()
            var sections = parse_examples(source.as_str())
            defer: release_examples(ref_of(sections))
            match find_example(ref_of(sections), name):
                Option.some as found:
                    let entry = sections.get(found.value) else:
                        return 1
                    let section = unsafe: read(entry)
                    let code = source.as_str().slice(section.start_byte, section.end_byte - section.start_byte)
                    stdio.print_format(c"%.*s", int<-code.len, code.data)
                    if code.len > 0 and code.byte_at(code.len - 1) != 10:
                        stdio.print_line("")
                    return 0
                Option.none:
                    var message = string.String.create()
                    defer: message.release()
                    message.append("examples: unknown section ")
                    message.append(name)
                    main.eprint_line(message.as_str())
                    main.eprint_line("Run `mtc examples list` to see the section ids and slugs.")
                    return 1


function print_topic_list(topics: ref[vec.Vec[Topic]]) -> void:
    stdio.print_format(
        c"mtc %.*s — %zu topics (docs/language-manual.md)\n",
        int<-cli_help.VERSION.len,
        cli_help.VERSION.data,
        topics.len(),
    )
    var index: ptr_uint = 0
    while index < topics.len():
        let entry = topics.get(index) else:
            break
        let topic = unsafe: read(entry)
        let indent = if topic.level == 3: "    " else: "  "
        stdio.print_format(c"%.*s%.*s", int<-indent.len, indent.data, int<-topic.slug.len, topic.slug.data)
        let pad = if topic.slug.len < 42: 42 - topic.slug.len else: 2
        stdio.print_format(c"%.*s", int<-pad, SPACES.data)
        stdio.print_format(c"%zu B  ", topic.end_byte - topic.start_byte)
        if topic.number.len > 0:
            stdio.print_format(c"%.*s ", int<-topic.number.len, topic.number.data)
        stdio.print_format(c"%.*s\n", int<-topic.title.len, topic.title.data)
        index += 1


function print_topic_json(topics: ref[vec.Vec[Topic]]) -> void:
    var buffer = string.String.create()
    defer: buffer.release()
    buffer.append("{\"version\":")
    append_json_string(ref_of(buffer), cli_help.VERSION)
    buffer.append(",\"topics\":[")
    var index: ptr_uint = 0
    while index < topics.len():
        let entry = topics.get(index) else:
            break
        let topic = unsafe: read(entry)
        if index > 0:
            buffer.push_byte(',')
        buffer.append("{\"slug\":")
        append_json_string(ref_of(buffer), topic.slug.as_str())
        buffer.append(",\"number\":")
        if topic.number.len > 0:
            append_json_string(ref_of(buffer), topic.number.as_str())
        else:
            buffer.append("null")
        buffer.append(",\"title\":")
        append_json_string(ref_of(buffer), topic.title.as_str())
        buffer.append(",\"level\":")
        buffer.append_format(f"#{topic.level}")
        buffer.append(",\"bytes\":")
        buffer.append_format(f"#{topic.end_byte - topic.start_byte}")
        buffer.append(",\"lines\":")
        buffer.append_format(f"#{topic.end_line - topic.start_line}")
        buffer.push_byte('}')
        index += 1
    buffer.append("]}")
    stdio.print_format(c"%.*s\n", int<-buffer.as_str().len, buffer.as_str().data)


function print_examples_list(path: str, sections: ref[vec.Vec[ExampleSection]]) -> void:
    stdio.print_format(
        c"mtc %.*s — %zu sections in %.*s\n",
        int<-cli_help.VERSION.len,
        cli_help.VERSION.data,
        sections.len(),
        int<-path.len,
        path.data,
    )
    var index: ptr_uint = 0
    while index < sections.len():
        let entry = sections.get(index) else:
            break
        let section = unsafe: read(entry)
        stdio.print_format(c"  %.*s", int<-section.id.len, section.id.data)
        let pad = if section.id.len < 5: 5 - section.id.len else: 1
        stdio.print_format(c"%.*s", int<-pad, SPACES.data)
        stdio.print_format(
            c"%zu lines  %zu B  %.*s\n",
            section.end_line - section.start_line,
            section.end_byte - section.start_byte,
            int<-section.title.len,
            section.title.data,
        )
        index += 1


function print_examples_json(path: str, sections: ref[vec.Vec[ExampleSection]]) -> void:
    var buffer = string.String.create()
    defer: buffer.release()
    buffer.append("{\"version\":")
    append_json_string(ref_of(buffer), cli_help.VERSION)
    buffer.append(",\"path\":")
    append_json_string(ref_of(buffer), path)
    buffer.append(",\"sections\":[")
    var index: ptr_uint = 0
    while index < sections.len():
        let entry = sections.get(index) else:
            break
        let section = unsafe: read(entry)
        if index > 0:
            buffer.push_byte(',')
        buffer.append("{\"id\":")
        append_json_string(ref_of(buffer), section.id.as_str())
        buffer.append(",\"slug\":")
        append_json_string(ref_of(buffer), section.slug.as_str())
        buffer.append(",\"title\":")
        append_json_string(ref_of(buffer), section.title.as_str())
        buffer.append(",\"line\":")
        buffer.append_format(f"#{section.start_line + 1}")
        buffer.append(",\"bytes\":")
        buffer.append_format(f"#{section.end_byte - section.start_byte}")
        buffer.push_byte('}')
        index += 1
    buffer.append("]}")
    stdio.print_format(c"%.*s\n", int<-buffer.as_str().len, buffer.as_str().data)


function append_json_string(buffer: ref[string.String], value: str) -> void:
    buffer.push_byte('"')
    var index: ptr_uint = 0
    while index < value.len:
        let current = value.byte_at(index)
        if current == 34:
            buffer.append("\\\"")
        else if current == 92:
            buffer.append("\\\\")
        else if current == 10:
            buffer.append("\\n")
        else if current == 13:
            buffer.append("\\r")
        else if current == 9:
            buffer.append("\\t")
        else:
            buffer.push_byte(current)
        index += 1
    buffer.push_byte('"')


function equals_ignore_case(left: str, right: str) -> bool:
    if left.len != right.len:
        return false
    var index: ptr_uint = 0
    while index < left.len:
        var a = left.byte_at(index)
        var b = right.byte_at(index)
        if a >= 65 and a <= 90:
            a += 32
        if b >= 65 and b <= 90:
            b += 32
        if a != b:
            return false
        index += 1
    return true
