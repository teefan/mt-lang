## Read-only Git base checkout and working-tree diff discovery for
## `mtc impact --since REV` and `mtc verify --changed --since REV`.
##
## Base sources are extracted from `git archive` into a system-temp directory;
## the worktree and index are never modified, no old project code is executed.

import std.fs as fs
import std.path as path_ops
import std.process as process_mod
import std.string as string
import std.tar as tar
import std.vec as vec

import std.bytes as bytes_mod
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
        var index: ptr_uint = 0
        while index < this.changed_files.len():
            let item = this.changed_files.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.changed_files.release()
        this.temp_dir.release()
        this.base_root.release()
        this.git_root.release()
        this.prefix.release()
        this.revision.release()
        this.resolved_commit.release()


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


function trim_line_end(value: str) -> str:
    var end = value.len
    while end > 0:
        let byte_value = value.byte_at(end - 1)
        if byte_value == 10 or byte_value == 13 or byte_value == 32 or byte_value == 9:
            end -= 1
        else:
            break
    return value.slice(0, end)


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


function strip_package_prefix(repo_path: str, prefix: str) -> Option[string.String]:
    if prefix.equal("."):
        return Option[string.String].some(value = string.String.from_str(repo_path))
    let prefix_len = prefix.len
    if repo_path.len <= prefix_len + 1:
        return Option[string.String].none
    if repo_path.byte_at(prefix_len) != 47:
        return Option[string.String].none
    if not repo_path.slice(0, prefix_len).equal(prefix):
        return Option[string.String].none
    return Option[string.String].some(
        value = string.String.from_str(repo_path.slice(prefix_len + 1, repo_path.len - prefix_len - 1)),
    )


function add_changed(output: ref[vec.Vec[GitChangedFile]], rel: str, status: str) -> void:
    var index: ptr_uint = 0
    while index < output.len():
        let item = output.get(index) else:
            break
        if unsafe: read(item).path_rel.as_str().equal(rel):
            return
        index += 1
    output.push(GitChangedFile(path_rel = string.String.from_str(rel), status = status))


function parse_name_status_lines(
    text: str,
    prefix: str,
    output: ref[vec.Vec[GitChangedFile]],
) -> void:
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= text.len:
        if index == text.len or text.byte_at(index) == 10:
            if index > start:
                let line = text.slice(start, index - start).trim_ascii_whitespace()
                if line.len > 2:
                    let status_byte = line.byte_at(0)
                    var tab_pos: ptr_uint = 0
                    var found_tab = false
                    while tab_pos < line.len:
                        if line.byte_at(tab_pos) == 9:
                            found_tab = true
                            break
                        tab_pos += 1
                    if found_tab and tab_pos + 1 < line.len:
                        let repo_path = line.slice(tab_pos + 1, line.len - tab_pos - 1)
                        var status = "modified"
                        if status_byte == 65:
                            status = "added"
                        else if status_byte == 68:
                            status = "deleted"
                        else if status_byte == 82:
                            status = "modified"
                        match strip_package_prefix(repo_path, prefix):
                            Option.some as rel_opt:
                                var rel = rel_opt.value
                                defer: rel.release()
                                add_changed(ref_of(output), rel.as_str(), status)
                            Option.none:
                                pass
            start = index + 1
        index += 1


function parse_untracked_lines(
    text: str,
    prefix: str,
    output: ref[vec.Vec[GitChangedFile]],
) -> void:
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    while index <= text.len:
        if index == text.len or text.byte_at(index) == 10:
            if index > start:
                let line = text.slice(start, index - start).trim_ascii_whitespace()
                if line.len > 0:
                    match strip_package_prefix(line, prefix):
                        Option.some as rel_opt:
                            var rel = rel_opt.value
                            defer: rel.release()
                            add_changed(ref_of(output), rel.as_str(), "added")
                        Option.none:
                            pass
            start = index + 1
        index += 1


function compare_changed_files(left: ptr[GitChangedFile], right: ptr[GitChangedFile]) -> int:
    return unsafe: read(left).path_rel.as_str().compare(unsafe: read(right).path_rel.as_str())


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
        return Result[BaseCheckout, string.String].failure(
            error = string.String.from_str("not inside a Git repository"),
        )
    var git_root = string.String.from_str(trim_line_end(root_run.stdout.as_str()))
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
    if not verify_run.ok:
        var message = string.String.from_str("invalid base revision: ")
        message.append(revision)
        return Result[BaseCheckout, string.String].failure(error = message)
    var resolved_commit = string.String.from_str(trim_line_end(verify_run.stdout.as_str()))

    var prefix_opt = repo_relative(target.package_root.as_str(), git_root.as_str())
    var prefix = prefix_opt else:
        resolved_commit.release()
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
            resolved_commit.release()
            return Result[BaseCheckout, string.String].failure(
                error = string.String.from_str("cannot create a temporary base directory"),
            )
    var tar_path = path_ops.join(temp_dir.as_str(), "base.tar")
    defer: tar_path.release()

    var archive_args = vec.Vec[str].create()
    defer: archive_args.release()
    archive_args.push("archive")
    archive_args.push("--format=tar")
    archive_args.push("-o")
    archive_args.push(tar_path.as_str())
    archive_args.push(revision)
    if not prefix.as_str().equal("."):
        archive_args.push("--")
        archive_args.push(prefix.as_str())
    var archive_run = run_git(git_root.as_str(), archive_args)
    defer: archive_run.release()
    if not archive_run.ok:
        var message = string.String.from_str("git archive failed for revision ")
        message.append(revision)
        msg_append_release_cleanup(ref_of(message), temp_dir.as_str())
        resolved_commit.release()
        return Result[BaseCheckout, string.String].failure(error = message)

    match fs.read_bytes(tar_path.as_str()):
        Result.success as payload:
            var archive_bytes = payload.value
            defer: archive_bytes.release()
            match tar.extract(archive_bytes.as_span(), temp_dir.as_str()):
                Result.success:
                    pass
                Result.failure as extract_failure:
                    var extract_error = extract_failure.error
                    var message = string.String.from_str("cannot extract base archive: ")
                    message.append(extract_error.message.as_str())
                    extract_error.release()
                    msg_append_release_cleanup(ref_of(message), temp_dir.as_str())
                    resolved_commit.release()
                    return Result[BaseCheckout, string.String].failure(error = message)
        Result.failure as read_failure:
            var read_error = read_failure.error
            var message = string.String.from_str("cannot read base archive: ")
            message.append(read_error.message.as_str())
            read_error.release()
            msg_append_release_cleanup(ref_of(message), temp_dir.as_str())
            resolved_commit.release()
            return Result[BaseCheckout, string.String].failure(error = message)

    var base_root = path_ops.join(temp_dir.as_str(), prefix.as_str())
    var changed_files = vec.Vec[GitChangedFile].create()

    var diff_args = vec.Vec[str].create()
    defer: diff_args.release()
    diff_args.push("diff")
    diff_args.push("--name-status")
    diff_args.push("--no-renames")
    diff_args.push(revision)
    if not prefix.as_str().equal("."):
        diff_args.push("--")
        diff_args.push(prefix.as_str())
    var diff_run = run_git(git_root.as_str(), diff_args)
    defer: diff_run.release()
    if diff_run.ok:
        parse_name_status_lines(diff_run.stdout.as_str(), prefix.as_str(), ref_of(changed_files))

    var untracked_args = vec.Vec[str].create()
    defer: untracked_args.release()
    untracked_args.push("ls-files")
    untracked_args.push("--others")
    untracked_args.push("--exclude-standard")
    if not prefix.as_str().equal("."):
        untracked_args.push("--")
        untracked_args.push(prefix.as_str())
    var untracked_run = run_git(git_root.as_str(), untracked_args)
    defer: untracked_run.release()
    if untracked_run.ok:
        parse_untracked_lines(untracked_run.stdout.as_str(), prefix.as_str(), ref_of(changed_files))

    changed_files.sort_by(compare_changed_files)
    return Result[BaseCheckout, string.String].success(value = BaseCheckout(
        temp_dir = temp_dir,
        base_root = base_root,
        git_root = string.String.from_str(git_root.as_str()),
        prefix = string.String.from_str(prefix.as_str()),
        revision = string.String.from_str(revision),
        resolved_commit = resolved_commit,
        changed_files = changed_files,
    ))


function msg_append_release_cleanup(message: ref[string.String], temp_dir: str) -> void:
    match fs.remove_tree(temp_dir):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
