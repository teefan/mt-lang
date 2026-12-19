## Smoke for `mtc docs`: exercise the terminal retrieval modes, then start the
## server on an ephemeral port, fetch the reference/module/source/highlight/
## search/static/404 routes, check the byte-stable responses, then SIGINT and
## require exit 0.
##
##   mtc-tools docs_smoke [--self PATH] [--verbose]

import std.async as aio
import std.http as http
import std.json as json
import std.path as path_ops
import std.process as process_mod
import std.stdio as io
import std.string as string
import std.vec as vec
import common as common_mod
import smoke_http_support as smoke_http


function run_cli(root: str, self_bin: str, arguments: span[str]) -> process_mod.CaptureResult:
    var command = vec.Vec[string.String].create()
    common_mod.push_arg(ref_of(command), self_bin)
    var index: ptr_uint = 0
    while index < arguments.len:
        common_mod.push_arg(ref_of(command), unsafe: read(arguments.data + index))
        index += 1
    let capture = common_mod.run_capture_strings(ref_of(command), root, 120, true)
    common_mod.release_arg_strings(ref_of(command))
    return capture


function require_ok(capture: ref[process_mod.CaptureResult], label: str) -> void:
    if capture.status.exit_code == 0 and capture.status.term_signal == 0:
        return
    var message = string.String.create()
    message.append(label)
    message.append(": exit ")
    var code_text = smoke_http.exit_status_text(capture.status)
    message.append(code_text.as_str())
    code_text.release()
    message.append(", stderr=")
    var inspected = smoke_http.inspect_text(capture.stderr.as_str())
    message.append(inspected.as_str())
    inspected.release()
    common_mod.die(1, message.as_str())


function require_exit_code(capture: ref[process_mod.CaptureResult], label: str, expected: int) -> void:
    if capture.status.term_signal == 0 and int<-capture.status.exit_code == expected:
        return
    var message = string.String.create()
    message.append(label)
    message.append(": exit ")
    var code_text = smoke_http.exit_status_text(capture.status)
    message.append(code_text.as_str())
    code_text.release()
    common_mod.die(1, message.as_str())


function parse_json_result(raw: str, label: str) -> Result[json.Value, string.String]:
    let parsed = json.parse(raw) else as error:
        var parse_error = error
        var message = string.String.create()
        message.append(label)
        message.append(": invalid JSON: ")
        message.append(parse_error.message.as_str())
        parse_error.release()
        return Result[json.Value, string.String].failure(error = message)
    return Result[json.Value, string.String].success(value = parsed)


function json_field_equals(object: ptr[json.Object], key: str, wanted: str) -> bool:
    match common_mod.json_string_field(object, key):
        Option.some as value:
            return value.value.equal(wanted)
        Option.none:
            return false


function array_has_object_string(array: ptr[json.Array], field: str, wanted: str) -> bool:
    var index: ptr_uint = 0
    let length = unsafe: read(array).len()
    while index < length:
        let object_ptr = common_mod.json_array_object(array, index)
        let object = object_ptr else:
            index += 1
            continue
        if json_field_equals(object, field, wanted):
            return true
        index += 1
    return false


function search_modules_match(listing_object: ptr[json.Object], symbol: str) -> bool:
    let modules = common_mod.json_array_field(listing_object, "modules") else:
        return false
    var index: ptr_uint = 0
    let length = unsafe: read(modules).len()
    while index < length:
        let module_ptr = common_mod.json_array_object(modules, index)
        let module_object = module_ptr else:
            index += 1
            continue
        let matches = common_mod.json_array_field(module_object, "matches") else:
            index += 1
            continue
        if array_has_object_string(matches, "name", symbol):
            return true
        index += 1
    return false


function response_content_type_starts(response: ref[http.Response], prefix_value: str) -> bool:
    match response.header("content-type"):
        Option.some as header_value:
            var normalized = smoke_http.normalize_content_type(header_value.value)
            defer: normalized.release()
            return normalized.as_str().starts_with(prefix_value)
        Option.none:
            return false


function exercise_cli(root: str, self_bin: str) -> void:
    var manual_path = path_ops.join(root, "docs/language-manual.md")
    defer: manual_path.release()
    var manual = common_mod.read_text_required(manual_path.as_str())
    defer: manual.release()

    var capture_all = run_cli(root, self_bin, array[str, 2]("docs", "--all").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_all))
    require_ok(ref_of(capture_all), "docs --all")
    if not capture_all.stdout.as_str().equal(manual.as_str()):
        common_mod.die(1, "docs --all: output differs from docs/language-manual.md")

    var capture_list = run_cli(root, self_bin, array[str, 2]("docs", "--list").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_list))
    require_ok(ref_of(capture_list), "docs --list")
    if not capture_list.stdout.as_str().contains_substring("Source Files And Modules"):
        common_mod.die(1, "docs --list: missing a top-level topic")
    if not capture_list.stdout.as_str().contains_substring("match"):
        common_mod.die(1, "docs --list: missing the match topic")

    var capture_version = run_cli(root, self_bin, array[str, 1]("version").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_version))
    let trimmed_version = capture_version.stdout.as_str().trim_ascii_whitespace()
    var expected_version = string.String.create()
    defer: expected_version.release()
    if trimmed_version.starts_with("mtc "):
        expected_version.append(trimmed_version.slice(4, trimmed_version.len - 4))
    else:
        expected_version.append(trimmed_version)

    var capture_list_json = run_cli(root, self_bin, array[str, 3]("docs", "--list", "--json").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_list_json))
    require_ok(ref_of(capture_list_json), "docs --list --json")
    let list_json_result = parse_json_result(capture_list_json.stdout.as_str(), "docs --list --json")
    let list_json = list_json_result else as error:
        common_mod.die(1, error.as_str())
        return
    defer: json.release_value(list_json)
    let list_object = list_json.object_value else:
        common_mod.die(1, "docs --list --json: expected an object")
        return
    if not json_field_equals(list_object, "version", expected_version.as_str()):
        common_mod.die(1, "docs --list --json: version mismatch")
    let topics_field = common_mod.json_array_field(list_object, "topics") else:
        common_mod.die(1, "docs --list --json: missing match")
        return
    if not array_has_object_string(topics_field, "slug", "match"):
        common_mod.die(1, "docs --list --json: missing match")

    var capture_print = run_cli(root, self_bin, array[str, 3]("docs", "--print", "match").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_print))
    require_ok(ref_of(capture_print), "docs --print match")
    if not capture_print.stdout.as_str().starts_with("### 4.2 Match"):
        common_mod.die(1, "docs --print match: wrong section start")
    if capture_print.stdout.as_str().contains_substring("<!DOCTYPE"):
        common_mod.die(1, "docs --print match: HTML leaked into Markdown")
    var capture_print_number = run_cli(root, self_bin, array[str, 3]("docs", "--print", "4.2").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_print_number))
    if not capture_print_number.stdout.as_str().equal(capture_print.stdout.as_str()):
        common_mod.die(1, "docs --print 4.2 differs from the slug form")

    var capture_print_unknown = run_cli(root, self_bin, array[str, 3]("docs", "--print", "no-such-topic").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_print_unknown))
    require_exit_code(ref_of(capture_print_unknown), "docs --print unknown", 1)
    if not capture_print_unknown.stderr.as_str().contains_substring("unknown topic"):
        common_mod.die(1, "docs --print unknown: missing diagnostic")

    var capture_search = run_cli(root, self_bin, array[str, 3]("docs", "--search", "atomic").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_search))
    require_ok(ref_of(capture_search), "docs --search atomic")
    if not capture_search.stdout.as_str().contains_substring("Type constructors"):
        common_mod.die(1, "docs --search atomic: missing topic")
    if not capture_search.stdout.as_str().contains_substring("atomic[T]"):
        common_mod.die(1, "docs --search atomic: missing snippet")

    var capture_search_json = run_cli(
        root, self_bin, array[str, 4]("docs", "--search", "atomic", "--json").as_span()
    )
    defer: common_mod.release_capture_result(ref_of(capture_search_json))
    require_ok(ref_of(capture_search_json), "docs --search --json")
    let search_json_result = parse_json_result(capture_search_json.stdout.as_str(), "docs --search --json")
    let search_json = search_json_result else as error:
        common_mod.die(1, error.as_str())
        return
    defer: json.release_value(search_json)
    let search_object = search_json.object_value else:
        common_mod.die(1, "docs --search --json: wrong query")
        return
    if not json_field_equals(search_object, "query", "atomic"):
        common_mod.die(1, "docs --search --json: wrong query")
    let results_field = common_mod.json_array_field(search_object, "results") else:
        common_mod.die(1, "docs --search --json: missing type-constructors")
        return
    if not array_has_object_string(results_field, "slug", "type-constructors"):
        common_mod.die(1, "docs --search --json: missing type-constructors")

    var capture_search_miss = run_cli(root, self_bin, array[str, 3]("docs", "--search", "no-such-term").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_search_miss))
    require_ok(ref_of(capture_search_miss), "docs --search no match")
    if not capture_search_miss.stdout.as_str().contains_substring("No topics match"):
        common_mod.die(1, "docs --search no match: missing diagnostic")

    var capture_doc_push = run_cli(root, self_bin, array[str, 4]("std", "doc", "vec", "push").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_doc_push))
    require_ok(ref_of(capture_doc_push), "std doc vec push")
    if not capture_doc_push.stdout.as_str().contains_substring("Vec.push"):
        common_mod.die(1, "std doc vec push: missing declaration")
    if not capture_doc_push.stdout.as_str().contains_substring("public editable function push"):
        common_mod.die(1, "std doc vec push: missing signature")
    if capture_doc_push.stdout.as_str().contains_substring("missing storage"):
        common_mod.die(1, "std doc vec push: function body leaked")

    var capture_doc_exact = run_cli(
        root, self_bin, array[str, 4]("std", "doc", "vec", "with_capacity_exact").as_span()
    )
    defer: common_mod.release_capture_result(ref_of(capture_doc_exact))
    require_ok(ref_of(capture_doc_exact), "std doc vec with_capacity_exact")
    if not capture_doc_exact.stdout.as_str().contains_substring("allocates exactly"):
        common_mod.die(1, "std doc vec with_capacity_exact: doc comment missing")

    var capture_doc_json = run_cli(root, self_bin, array[str, 4]("std", "doc", "vec", "--json").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_doc_json))
    require_ok(ref_of(capture_doc_json), "std doc vec --json")
    let doc_json_result = parse_json_result(capture_doc_json.stdout.as_str(), "std doc vec --json")
    let doc_json = doc_json_result else as error:
        common_mod.die(1, error.as_str())
        return
    defer: json.release_value(doc_json)
    let doc_object = doc_json.object_value else:
        common_mod.die(1, "std doc --json: wrong module")
        return
    if not json_field_equals(doc_object, "module", "vec"):
        common_mod.die(1, "std doc --json: wrong module")
    let declarations_field = common_mod.json_array_field(doc_object, "declarations") else:
        common_mod.die(1, "std doc --json: missing Vec.push")
        return
    if not array_has_object_string(declarations_field, "name", "Vec.push"):
        common_mod.die(1, "std doc --json: missing Vec.push")

    var capture_doc_unknown = run_cli(
        root, self_bin, array[str, 4]("std", "doc", "vec", "no-such-symbol").as_span()
    )
    defer: common_mod.release_capture_result(ref_of(capture_doc_unknown))
    require_exit_code(ref_of(capture_doc_unknown), "std doc unknown symbol", 1)
    if not capture_doc_unknown.stderr.as_str().contains_substring("not found"):
        common_mod.die(1, "std doc unknown symbol: missing diagnostic")

    var capture_std_search = run_cli(root, self_bin, array[str, 3]("std", "search", "push").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_std_search))
    require_ok(ref_of(capture_std_search), "std search push")
    if not capture_std_search.stdout.as_str().contains_substring("Vec.push"):
        common_mod.die(1, "std search push: missing Vec.push")

    var capture_std_search_json = run_cli(
        root, self_bin, array[str, 4]("std", "search", "push", "--json").as_span()
    )
    defer: common_mod.release_capture_result(ref_of(capture_std_search_json))
    require_ok(ref_of(capture_std_search_json), "std search --json")
    let std_search_result = parse_json_result(capture_std_search_json.stdout.as_str(), "std search --json")
    let std_search_json = std_search_result else as error:
        common_mod.die(1, error.as_str())
        return
    defer: json.release_value(std_search_json)
    let std_search_object = std_search_json.object_value else:
        common_mod.die(1, "std search --json: wrong query")
        return
    if not json_field_equals(std_search_object, "query", "push"):
        common_mod.die(1, "std search --json: wrong query")
    if not search_modules_match(std_search_object, "Vec.push"):
        common_mod.die(1, "std search --json: missing Vec.push")

    var capture_std_search_miss = run_cli(
        root, self_bin, array[str, 3]("std", "search", "no-such-symbol").as_span()
    )
    defer: common_mod.release_capture_result(ref_of(capture_std_search_miss))
    require_ok(ref_of(capture_std_search_miss), "std search no match")
    if not capture_std_search_miss.stdout.as_str().contains_substring("No std modules match"):
        common_mod.die(1, "std search no match: missing diagnostic")

    var capture_examples = run_cli(root, self_bin, array[str, 2]("examples", "list").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_examples))
    require_ok(ref_of(capture_examples), "examples list")
    if not capture_examples.stdout.as_str().contains_substring("Async"):
        common_mod.die(1, "examples list: missing Async")

    var capture_examples_json = run_cli(root, self_bin, array[str, 3]("examples", "list", "--json").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_examples_json))
    require_ok(ref_of(capture_examples_json), "examples list --json")
    let listing_json_result = parse_json_result(capture_examples_json.stdout.as_str(), "examples list --json")
    let listing_json = listing_json_result else as error:
        common_mod.die(1, error.as_str())
        return
    defer: json.release_value(listing_json)
    let listing_object = listing_json.object_value else:
        common_mod.die(1, "examples list --json: missing async")
        return
    let sections_field = common_mod.json_array_field(listing_object, "sections") else:
        common_mod.die(1, "examples list --json: missing async")
        return
    if not array_has_object_string(sections_field, "slug", "async"):
        common_mod.die(1, "examples list --json: missing async")

    var capture_show = run_cli(root, self_bin, array[str, 3]("examples", "show", "16").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_show))
    require_ok(ref_of(capture_show), "examples show 16")
    if not capture_show.stdout.as_str().contains_substring("async function async_child"):
        common_mod.die(1, "examples show 16: wrong section")
    var capture_show_slug = run_cli(root, self_bin, array[str, 3]("examples", "show", "async").as_span())
    defer: common_mod.release_capture_result(ref_of(capture_show_slug))
    if not capture_show_slug.stdout.as_str().equal(capture_show.stdout.as_str()):
        common_mod.die(1, "examples show async differs from the id form")

    var capture_show_unknown = run_cli(
        root, self_bin, array[str, 3]("examples", "show", "no-such-section").as_span()
    )
    defer: common_mod.release_capture_result(ref_of(capture_show_unknown))
    require_exit_code(ref_of(capture_show_unknown), "examples show unknown", 1)
    if not capture_show_unknown.stderr.as_str().contains_substring("unknown section"):
        common_mod.die(1, "examples show unknown: missing diagnostic")


function get_with_path(
    runtime: aio.Runtime,
    base: str,
    suffix: str,
    label: str,
) -> Result[http.Response, string.String]:
    var url = string.String.with_capacity(base.len + suffix.len)
    defer: url.release()
    url.append(base)
    url.append(suffix)
    return smoke_http.request_checked(runtime, url.as_str(), "GET", label)


function exercise_http(runtime: aio.Runtime, base: str, label: str) -> Option[string.String]:
    var root_response = get_with_path(runtime, base, "", label) else as error:
        return Option[string.String].some(value = error)
    defer: root_response.release()
    if root_response.status_code != 200:
        return smoke_http.failure_int(label, "/ status", root_response.status_code)
    if not response_content_type_starts(ref_of(root_response), "text/html"):
        return smoke_http.failure_header(label, "/ content-type", ref_of(root_response), "content-type")
    if not smoke_http.body_contains(ref_of(root_response), "Milk Tea"):
        return smoke_http.failure_text(label, "/ is not the reference index")

    var reference_response = get_with_path(runtime, base, "reference/", label) else as error:
        return Option[string.String].some(value = error)
    defer: reference_response.release()
    var reference_ok = reference_response.status_code == 200
    if reference_ok and not smoke_http.response_bodies_equal(ref_of(root_response), ref_of(reference_response)):
        reference_ok = false
    if not reference_ok:
        return smoke_http.failure_text(label, "/reference/ mismatch")

    var redirect_response = get_with_path(runtime, base, "reference", label) else as error:
        return Option[string.String].some(value = error)
    defer: redirect_response.release()
    if redirect_response.status_code != 302:
        return smoke_http.failure_int(label, "/reference status", redirect_response.status_code)
    var redirect_location_ok = false
    match redirect_response.header("location"):
        Option.some as location_value:
            redirect_location_ok = location_value.value.ends_with("/reference/")
        Option.none:
            pass
    if not redirect_location_ok:
        return smoke_http.failure_header(label, "/reference location", ref_of(redirect_response), "location")

    var stdlib_response = get_with_path(runtime, base, "stdlib", label) else as error:
        return Option[string.String].some(value = error)
    defer: stdlib_response.release()
    if stdlib_response.status_code != 200:
        return smoke_http.failure_int(label, "/stdlib status", stdlib_response.status_code)
    if not smoke_http.body_contains(ref_of(stdlib_response), "vec"):
        return smoke_http.failure_text(label, "/stdlib is missing vec")
    if not smoke_http.body_contains(ref_of(stdlib_response), "string"):
        return smoke_http.failure_text(label, "/stdlib is missing string")
    if not smoke_http.body_contains(ref_of(stdlib_response), "map"):
        return smoke_http.failure_text(label, "/stdlib is missing map")

    var module_response = get_with_path(runtime, base, "stdlib/vec", label) else as error:
        return Option[string.String].some(value = error)
    defer: module_response.release()
    if module_response.status_code != 200:
        return smoke_http.failure_int(label, "/stdlib/vec status", module_response.status_code)
    if not smoke_http.body_contains(ref_of(module_response), "Vec"):
        return smoke_http.failure_text(label, "/stdlib/vec is missing Vec")

    var source_response = get_with_path(runtime, base, "stdlib/vec/source/vec", label) else as error:
        return Option[string.String].some(value = error)
    defer: source_response.release()
    if source_response.status_code != 200:
        return smoke_http.failure_int(label, "source status", source_response.status_code)
    if not response_content_type_starts(ref_of(source_response), "text/plain"):
        return smoke_http.failure_header(label, "source content-type", ref_of(source_response), "content-type")
    if not smoke_http.body_contains(ref_of(source_response), "public struct Vec"):
        return smoke_http.failure_text(label, "source body mismatch")

    var highlight_response = get_with_path(runtime, base, "stdlib/vec/source/vec/hl", label) else as error:
        return Option[string.String].some(value = error)
    defer: highlight_response.release()
    if highlight_response.status_code != 200 and highlight_response.status_code != 503:
        return smoke_http.failure_int(label, "highlight status", highlight_response.status_code)
    if highlight_response.status_code == 200:
        if not response_content_type_starts(ref_of(highlight_response), "text/html"):
            return smoke_http.failure_header(
                label, "highlight content-type", ref_of(highlight_response), "content-type"
            )
        if not smoke_http.body_contains(ref_of(highlight_response), "Milk Tea Snapshot"):
            return smoke_http.failure_text(label, "highlight body mismatch")

    var search_response = get_with_path(runtime, base, "api/search?q=ve", label) else as error:
        return Option[string.String].some(value = error)
    defer: search_response.release()
    if search_response.status_code != 200:
        return smoke_http.failure_int(label, "search status", search_response.status_code)
    if not response_content_type_starts(ref_of(search_response), "application/json"):
        return smoke_http.failure_header(label, "search content-type", ref_of(search_response), "content-type")
    let search_body_text = search_response.body_as_str() else:
        return smoke_http.failure_text(label, "search body is not valid UTF-8")
    let search_json_result = parse_json_result(search_body_text, label)
    let search_json = search_json_result else as error:
        return Option[string.String].some(value = error)
    defer: json.release_value(search_json)
    let entries = search_json.array_value else:
        return smoke_http.failure_text(label, "search is missing vec")
    var vec_found = false
    var vec_kind_ok = false
    var vec_kind_present = false
    var vec_kind_text = string.String.create()
    defer: vec_kind_text.release()
    var entry_index: ptr_uint = 0
    let entry_count = unsafe: read(entries).len()
    while entry_index < entry_count:
        let entry_ptr = common_mod.json_array_object(entries, entry_index)
        let entry_object = entry_ptr else:
            entry_index += 1
            continue
        if json_field_equals(entry_object, "name", "vec"):
            vec_found = true
            match common_mod.json_string_field(entry_object, "kind"):
                Option.some as kind_value:
                    vec_kind_present = true
                    vec_kind_text.assign(kind_value.value)
                    vec_kind_ok = kind_value.value.equal("file")
                Option.none:
                    pass
            break
        entry_index += 1
    if not vec_found:
        return smoke_http.failure_text(label, "search is missing vec")
    if not vec_kind_ok:
        var message = string.String.create()
        message.append(label)
        message.append(": search vec kind ")
        if vec_kind_present:
            var inspected = smoke_http.inspect_text(vec_kind_text.as_str())
            message.append(inspected.as_str())
            inspected.release()
        else:
            message.append("nil")
        return Option[string.String].some(value = message)

    var css_response = get_with_path(runtime, base, "css/docs.css", label) else as error:
        return Option[string.String].some(value = error)
    defer: css_response.release()
    var css_ok = css_response.status_code == 200
    if css_ok and not response_content_type_starts(ref_of(css_response), "text/css"):
        css_ok = false
    if not css_ok:
        return smoke_http.failure_text(label, "css route")

    var js_response = get_with_path(runtime, base, "js/docs.js", label) else as error:
        return Option[string.String].some(value = error)
    defer: js_response.release()
    var js_ok = js_response.status_code == 200
    if js_ok and not response_content_type_starts(ref_of(js_response), "text/javascript"):
        js_ok = false
    if not js_ok:
        return smoke_http.failure_text(label, "js route")

    var missing_response = get_with_path(runtime, base, "nope", label) else as error:
        return Option[string.String].some(value = error)
    defer: missing_response.release()
    if missing_response.status_code != 404:
        return smoke_http.failure_int(label, "missing status", missing_response.status_code)
    return Option[string.String].none


function exercise(root: str, self_bin: str, label: str, verbose: bool) -> Option[string.String]:
    let command = array[str, 2](self_bin, "docs")
    var session = smoke_http.spawn_server(command.as_span(), root) else as error:
        return Option[string.String].some(value = error)
    defer: smoke_http.cleanup_session(ref_of(session))

    var base = smoke_http.await_banner(
        ref_of(session), smoke_http.BannerKind.docs, 60000.0
    ) else as error:
        return Option[string.String].some(value = error)
    defer: base.release()
    if verbose:
        var line = string.String.create()
        line.append(label)
        line.append(": ")
        line.append(base.as_str())
        io.print_line(line.as_str())
        line.release()

    var outcome = aio.with_runtime[Option[string.String]](
        proc(runtime: aio.Runtime) -> Option[string.String]: exercise_http(
            runtime, base.as_str(), label
        ),
    )
    match outcome:
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass

    var stopped = smoke_http.signal_and_wait(ref_of(session), smoke_http.SIGNAL_INT, 15000.0)
    match stopped:
        Result.failure as failure:
            return Option[string.String].some(value = failure.error)
        Result.success:
            pass

    if not session.exited or session.status.exit_code != 0 or session.status.term_signal != 0:
        var message = string.String.create()
        message.append(label)
        message.append(": exit ")
        var code_text = if session.exited: smoke_http.exit_status_text(session.status) else: string.String.from_str("nil")
        message.append(code_text.as_str())
        code_text.release()
        message.append(", stderr=")
        var inspected = smoke_http.inspect_text(session.stderr.as_str())
        message.append(inspected.as_str())
        inspected.release()
        return Option[string.String].some(value = message)

    var normalized = smoke_http.normalize_urls(session.stdout.as_str())
    defer: normalized.release()
    if not normalized.as_str().starts_with("Serving Milk Tea docs at <URL>/\nPress Ctrl+C to stop.\n"):
        var message = string.String.create()
        message.append(label)
        message.append(": unexpected stdout ")
        var inspected = smoke_http.inspect_text(normalized.as_str())
        message.append(inspected.as_str())
        inspected.release()
        return Option[string.String].some(value = message)
    return Option[string.String].none


public function run(args: span[str]) -> int:
    var self_arg: Option[str] = Option[str].none
    var verbose = false
    var index: ptr_uint = 2
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--self":
            if index >= args.len:
                common_mod.die(2, "missing value for --self")
                return 2
            self_arg = Option[str].some(value = unsafe: read(args.data + index))
            index += 1
        else if argument == "--verbose":
            verbose = true

    var root = common_mod.repo_root()
    defer: root.release()
    var self_path = smoke_http.resolve_self_path(root.as_str(), self_arg)
    defer: self_path.release()
    if not smoke_http.is_executable_file(self_path.as_str()):
        var message = common_mod.build_message(array[str, 3]("compiler not found: ", self_path.as_str(), ""))
        io.print_err_line(message.as_str())
        return 1

    exercise_cli(root.as_str(), self_path.as_str())
    var outcome = exercise(root.as_str(), self_path.as_str(), "self", verbose)
    match outcome:
        Option.some as failed:
            io.print_err_line(failed.value.as_str())
            return 1
        Option.none:
            pass
    io.print_line("docs smoke: self=ok")
    return 0
