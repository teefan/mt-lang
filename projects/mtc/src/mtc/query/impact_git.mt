## Read-only Git base checkout and working-tree diff discovery for
## `mtc impact --since REV` and `mtc verify --changed --since REV`.
##
## Base sources are extracted from `git archive` into a system-temp directory;
## the worktree and index are never modified, no old project code is executed.

import std.fmt as fmt
import std.fs as fs
import std.path as path_ops
import std.process as process_mod
import std.str as text
import std.string as string
import std.tar as tar
import std.vec as vec

import mtc.query.project as project_mod

public struct GitChangedFile:
    ## Path relative to the target package root.
    path_rel: string.String
    ## "added", "modified", "deleted".
    status: str


extending GitChangedFile:
    public editable function release() -> void:
        this.path_rel.release()

public struct BaseCheckout:
    temp_dir: string.String
    base_root: string.String
    git_root: string.String
    prefix: string.String
    revision: string.String
    resolved_commit: string.String
    changed_files: vec.Vec[GitChangedFile]


extending BaseCheckout:
    public editable function release() -> void:
        match fs.remove_tree(this.temp_dir.as_str()):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
        release_changed_files(ref_of(this.changed_files))
        this.temp_dir.release()
        this.base_root.release()
        this.git_root.release()
        this.prefix.release()
        this.revision.release()
        this.resolved_commit.release()


function release_changed_files(items: ref[vec.Vec[GitChangedFile]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


struct GitRun:
    started: bool
    ok: bool
    code: int
    stdout: string.String
    stderr: string.String
    error: string.String


extending GitRun:
    public editable function release() -> void:
        this.stdout.release()
        this.stderr.release()
        this.error.release()


function run_git(cwd: str, args: vec.Vec[str]) -> GitRun:
    var command = vec.Vec[str].create()
    defer: command.release()
    command.push("git")
    command.push("-C")
    command.push(cwd)
    var index: ptr_uint = 0
    while index < args.len():
        let item = args.get(index) else:
            break
        command.push(unsafe: read(item))
        index += 1
    match process_mod.capture_in(command.as_span(), cwd):
        Result.success as payload:
            var capture = payload.value
            return GitRun(
                started = true,
                ok = capture.status.success(),
                code = capture.status.normalized_code(),
                stdout = capture.stdout,
                stderr = capture.stderr,
                error = string.String.create(),
            )
        Result.failure as failure:
            var proc_error = failure.error
            var message = string.String.from_str(proc_error.message.as_str())
            proc_error.release()
            return GitRun(
                started = false,
                ok = false,
                code = -1,
                stdout = string.String.create(),
                stderr = string.String.create(),
                error = message,
            )


function set_env_entry(
    env_vec: ref[vec.Vec[process_mod.EnvironmentEntry]],
    name: str,
    value: str,
) -> void:
    var index: ptr_uint = 0
    while index < env_vec.len():
        let item = env_vec.get(index) else:
            break
        if unsafe: read(item).name.equal(name):
            unsafe: read(item) = process_mod.EnvironmentEntry(name = name, value = value)
            return
        index += 1
    env_vec.push(process_mod.EnvironmentEntry(name = name, value = value))


function run_git_env(
    cwd: str,
    args: vec.Vec[str],
    extra_env: span[process_mod.EnvironmentEntry],
) -> GitRun:
    if extra_env.len == 0:
        return run_git(cwd, args)
    var command = vec.Vec[str].create()
    defer: command.release()
    command.push("git")
    command.push("-C")
    command.push(cwd)
    var index: ptr_uint = 0
    while index < args.len():
        let item = args.get(index) else:
            break
        command.push(unsafe: read(item))
        index += 1
    var env_vec = process_mod.parent_environment()
    defer: env_vec.release()
    var ei: ptr_uint = 0
    while ei < extra_env.len:
        let entry = unsafe: read(extra_env.data + ei)
        set_env_entry(ref_of(env_vec), entry.name, entry.value)
        ei += 1
    match process_mod.capture_with_env(
        command.as_span(), Option[str].some(value = cwd), env_vec.as_span(),
    ):
        Result.success as payload:
            var capture = payload.value
            return GitRun(
                started = true,
                ok = capture.status.success(),
                code = capture.status.normalized_code(),
                stdout = capture.stdout,
                stderr = capture.stderr,
                error = string.String.create(),
            )
        Result.failure as failure:
            var proc_error = failure.error
            var message = string.String.from_str(proc_error.message.as_str())
            proc_error.release()
            return GitRun(
                started = false,
                ok = false,
                code = -1,
                stdout = string.String.create(),
                stderr = string.String.create(),
                error = message,
            )


function trim_line_end(value: str) -> str:
    var end = value.len
    while end > 0:
        let byte_value = value.byte_at(end - 1)
        if byte_value == 10 or byte_value == 13:
            end -= 1
        else:
            break
    return value.slice(0, end)


function validated_text(value: string.String) -> Option[str]:
    if value.len == 0:
        return Option[str].some(value = "")
    let data = value.data else:
        return Option[str].none
    let view = unsafe: span[ubyte](data = ptr[ubyte]<-data, len = value.len)
    return text.utf8_byte_span_as_str(view)


function first_stderr_line(run: ref[GitRun]) -> string.String:
    let valid = validated_text(run.stderr)
    let stderr_text = valid else:
        return string.String.from_str("git stderr contained invalid UTF-8")
    var end: ptr_uint = 0
    while end < stderr_text.len and stderr_text.byte_at(end) != 10 and stderr_text.byte_at(end) != 13:
        end += 1
    return string.String.from_str(stderr_text.slice(0, end).trim_ascii_whitespace())


function run_failure_message(step: str, run: ref[GitRun]) -> string.String:
    var message = string.String.from_str("git discovery failed: ")
    message.append(step)
    if run.started:
        message.append(" exited with code ")
        fmt.append_int(ref_of(message), run.code)
        var detail = first_stderr_line(ref_of(run))
        if detail.as_str().len > 0:
            message.append(": ")
            message.append(detail.as_str())
        detail.release()
    else:
        message.append(" could not start")
        if run.error.as_str().len > 0:
            message.append(": ")
            message.append(run.error.as_str())
    return message


function repo_relative(path: str, root: str) -> Option[string.String]:
    match path_ops.relative_path(path, root):
        Option.some as rel:
            let text = rel.value.as_str()
            if text.equal(".") or text.len == 0:
                return Option[string.String].some(value = string.String.from_str("."))
            if text.equal("..") or text.starts_with("../"):
                rel.value.release()
                return Option[string.String].none
            return Option[string.String].some(value = rel.value)
        Option.none:
            return Option[string.String].none


function raw_byte(value: string.String, index: ptr_uint) -> ubyte:
    let data = value.data else:
        fatal(c"impact_git missing captured bytes")
    return unsafe: read(data + index)


function raw_field_text(
    value: string.String,
    start: ptr_uint,
    length: ptr_uint,
) -> Option[string.String]:
    if length == 0:
        return Option[string.String].none
    let data = value.data else:
        return Option[string.String].none
    unsafe:
        let field_ptr = data + start
        let borrowed = str(data = ptr[char]<-field_ptr, len = length)
        if not borrowed.is_valid_utf8():
            return Option[string.String].none
        return Option[string.String].some(value = string.String.from_str(borrowed))


function validate_repo_path(text: str) -> bool:
    if text.len == 0 or text.byte_at(0) == 47 or text.byte_at(text.len - 1) == 47:
        return false
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= text.len:
        if index == text.len or text.byte_at(index) == 47:
            let length = index - start
            if length == 0:
                return false
            let segment = text.slice(start, length)
            if segment.equal(".") or segment.equal(".."):
                return false
            start = index + 1
        index += 1
    return true


function target_relative_path(
    git_root: str,
    target_root: str,
    repo_path: str,
) -> Option[string.String]:
    var absolute = path_ops.join(git_root, repo_path)
    defer: absolute.release()
    match path_ops.relative_path(absolute.as_str(), target_root):
        Option.some as rel:
            return Option[string.String].some(value = rel.value)
        Option.none:
            return Option[string.String].none


function malformed_output(message: str, offset: ptr_uint) -> Result[bool, string.String]:
    var text = string.String.from_str("git discovery failed: ")
    text.append(message)
    text.append(" at byte ")
    fmt.append_ptr_uint(ref_of(text), offset)
    return Result[bool, string.String].failure(error = text)


function add_changed(output: ref[vec.Vec[GitChangedFile]], rel: str, status: str) -> void:
    var index: ptr_uint = 0
    while index < output.len():
        let item = output.get(index) else:
            break
        if unsafe: read(item).path_rel.as_str().equal(rel):
            return
        index += 1
    output.push(GitChangedFile(path_rel = string.String.from_str(rel), status = status))


function parse_name_status_z(
    payload: string.String,
    git_root: str,
    target_root: str,
    output: ref[vec.Vec[GitChangedFile]],
) -> Result[bool, string.String]:
    var position: ptr_uint = 0
    while position < payload.len:
        let status_start = position
        var status_nul = position
        while status_nul < payload.len and raw_byte(payload, status_nul) != 0:
            status_nul += 1
        if status_nul == payload.len:
            return malformed_output("git diff -z status field is missing its NUL terminator", status_start)
        if status_nul - status_start != 1:
            return malformed_output("git diff -z record must contain a one-byte status", status_start)
        let status_byte = raw_byte(payload, status_start)
        var status = ""
        if status_byte == 65:
            status = "added"
        else if status_byte == 68:
            status = "deleted"
        else if status_byte == 77 or status_byte == 84 or status_byte == 85:
            status = "modified"
        else:
            return malformed_output("git diff -z record has an unknown status byte", status_start)
        position = status_nul + 1
        if position >= payload.len:
            return malformed_output("git diff -z status field is missing its path field", position)
        let path_start = position
        var path_nul = position
        while path_nul < payload.len and raw_byte(payload, path_nul) != 0:
            path_nul += 1
        if path_nul == payload.len:
            return malformed_output("git diff -z path field is missing its NUL terminator", path_start)
        if path_nul == path_start:
            return malformed_output("git diff -z record has an empty path", path_start)
        let repo_path_opt = raw_field_text(payload, path_start, path_nul - path_start)
        var repo_path = repo_path_opt else:
            return malformed_output("git diff -z path is not valid UTF-8", path_start)
        defer: repo_path.release()
        if not validate_repo_path(repo_path.as_str()):
            return malformed_output("git diff -z path is not repository-relative", path_start)
        match target_relative_path(git_root, target_root, repo_path.as_str()):
            Option.some as rel_opt:
                var rel = rel_opt.value
                defer: rel.release()
                add_changed(ref_of(output), rel.as_str(), status)
            Option.none:
                return malformed_output("git diff -z path cannot be mapped to the target package", path_start)
        position = path_nul + 1
    return Result[bool, string.String].success(value = true)


function parse_untracked_z(
    payload: string.String,
    git_root: str,
    target_root: str,
    output: ref[vec.Vec[GitChangedFile]],
) -> Result[bool, string.String]:
    var position: ptr_uint = 0
    while position < payload.len:
        let path_start = position
        var path_nul = position
        while path_nul < payload.len and raw_byte(payload, path_nul) != 0:
            path_nul += 1
        if path_nul == payload.len:
            return malformed_output("git ls-files -z path is missing its NUL terminator", path_start)
        if path_nul == path_start:
            return malformed_output("git ls-files -z record has an empty path", path_start)
        let repo_path_opt = raw_field_text(payload, path_start, path_nul - path_start)
        var repo_path = repo_path_opt else:
            return malformed_output("git ls-files -z path is not valid UTF-8", path_start)
        defer: repo_path.release()
        if not validate_repo_path(repo_path.as_str()):
            return malformed_output("git ls-files -z path is not repository-relative", path_start)
        match target_relative_path(git_root, target_root, repo_path.as_str()):
            Option.some as rel_opt:
                var rel = rel_opt.value
                defer: rel.release()
                add_changed(ref_of(output), rel.as_str(), "added")
            Option.none:
                return malformed_output("git ls-files -z path cannot be mapped to the target package", path_start)
        position = path_nul + 1
    return Result[bool, string.String].success(value = true)


function compare_changed_files(left: ptr[GitChangedFile], right: ptr[GitChangedFile]) -> int:
    return unsafe: read(left).path_rel.as_str().compare(unsafe: read(right).path_rel.as_str())


function fail_base_checkout(
    temp_dir: ref[string.String],
    changed_files: ref[vec.Vec[GitChangedFile]],
    message: string.String,
) -> Result[BaseCheckout, string.String]:
    match fs.remove_tree(temp_dir.as_str()):
        Result.success:
            pass
        Result.failure as remove_failure:
            var remove_error = remove_failure.error
            remove_error.release()
    temp_dir.release()
    release_changed_files(ref_of(changed_files))
    return Result[BaseCheckout, string.String].failure(error = message)


struct TrackedBlob:
    path_rel: string.String
    object_id: string.String


extending TrackedBlob:
    public editable function release() -> void:
        this.path_rel.release()
        this.object_id.release()


function release_tracked_blobs(items: ref[vec.Vec[TrackedBlob]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function parse_ls_tree_z(
    payload: string.String,
    blobs: ref[vec.Vec[TrackedBlob]],
) -> Result[bool, string.String]:
    var position: ptr_uint = 0
    while position < payload.len:
        let record_start = position
        var record_end = position
        while record_end < payload.len and raw_byte(payload, record_end) != 0:
            record_end += 1
        if record_end == payload.len:
            return malformed_output("git ls-tree -z record is missing its NUL terminator", record_start)
        var tab_index = record_start
        while tab_index < record_end and raw_byte(payload, tab_index) != 9:
            tab_index += 1
        if tab_index == record_end:
            return malformed_output("git ls-tree -z record is missing its path separator", record_start)
        let header_opt = raw_field_text(payload, record_start, tab_index - record_start)
        var header = header_opt else:
            return malformed_output("git ls-tree -z header is not valid UTF-8", record_start)
        defer: header.release()
        let header_text = header.as_str()
        var first_space = header_text.len
        var second_space = header_text.len
        var hi: ptr_uint = 0
        while hi < header_text.len:
            if header_text.byte_at(hi) == 32:
                if first_space == header_text.len:
                    first_space = hi
                else:
                    second_space = hi
                    break
            hi += 1
        if first_space == header_text.len or second_space == header_text.len:
            return malformed_output("git ls-tree -z header has fewer than three fields", record_start)
        let mode = header_text.slice(0, first_space)
        let kind = header_text.slice(first_space + 1, second_space - first_space - 1)
        let object_id = header_text.slice(second_space + 1, header_text.len - second_space - 1)
        if kind.equal("blob") and mode.starts_with("100") and object_id.len > 0:
            let path_opt = raw_field_text(payload, tab_index + 1, record_end - tab_index - 1)
            var path_rel = path_opt else:
                return malformed_output("git ls-tree -z path is not valid UTF-8", tab_index + 1)
            defer: path_rel.release()
            if not validate_repo_path(path_rel.as_str()):
                return malformed_output("git ls-tree -z path is not repository-relative", tab_index + 1)
            blobs.push(TrackedBlob(
                path_rel = string.String.from_str(path_rel.as_str()),
                object_id = string.String.from_str(object_id),
            ))
        position = record_end + 1
    return Result[bool, string.String].success(value = true)


function raw_field_text_allow_empty(
    value: string.String,
    start: ptr_uint,
    length: ptr_uint,
) -> Option[string.String]:
    if length == 0:
        return Option[string.String].some(value = string.String.create())
    return raw_field_text(value, start, length)


function parse_check_attr_output(
    payload: string.String,
    blobs: ref[vec.Vec[TrackedBlob]],
    chunk_start: ptr_uint,
    chunk_end: ptr_uint,
    output: ref[vec.Vec[string.String]],
) -> Result[bool, string.String]:
    let requested_count = chunk_end - chunk_start
    var seen = vec.Vec[ptr_uint].create()
    defer: seen.release()
    var requested_index: ptr_uint = 0
    var position: ptr_uint = 0
    while position < payload.len:
        let record_start = position
        var path_end = position
        while path_end < payload.len and raw_byte(payload, path_end) != 0:
            path_end += 1
        if path_end == payload.len:
            return malformed_output("git check-attr -z path field is missing its NUL terminator", record_start)
        let attr_start = path_end + 1
        var attr_end = attr_start
        while attr_end < payload.len and raw_byte(payload, attr_end) != 0:
            attr_end += 1
        if attr_end == payload.len:
            return malformed_output("git check-attr -z attribute field is missing its NUL terminator", record_start)
        let value_start = attr_end + 1
        var value_end = value_start
        while value_end < payload.len and raw_byte(payload, value_end) != 0:
            value_end += 1
        if value_end == payload.len:
            return malformed_output("git check-attr -z value field is missing its NUL terminator", record_start)
        let path_opt = raw_field_text(payload, record_start, path_end - record_start)
        var path_text = path_opt else:
            return malformed_output("git check-attr -z path is not valid UTF-8", record_start)
        defer: path_text.release()
        let attr_opt = raw_field_text(payload, attr_start, attr_end - attr_start)
        var attr_text = attr_opt else:
            return malformed_output("git check-attr -z attribute is not valid UTF-8", attr_start)
        defer: attr_text.release()
        let value_opt = raw_field_text_allow_empty(payload, value_start, value_end - value_start)
        var value_text = value_opt else:
            return malformed_output("git check-attr -z value is not valid UTF-8", value_start)
        defer: value_text.release()
        if not attr_text.as_str().equal("export-subst"):
            var message = string.String.from_str("git discovery failed: git check-attr returned unexpected attribute: ")
            message.append(attr_text.as_str())
            return Result[bool, string.String].failure(error = message)
        var found_index: Option[ptr_uint] = Option[ptr_uint].none
        var ci = chunk_start
        while ci < chunk_end:
            let blob_ptr = blobs.get(ci) else:
                break
            if unsafe: read(blob_ptr).path_rel.as_str().equal(path_text.as_str()):
                if found_index.is_some():
                    return malformed_output("git check-attr returned a duplicate path", record_start)
                found_index = Option[ptr_uint].some(value = ci)
            ci += 1
        match found_index:
            Option.some as idx_opt:
                let idx = idx_opt.value
                var already = false
                var si: ptr_uint = 0
                while si < seen.len():
                    let item = seen.get(si) else:
                        break
                    if unsafe: read(item) == idx:
                        already = true
                        break
                    si += 1
                if already:
                    return malformed_output("git check-attr returned a duplicate path", record_start)
                seen.push(idx)
            Option.none:
                var message = string.String.from_str("git discovery failed: git check-attr returned unexpected path: ")
                message.append(path_text.as_str())
                return Result[bool, string.String].failure(error = message)
        if value_text.as_str().equal("set"):
            output.push(string.String.from_str(path_text.as_str()))
        position = value_end + 1
        requested_index += 1
    if requested_index != requested_count:
        var message = string.String.from_str("git discovery failed: git check-attr output is incomplete: expected ")
        fmt.append_ptr_uint(ref_of(message), requested_count)
        message.append(" path record(s), got ")
        fmt.append_ptr_uint(ref_of(message), requested_index)
        return Result[bool, string.String].failure(error = message)
    return Result[bool, string.String].success(value = true)


function check_attr_source_unsupported(run: ref[GitRun]) -> bool:
    if run.ok:
        return false
    let valid_stderr = validated_text(run.stderr)
    let stderr_text = valid_stderr else:
        return false
    if (
        stderr_text.contains_substring("unknown option")
        or stderr_text.contains_substring("unrecognized option")
    ):
        return true
    return (
        run.code == 129
        and stderr_text.contains_substring("usage: git check-attr")
    )


function prepare_attr_temp_index(
    git_root: str,
    resolved_commit: str,
    temp_index_dir: ref[string.String],
    index_path: ref[string.String],
) -> Result[bool, string.String]:
    match fs.create_temporary_directory_in_system_temp("mtc-impact-attr-index-"):
        Result.success as payload:
            unsafe:
                read(temp_index_dir).release()
                read(temp_index_dir) = payload.value
        Result.failure:
            return Result[bool, string.String].failure(
                error = string.String.from_str("git discovery failed: cannot create temporary attribute index directory"),
            )
    var index_file = path_ops.join(temp_index_dir.as_str(), "index")
    unsafe:
        read(index_path).release()
        read(index_path) = index_file
    var args = vec.Vec[str].create()
    defer: args.release()
    args.push("read-tree")
    args.push(resolved_commit)
    var env_entries = array[process_mod.EnvironmentEntry, 1](
        process_mod.EnvironmentEntry(name = "GIT_INDEX_FILE", value = index_path.as_str()),
    )
    var run = run_git_env(git_root, args, env_entries.as_span())
    defer: run.release()
    if not run.ok:
        return Result[bool, string.String].failure(
            error = run_failure_message("git read-tree", ref_of(run)),
        )
    return Result[bool, string.String].success(value = true)


function run_check_attr_chunk(
    git_root: str,
    resolved_commit: str,
    blobs: ref[vec.Vec[TrackedBlob]],
    chunk_start: ptr_uint,
    chunk_end: ptr_uint,
    use_source: bool,
    index_path: str,
) -> GitRun:
    var args = vec.Vec[str].create()
    defer: args.release()
    args.push("check-attr")
    if use_source:
        args.push("--source")
        args.push(resolved_commit)
    else:
        args.push("--cached")
    args.push("-z")
    args.push("export-subst")
    args.push("--")
    var index = chunk_start
    while index < chunk_end:
        let item = blobs.get(index) else:
            break
        args.push(unsafe: read(item).path_rel.as_str())
        index += 1
    if use_source:
        return run_git(git_root, args)
    var env_entries = array[process_mod.EnvironmentEntry, 1](
        process_mod.EnvironmentEntry(name = "GIT_INDEX_FILE", value = index_path),
    )
    return run_git_env(git_root, args, env_entries.as_span())


function find_export_subst_paths(
    git_root: str,
    resolved_commit: str,
    blobs: ref[vec.Vec[TrackedBlob]],
    output: ref[vec.Vec[string.String]],
) -> Result[bool, string.String]:
    var use_source = true
    var temp_index_dir = string.String.create()
    defer:
        if temp_index_dir.as_str().len > 0:
            match fs.remove_tree(temp_index_dir.as_str()):
                Result.success:
                    pass
                Result.failure as remove_failure:
                    var remove_error = remove_failure.error
                    remove_error.release()
        temp_index_dir.release()
    var index_path = string.String.create()
    defer: index_path.release()
    var chunk_start: ptr_uint = 0
    while chunk_start < blobs.len():
        var chunk_end = chunk_start + 128
        if chunk_end > blobs.len():
            chunk_end = blobs.len()
        var run = run_check_attr_chunk(
            git_root, resolved_commit, blobs, chunk_start, chunk_end, use_source, index_path.as_str(),
        )
        if use_source and not run.ok and check_attr_source_unsupported(ref_of(run)):
            run.release()
            use_source = false
            match prepare_attr_temp_index(
                git_root, resolved_commit, ref_of(temp_index_dir), ref_of(index_path),
            ):
                Result.success:
                    pass
                Result.failure as prep_failure:
                    return Result[bool, string.String].failure(error = prep_failure.error)
            run = run_check_attr_chunk(
                git_root, resolved_commit, blobs, chunk_start, chunk_end, false, index_path.as_str(),
            )
        defer: run.release()
        if not run.ok:
            return Result[bool, string.String].failure(
                error = run_failure_message("git check-attr", ref_of(run)),
            )
        match parse_check_attr_output(
            run.stdout, blobs, chunk_start, chunk_end, output,
        ):
            Result.success:
                pass
            Result.failure as parse_failure:
                return Result[bool, string.String].failure(error = parse_failure.error)
        chunk_start = chunk_end
    return Result[bool, string.String].success(value = true)


function restore_base_blob(
    git_root: str,
    temp_root: str,
    blob: TrackedBlob,
) -> Result[bool, string.String]:
    var args = vec.Vec[str].create()
    defer: args.release()
    args.push("cat-file")
    args.push("blob")
    args.push(blob.object_id.as_str())
    var run = run_git(git_root, args)
    defer: run.release()
    if not run.ok:
        return Result[bool, string.String].failure(error = run_failure_message("git cat-file", ref_of(run)))
    var destination = path_ops.join(temp_root, blob.path_rel.as_str())
    defer: destination.release()
    let parent = path_ops.dirname(destination.as_str())
    if parent.len > 0 and not fs.is_directory(parent):
        match fs.create_directories(parent):
            Result.failure as create_failure:
                var create_error = create_failure.error
                var message = string.String.from_str("git discovery failed: cannot restore base path ")
                message.append(blob.path_rel.as_str())
                message.append(": ")
                message.append(create_error.message.as_str())
                create_error.message.release()
                return Result[bool, string.String].failure(error = message)
            Result.success:
                pass
    var bytes: span[ubyte]
    let data = run.stdout.data
    if data != null and run.stdout.len > 0:
        bytes = unsafe: span[ubyte](data = ptr[ubyte]<-data, len = run.stdout.len)
    else:
        bytes = span[ubyte]()
    match fs.write_bytes(destination.as_str(), bytes):
        Result.success:
            return Result[bool, string.String].success(value = true)
        Result.failure as write_failure:
            var write_error = write_failure.error
            var message = string.String.from_str("git discovery failed: cannot restore base path ")
            message.append(blob.path_rel.as_str())
            message.append(": ")
            message.append(write_error.message.as_str())
            write_error.message.release()
            return Result[bool, string.String].failure(error = message)


function restore_archive_exclusions(
    git_root: str,
    temp_root: str,
    resolved_commit: str,
) -> Result[bool, string.String]:
    var blobs = vec.Vec[TrackedBlob].create()
    defer: release_tracked_blobs(ref_of(blobs))
    var tree_args = vec.Vec[str].create()
    defer: tree_args.release()
    tree_args.push("ls-tree")
    tree_args.push("-r")
    tree_args.push("-z")
    tree_args.push("--full-tree")
    tree_args.push(resolved_commit)
    var tree_run = run_git(git_root, tree_args)
    defer: tree_run.release()
    if not tree_run.ok:
        return Result[bool, string.String].failure(
            error = run_failure_message("git ls-tree", ref_of(tree_run)),
        )
    match parse_ls_tree_z(tree_run.stdout, ref_of(blobs)):
        Result.success:
            pass
        Result.failure as parse_failure:
            return Result[bool, string.String].failure(error = parse_failure.error)
    var subst_paths = vec.Vec[string.String].create()
    defer: release_owned_string_list(ref_of(subst_paths))
    match find_export_subst_paths(git_root, resolved_commit, ref_of(blobs), ref_of(subst_paths)):
        Result.success:
            pass
        Result.failure as attr_failure:
            return Result[bool, string.String].failure(error = attr_failure.error)
    var index: ptr_uint = 0
    while index < blobs.len():
        let blob_ptr = blobs.get(index) else:
            break
        let blob = unsafe: read(blob_ptr)
        var destination = path_ops.join(temp_root, blob.path_rel.as_str())
        defer: destination.release()
        let missing = not fs.is_file(destination.as_str())
        let substituted = tracked_string_exists(ref_of(subst_paths), blob.path_rel.as_str())
        if missing or substituted:
            match restore_base_blob(git_root, temp_root, blob):
                Result.success:
                    pass
                Result.failure as restore_failure:
                    return Result[bool, string.String].failure(error = restore_failure.error)
        index += 1
    return Result[bool, string.String].success(value = true)


function release_owned_string_list(items: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function tracked_string_exists(items: ref[vec.Vec[string.String]], value: str) -> bool:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        if unsafe: read(item).as_str().equal(value):
            return true
        index += 1
    return false


## Prepare the base revision for `target` and collect its changed paths.
public function prepare_base_checkout(
    target: ref[project_mod.Target],
    revision: str,
) -> Result[BaseCheckout, string.String]:
    var root_args = vec.Vec[str].create()
    defer: root_args.release()
    root_args.push("rev-parse")
    root_args.push("--show-toplevel")
    var root_run = run_git(target.package_root.as_str(), root_args)
    defer: root_run.release()
    if not root_run.started:
        var message = string.String.from_str("git is unavailable: ")
        message.append(root_run.error.as_str())
        return Result[BaseCheckout, string.String].failure(error = message)
    if not root_run.ok:
        var message = string.String.from_str("not inside a Git repository")
        var detail = first_stderr_line(ref_of(root_run))
        if detail.as_str().len > 0:
            message.append(": ")
            message.append(detail.as_str())
        detail.release()
        return Result[BaseCheckout, string.String].failure(error = message)
    let root_valid = validated_text(root_run.stdout)
    let root_text = root_valid else:
        return Result[BaseCheckout, string.String].failure(
            error = string.String.from_str("git discovery failed: repository root is not valid UTF-8"),
        )
    var git_root = string.String.from_str(trim_line_end(root_text))
    defer: git_root.release()
    if git_root.len() == 0:
        return Result[BaseCheckout, string.String].failure(
            error = string.String.from_str("not inside a Git repository"),
        )

    var verify_args = vec.Vec[str].create()
    defer: verify_args.release()
    verify_args.push("rev-parse")
    verify_args.push("--verify")
    var rev_spec = string.String.create()
    defer: rev_spec.release()
    rev_spec.append(revision)
    rev_spec.append("^{commit}")
    verify_args.push(rev_spec.as_str())
    var verify_run = run_git(target.package_root.as_str(), verify_args)
    defer: verify_run.release()
    if not verify_run.started:
        var message = string.String.from_str("git is unavailable: ")
        message.append(verify_run.error.as_str())
        return Result[BaseCheckout, string.String].failure(error = message)
    if not verify_run.ok:
        var message = string.String.from_str("invalid base revision: ")
        message.append(revision)
        return Result[BaseCheckout, string.String].failure(error = message)
    let commit_valid = validated_text(verify_run.stdout)
    let commit_text = commit_valid else:
        return Result[BaseCheckout, string.String].failure(
            error = string.String.from_str("git discovery failed: resolved commit is not valid UTF-8"),
        )
    let resolved_commit_text = trim_line_end(commit_text)
    if resolved_commit_text.len == 0:
        var message = string.String.from_str("invalid base revision: ")
        message.append(revision)
        return Result[BaseCheckout, string.String].failure(error = message)
    var resolved_commit = string.String.from_str(resolved_commit_text)
    defer: resolved_commit.release()

    let prefix_opt = repo_relative(target.package_root.as_str(), git_root.as_str())
    var prefix = prefix_opt else:
        return Result[BaseCheckout, string.String].failure(
            error = string.String.from_str("package root is outside the Git work tree"),
        )
    defer: prefix.release()

    var temp_dir: string.String
    match fs.create_temporary_directory_in_system_temp("mtc-impact-base-"):
        Result.success as payload:
            temp_dir = payload.value
        Result.failure as failure:
            var create_error = failure.error
            create_error.release()
            return Result[BaseCheckout, string.String].failure(
                error = string.String.from_str("cannot create a temporary base directory"),
            )
    var changed_files = vec.Vec[GitChangedFile].create()

    var tar_path: string.String
    match fs.create_temporary_file_in_system_temp("mtc-impact-archive-", ".tar"):
        Result.success as payload:
            tar_path = payload.value
        Result.failure as create_failure:
            var create_error = create_failure.error
            create_error.release()
            return fail_base_checkout(
                ref_of(temp_dir), ref_of(changed_files),
                string.String.from_str("cannot create a temporary base archive file"),
            )
    defer:
        match fs.remove(tar_path.as_str()):
            Result.success:
                pass
            Result.failure as remove_failure:
                var remove_error = remove_failure.error
                remove_error.release()
        tar_path.release()

    var archive_args = vec.Vec[str].create()
    defer: archive_args.release()
    archive_args.push("archive")
    archive_args.push("--format=tar")
    archive_args.push("-o")
    archive_args.push(tar_path.as_str())
    archive_args.push(resolved_commit.as_str())
    var archive_run = run_git(git_root.as_str(), archive_args)
    defer: archive_run.release()
    if not archive_run.ok:
        return fail_base_checkout(
            ref_of(temp_dir), ref_of(changed_files),
            run_failure_message("git archive", ref_of(archive_run)),
        )

    match fs.read_bytes(tar_path.as_str()):
        Result.success as payload:
            var archive_bytes = payload.value
            defer: archive_bytes.release()
            match tar.extract(archive_bytes.as_span(), temp_dir.as_str()):
                Result.success:
                    pass
                Result.failure as extract_failure:
                    var extract_error = extract_failure.error
                    var message = string.String.from_str("git discovery failed: cannot extract base archive: ")
                    message.append(extract_error.message.as_str())
                    extract_error.release()
                    return fail_base_checkout(ref_of(temp_dir), ref_of(changed_files), message)
        Result.failure as read_failure:
            var read_error = read_failure.error
            var message = string.String.from_str("git discovery failed: cannot read base archive: ")
            message.append(read_error.message.as_str())
            read_error.release()
            return fail_base_checkout(ref_of(temp_dir), ref_of(changed_files), message)

    match restore_archive_exclusions(
        git_root.as_str(), temp_dir.as_str(), resolved_commit.as_str(),
    ):
        Result.success:
            pass
        Result.failure as restore_failure:
            return fail_base_checkout(
                ref_of(temp_dir), ref_of(changed_files), restore_failure.error,
            )

    var base_root = if prefix.as_str().equal("."):
        string.String.from_str(temp_dir.as_str())
    else:
        path_ops.join(temp_dir.as_str(), prefix.as_str())
    defer: base_root.release()
    if target.has_package:
        var base_manifest = path_ops.join(base_root.as_str(), "package.toml")
        if not fs.is_file(base_manifest.as_str()):
            base_manifest.release()
            var message = string.String.from_str("git archive failed for revision ")
            message.append(revision)
            return fail_base_checkout(ref_of(temp_dir), ref_of(changed_files), message)
        base_manifest.release()

    var diff_args = vec.Vec[str].create()
    defer: diff_args.release()
    diff_args.push("diff")
    diff_args.push("--name-status")
    diff_args.push("--no-renames")
    diff_args.push("-z")
    diff_args.push(resolved_commit.as_str())
    var diff_run = run_git(git_root.as_str(), diff_args)
    defer: diff_run.release()
    if not diff_run.ok:
        return fail_base_checkout(
            ref_of(temp_dir), ref_of(changed_files),
            run_failure_message("git diff", ref_of(diff_run)),
        )
    match parse_name_status_z(
        diff_run.stdout, git_root.as_str(), target.path_root.as_str(), ref_of(changed_files),
    ):
        Result.success:
            pass
        Result.failure as parse_failure:
            return fail_base_checkout(ref_of(temp_dir), ref_of(changed_files), parse_failure.error)

    var untracked_args = vec.Vec[str].create()
    defer: untracked_args.release()
    untracked_args.push("ls-files")
    untracked_args.push("--others")
    untracked_args.push("--exclude-standard")
    untracked_args.push("-z")
    var untracked_run = run_git(git_root.as_str(), untracked_args)
    defer: untracked_run.release()
    if not untracked_run.ok:
        return fail_base_checkout(
            ref_of(temp_dir), ref_of(changed_files),
            run_failure_message("git ls-files", ref_of(untracked_run)),
        )
    match parse_untracked_z(
        untracked_run.stdout, git_root.as_str(), target.path_root.as_str(), ref_of(changed_files),
    ):
        Result.success:
            pass
        Result.failure as parse_failure:
            return fail_base_checkout(ref_of(temp_dir), ref_of(changed_files), parse_failure.error)

    changed_files.sort_by(compare_changed_files)
    let result = Result[BaseCheckout, string.String].success(value = BaseCheckout(
        temp_dir = string.String.from_str(temp_dir.as_str()),
        base_root = string.String.from_str(base_root.as_str()),
        git_root = string.String.from_str(git_root.as_str()),
        prefix = string.String.from_str(prefix.as_str()),
        revision = string.String.from_str(revision),
        resolved_commit = string.String.from_str(resolved_commit.as_str()),
        changed_files = changed_files,
    ))
    temp_dir.release()
    return result
