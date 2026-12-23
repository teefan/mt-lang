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

    var index_dir: string.String
    match fs.create_temporary_directory_in_system_temp("mtc-impact-index-"):
        Result.success as payload:
            index_dir = payload.value
        Result.failure:
            return fail_base_checkout(
                ref_of(temp_dir), ref_of(changed_files),
                string.String.from_str("cannot create a temporary base index directory"),
            )
    defer:
        match fs.remove_tree(index_dir.as_str()):
            Result.success:
                pass
            Result.failure as remove_failure:
                var remove_error = remove_failure.error
                remove_error.release()
        index_dir.release()
    var index_path = path_ops.join(index_dir.as_str(), "index")
    defer: index_path.release()

    var read_tree_args = vec.Vec[str].create()
    defer: read_tree_args.release()
    read_tree_args.push("read-tree")
    read_tree_args.push(resolved_commit.as_str())
    var read_tree_env = array[process_mod.EnvironmentEntry, 1](
        process_mod.EnvironmentEntry(name = "GIT_INDEX_FILE", value = index_path.as_str()),
    )
    var read_tree_run = run_git_env(git_root.as_str(), read_tree_args, read_tree_env.as_span())
    defer: read_tree_run.release()
    if not read_tree_run.ok:
        return fail_base_checkout(
            ref_of(temp_dir), ref_of(changed_files),
            run_failure_message("git read-tree", ref_of(read_tree_run)),
        )

    var prefix_arg = string.String.from_str(temp_dir.as_str())
    defer: prefix_arg.release()
    prefix_arg.push_byte(47)
    var checkout_args = vec.Vec[str].create()
    defer: checkout_args.release()
    checkout_args.push("checkout-index")
    checkout_args.push("-a")
    checkout_args.push("-f")
    checkout_args.push("--prefix")
    checkout_args.push(prefix_arg.as_str())
    var checkout_env = array[process_mod.EnvironmentEntry, 2](
        process_mod.EnvironmentEntry(name = "GIT_INDEX_FILE", value = index_path.as_str()),
        process_mod.EnvironmentEntry(name = "GIT_WORK_TREE", value = temp_dir.as_str()),
    )
    var checkout_run = run_git_env(git_root.as_str(), checkout_args, checkout_env.as_span())
    defer: checkout_run.release()
    if not checkout_run.ok:
        return fail_base_checkout(
            ref_of(temp_dir), ref_of(changed_files),
            run_failure_message("git checkout-index", ref_of(checkout_run)),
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
            var message = string.String.from_str("base checkout failed for revision ")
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
