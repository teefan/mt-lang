## End-to-end smoke for `mtc run --platform wasm`: create a package fixture,
## start the compiler's preview server, fetch the entry and its emcc sidecars,
## check the static-file/MIME/error surface, then SIGTERM and require exit 0.
##
##   mtc-tools wasm_smoke [--self PATH] [--keep] [--verbose]
##
## Skips (exit 0) when emcc is unavailable.

import std.async as aio
import std.env as env_mod
import std.fs as fs
import std.http as http
import std.path as path_ops
import std.stdio as io
import std.string as string
import common as common_mod
import smoke_http_support as smoke_http


function emcc_available() -> bool:
    let path_value = env_mod.get("PATH") else:
        return false
    let path_text = path_value
    if path_text.len == 0:
        return false
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= path_text.len:
        let at_end = index == path_text.len
        let separator = not at_end and path_text.byte_at(index) == 58
        if at_end or separator:
            if index > start:
                let dir = path_text.slice(start, index - start)
                var candidate = path_ops.join(dir, "emcc")
                let found = smoke_http.is_executable_file(candidate.as_str())
                candidate.release()
                if found:
                    return true
            else if index > 0 and not at_end:
                if smoke_http.is_executable_file("/emcc"):
                    return true
            if at_end:
                break
            start = index + 1
        index += 1
    return false


function ensure_directory(path: str) -> Option[string.String]:
    match fs.create_directories(path):
        Result.success:
            return Option[string.String].none
        Result.failure as failure:
            var error = failure.error
            var message = string.String.create()
            message.append("cannot create directory ")
            message.append(path)
            message.append(": ")
            message.append(error.message.as_str())
            error.release()
            return Option[string.String].some(value = message)


function write_file_checked(path: str, content: str) -> Option[string.String]:
    match fs.write_text(path, content):
        Result.success:
            return Option[string.String].none
        Result.failure as failure:
            var error = failure.error
            var message = string.String.create()
            message.append("cannot write ")
            message.append(path)
            message.append(": ")
            message.append(error.message.as_str())
            error.release()
            return Option[string.String].some(value = message)


function write_fixture(dir: str, name: str) -> Option[string.String]:
    var src_dir = path_ops.join(dir, "src")
    defer: src_dir.release()
    var assets_dir = path_ops.join(dir, "assets")
    defer: assets_dir.release()
    var package_path = path_ops.join(dir, "package.toml")
    defer: package_path.release()
    var main_path = path_ops.join(src_dir.as_str(), "main.mt")
    defer: main_path.release()
    var hello_path = path_ops.join(assets_dir.as_str(), "hello.txt")
    defer: hello_path.release()

    let src_failure = ensure_directory(src_dir.as_str())
    match src_failure:
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    let assets_failure = ensure_directory(assets_dir.as_str())
    match assets_failure:
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass

    var package_text = string.String.create()
    defer: package_text.release()
    package_text.append("[package]\nname = \"")
    package_text.append(name)
    package_text.append("\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\n")
    package_text.append("entry = \"src/main.mt\"\nassets = [\"assets\"]\n")
    let package_failure = write_file_checked(package_path.as_str(), package_text.as_str())
    match package_failure:
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass

    let main_text = (
        "import std.stdio as stdio\n\n"
        + "function main() -> int:\n"
        + "    stdio.print_line(\"5\")\n"
        + "    return 0\n"
    )
    let main_failure = write_file_checked(main_path.as_str(), main_text)
    match main_failure:
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass

    let hello_failure = write_file_checked(hello_path.as_str(), "hello\n")
    match hello_failure:
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    return Option[string.String].none


function url_replace_suffix(value: str, suffix: str, replacement: str) -> string.String:
    if value.ends_with(suffix):
        var result = string.String.from_str(value.slice(0, value.len - suffix.len))
        result.append(replacement)
        return result
    return string.String.from_str(value)


function url_replace_last_segment(value: str, segment: str) -> string.String:
    var slash_index = value.len
    var index = value.len
    while index > 0:
        let position = index - 1
        if value.byte_at(position) == 47:
            slash_index = position
            break
        index -= 1
    if slash_index < value.len and slash_index + 1 < value.len:
        var result = string.String.from_str(value.slice(0, slash_index + 1))
        result.append(segment)
        return result
    return string.String.from_str(value)


function exercise_http(runtime: aio.Runtime, url: str, label: str) -> Option[string.String]:
    var entry_response = smoke_http.request_checked(runtime, url, "GET", label) else as error:
        return Option[string.String].some(value = error)
    defer: entry_response.release()
    if entry_response.status_code != 200:
        return smoke_http.failure_int(label, "entry status", entry_response.status_code)
    if not smoke_http.response_header_equals(
        ref_of(entry_response), "content-type", "text/html; charset=utf-8"
    ):
        return smoke_http.failure_header(
            label, "entry content-type", ref_of(entry_response), "content-type"
        )
    if not smoke_http.body_contains(ref_of(entry_response), "id=\"canvas\""):
        return smoke_http.failure_text(label, "entry is missing the canvas")
    if not smoke_http.body_contains(ref_of(entry_response), "id=\"output\""):
        return smoke_http.failure_text(label, "entry is missing the output pane")
    if not smoke_http.body_contains(ref_of(entry_response), "var Module"):
        return smoke_http.failure_text(label, "entry is missing the bootstrap")
    if not smoke_http.response_header_equals(
        ref_of(entry_response), "cross-origin-opener-policy", "same-origin"
    ):
        return smoke_http.failure_text(label, "missing COOP")
    if not smoke_http.response_header_equals(
        ref_of(entry_response), "cross-origin-embedder-policy", "require-corp"
    ):
        return smoke_http.failure_text(label, "missing COEP")
    if not smoke_http.response_header_equals(ref_of(entry_response), "cache-control", "no-cache"):
        return smoke_http.failure_text(label, "missing no-cache")

    var head_response = smoke_http.raw_head(runtime, url) else as error:
        var owned_error = error
        var message = string.String.create()
        message.append(label)
        message.append(": HEAD request failed: ")
        message.append(owned_error.as_str())
        owned_error.release()
        return Option[string.String].some(value = message)
    defer: head_response.release()
    if head_response.status_code != 200:
        return smoke_http.failure_int(label, "HEAD status", head_response.status_code)
    if head_response.body_len != 0:
        return smoke_http.failure_text(label, "HEAD returned a body")
    var head_length_ok = false
    match entry_response.header("content-length"):
        Option.some as get_length:
            if (
                head_response.has_content_length
                and head_response.content_length.as_str().equal(get_length.value)
            ):
                head_length_ok = true
        Option.none:
            if not head_response.has_content_length:
                head_length_ok = true
    if not head_length_ok:
        return smoke_http.failure_text(label, "HEAD length mismatch")

    var js_url = url_replace_suffix(url, ".html", ".js")
    defer: js_url.release()
    var js_response = smoke_http.request_checked(runtime, js_url.as_str(), "GET", label) else as error:
        return Option[string.String].some(value = error)
    defer: js_response.release()
    if js_response.status_code != 200:
        return smoke_http.failure_int(label, "js status", js_response.status_code)
    if not smoke_http.response_header_equals(
        ref_of(js_response), "content-type", "text/javascript; charset=utf-8"
    ):
        return smoke_http.failure_header(label, "js content-type", ref_of(js_response), "content-type")
    if smoke_http.response_body_len(ref_of(js_response)) == 0:
        return smoke_http.failure_text(label, "empty js")

    var wasm_url = url_replace_suffix(url, ".html", ".wasm")
    defer: wasm_url.release()
    var wasm_response = smoke_http.request_checked(
        runtime, wasm_url.as_str(), "GET", label
    ) else as error:
        return Option[string.String].some(value = error)
    defer: wasm_response.release()
    if wasm_response.status_code != 200:
        return smoke_http.failure_int(label, "wasm status", wasm_response.status_code)
    if not smoke_http.response_header_equals(
        ref_of(wasm_response), "content-type", "application/wasm"
    ):
        return smoke_http.failure_header(
            label, "wasm content-type", ref_of(wasm_response), "content-type"
        )
    if smoke_http.response_body_len(ref_of(wasm_response)) == 0:
        return smoke_http.failure_text(label, "empty wasm")

    var missing_url = url_replace_last_segment(url, "/nope.js")
    defer: missing_url.release()
    var missing_response = smoke_http.request_checked(
        runtime, missing_url.as_str(), "GET", label
    ) else as error:
        return Option[string.String].some(value = error)
    defer: missing_response.release()
    if missing_response.status_code != 404:
        return smoke_http.failure_int(label, "missing status", missing_response.status_code)
    if not smoke_http.response_header_equals(
        ref_of(missing_response), "content-type", "text/plain; charset=utf-8"
    ):
        return smoke_http.failure_header(
            label, "missing content-type", ref_of(missing_response), "content-type"
        )

    var post_response = smoke_http.request_checked(runtime, url, "POST", label) else as error:
        return Option[string.String].some(value = error)
    defer: post_response.release()
    if post_response.status_code != 405:
        return smoke_http.failure_int(label, "POST status", post_response.status_code)
    return Option[string.String].none


function exercise(
    root: str,
    self_bin: str,
    fixture_dir: str,
    label: str,
    verbose: bool,
) -> Option[string.String]:
    let command = array[str, 8](
        self_bin, "run", ".", "-I", root, "--platform", "wasm", "--no-cache"
    )
    var session = smoke_http.spawn_server(command.as_span(), fixture_dir) else as error:
        return Option[string.String].some(value = error)
    defer: smoke_http.cleanup_session(ref_of(session))

    var url = smoke_http.await_banner(
        ref_of(session), smoke_http.BannerKind.wasm, 90000.0
    ) else as error:
        return Option[string.String].some(value = error)
    defer: url.release()
    if verbose:
        var line = string.String.create()
        line.append(label)
        line.append(": ")
        line.append(url.as_str())
        io.print_line(line.as_str())
        line.release()

    var outcome = aio.with_runtime[Option[string.String]](
        proc(runtime: aio.Runtime) -> Option[string.String]: exercise_http(
            runtime, url.as_str(), label
        ),
    )
    match outcome:
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass

    var stopped = smoke_http.signal_and_wait(ref_of(session), smoke_http.SIGNAL_TERM, 15000.0)
    match stopped:
        Result.failure as failure:
            return Option[string.String].some(value = failure.error)
        Result.success:
            pass

    if not session.exited or session.status.exit_code != 0 or session.status.term_signal != 0:
        var message = string.String.create()
        message.append(label)
        message.append(": server exit ")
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
    let page_path = smoke_http.url_path(url.as_str())
    let base_name = path_ops.basename(page_path)
    var expected = string.String.create()
    defer: expected.release()
    expected.append("serving <URL>/")
    expected.append(base_name)
    expected.append(" (press Ctrl-C to stop)\n")
    if not normalized.as_str().equal(expected.as_str()):
        var message = string.String.create()
        message.append(label)
        message.append(": unexpected stdout ")
        var inspected = smoke_http.inspect_text(normalized.as_str())
        message.append(inspected.as_str())
        inspected.release()
        return Option[string.String].some(value = message)
    if not session.stderr.is_empty():
        var message = string.String.create()
        message.append(label)
        message.append(": unexpected stderr ")
        var inspected = smoke_http.inspect_text(session.stderr.as_str())
        message.append(inspected.as_str())
        inspected.release()
        return Option[string.String].some(value = message)
    if verbose:
        var line = string.String.create()
        line.append(label)
        line.append(": ok")
        io.print_line(line.as_str())
        line.release()
    return Option[string.String].none


function finish_temp_dir(temp_dir: str, keep: bool) -> void:
    if keep:
        var line = string.String.create()
        line.append("kept fixture: ")
        line.append(temp_dir)
        io.print_line(line.as_str())
        line.release()
        return
    match fs.remove_tree(temp_dir):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


function exercise_fixture(
    root: str,
    self_bin: str,
    temp_root: str,
    verbose: bool,
) -> Option[string.String]:
    var self_dir = path_ops.join(temp_root, "self")
    defer: self_dir.release()
    let fixture_failure = write_fixture(self_dir.as_str(), "smokeself")
    match fixture_failure:
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    return exercise(root, self_bin, self_dir.as_str(), "self", verbose)


public function run(args: span[str]) -> int:
    var self_arg: Option[str] = Option[str].none
    var keep = false
    var verbose = false
    var missing_self_value = false
    var index: ptr_uint = 2
    while index < args.len:
        let argument = unsafe: read(args.data + index)
        index += 1
        if argument == "--self":
            if index >= args.len:
                missing_self_value = true
            else:
                self_arg = Option[str].some(value = unsafe: read(args.data + index))
                index += 1
        else if argument == "--keep":
            keep = true
        else if argument == "--verbose":
            verbose = true

    if not emcc_available():
        io.print_line("wasm smoke: skipped (emcc not found)")
        return 0
    if missing_self_value:
        common_mod.die(2, "missing value for --self")
        return 2

    var root = common_mod.repo_root()
    defer: root.release()
    var self_path = smoke_http.resolve_self_path(root.as_str(), self_arg)
    defer: self_path.release()
    if not smoke_http.is_executable_file(self_path.as_str()):
        var message = common_mod.build_message(
            array[str, 3]("self compiler not found: ", self_path.as_str(), "")
        )
        io.print_err_line(message.as_str())
        return 1

    var temp_dir = string.String.create()
    defer: temp_dir.release()
    match fs.create_temporary_directory_in_system_temp("wasm-smoke"):
        Result.success as payload:
            temp_dir = payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
            io.print_err_line("wasm smoke: cannot create temporary directory")
            return 1

    let outcome = exercise_fixture(root.as_str(), self_path.as_str(), temp_dir.as_str(), verbose)
    match outcome:
        Option.some as failed:
            finish_temp_dir(temp_dir.as_str(), keep)
            io.print_err_line(failed.value.as_str())
            return 1
        Option.none:
            pass
    io.print_line("wasm smoke: self=ok")
    finish_temp_dir(temp_dir.as_str(), keep)
    return 0
