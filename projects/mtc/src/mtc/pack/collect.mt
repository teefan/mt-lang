## File selection for `mtc pack`: a deterministic depth-first walk of the pack
## root that applies the ignore-rule precedence chain, never follows symlinks,
## tells text from binary files, and runs the secret guard.

import std.bytes as bytes
import std.fs as fs
import std.path as path_ops
import std.stdio as stdio
import std.str as str
import std.string as string
import std.vec as vec

import mtc.pack.guard as guard
import mtc.pack.ignore as ignore

const DEFAULT_PATTERN_COUNT: ptr_uint = 18

## Excluded whatever the ignore files say (the lowest precedence): version
## control internals, dependency and cache directories, build output, logs,
## and the test runners `mtc test` synthesizes.  A leading `/` anchors a
## pattern at the pack root; the others match at any depth.
const DEFAULT_PATTERNS: array[str, 18] = array[str, 18](
    ".git", ".hg", ".svn",
    "node_modules", "__pycache__", ".gradle", ".cache",
    ".DS_Store", "Thumbs.db",
    "*.log", "*.mtpack", "__mt_test_*",
    "/build", "/dist", "/out", "/tmp", "/temp", "/coverage",
)

## One selected entry in walk order: at each level the names are sorted by
## bytes, and each directory is followed by its own children.
public struct Entry:
    ## Path relative to the pack root, `/`-separated.
    rel: string.String
    size: ptr_uint
    directory: bool
    ## Valid UTF-8 without a NUL byte, so it is rendered with its content; the
    ## other files are listed in the tree only.
    text: bool

## A file the secret guard kept out of the pack.
public struct Guarded:
    rel: string.String
    reason: str

## What one walk selected.
public struct Selection:
    entries: vec.Vec[Entry]
    guarded: vec.Vec[Guarded]
    ## Files selected but rendered without content.
    non_text: ptr_uint


## The walk's verdict for one entry.
enum Verdict: int
    drop = 0
    keep = 1
    ## Kept whatever the ignore rules and the secret guard say.
    forced = 2


## The inputs every recursion level shares.  The rule lists are shallow
## copies that are only read during the walk.
struct WalkScope:
    ## Absolute pack root.
    root: str
    ## Absolute path of the pack's own output file, or "".
    skip: str
    ## The pack root's path relative to the rule origin when the git work-tree
    ## root lies above it, or "".
    prefix: str
    defaults: ignore.Rules
    excludes: ignore.Rules
    cli_ignore: ignore.Rules
    cli_include: ignore.Rules


extending Selection:
    public static function create() -> Selection:
        return Selection(
            entries = vec.Vec[Entry].create(),
            guarded = vec.Vec[Guarded].create(),
            non_text = 0,
        )

    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.entries.len():
            let entry = this.entries.get(index) else:
                break
            unsafe: read(entry).rel.release()
            index += 1
        this.entries.release()
        index = 0
        while index < this.guarded.len():
            let guarded = this.guarded.get(index) else:
                break
            unsafe: read(guarded).rel.release()
            index += 1
        this.guarded.release()


## Select the files of the tree under `root`.  `cli_ignore` and `cli_include`
## hold the `--ignore` and `--include` patterns; `skip` is the absolute path of
## a file to leave out (the pack's own output).  Fails with a message when the
## root is not a readable directory.
public function collect(
    root: str,
    cli_ignore: ref[ignore.Rules],
    cli_include: ref[ignore.Rules],
    skip: str,
) -> Result[Selection, string.String]:
    var canonical = canonical_root(root) else as failure:
        return Result[Selection, string.String].failure(error = failure)
    defer: canonical.release()

    var selection = Selection.create()
    var defaults = default_rules()
    defer: defaults.release()
    var excludes = ignore.Rules.create()
    defer: excludes.release()
    var ignores = ignore.Rules.create()
    defer: ignores.release()
    var prefix = string.String.create()
    defer: prefix.release()

    let origin = load_ancestor_rules(canonical.as_str(), ref_of(excludes), ref_of(ignores), ref_of(prefix))
    match origin:
        Result.failure as failed:
            selection.release()
            return Result[Selection, string.String].failure(error = failed.error)
        Result.success:
            pass

    var scope = WalkScope(
        root = canonical.as_str(),
        skip = skip,
        prefix = prefix.as_str(),
        defaults = defaults,
        excludes = excludes,
        cli_ignore = read(cli_ignore),
        cli_include = read(cli_include),
    )
    let walked = walk_dir(scope, ref_of(ignores), "", prefix.as_str(), false, ref_of(selection))
    match walked:
        Result.failure as failed:
            selection.release()
            return Result[Selection, string.String].failure(error = failed.error)
        Result.success:
            pass
    return Result[Selection, string.String].success(value = selection)


## The absolute, symlink-resolved pack root.
function canonical_root(root: str) -> Result[string.String, string.String]:
    var resolved = fs.canonicalize(root) else as error:
        return Result[string.String, string.String].failure(error = read_failure(root, ref_of(error)))
    if fs.is_directory(resolved.as_str()):
        return Result[string.String, string.String].success(value = resolved)
    var message = string.String.from_str("not a directory: ")
    message.append(root)
    resolved.release()
    return Result[string.String, string.String].failure(error = message)


function default_rules() -> ignore.Rules:
    var defaults = ignore.Rules.create()
    var index: ptr_uint = 0
    while index < DEFAULT_PATTERN_COUNT:
        defaults.add_line(DEFAULT_PATTERNS[index], "")
        index += 1
    return defaults


## The message of a failed filesystem call on `what`.  Releases `error`.
function read_failure(what: str, error: ref[fs.Error]) -> string.String:
    var message = string.String.from_str("cannot read ")
    message.append(what)
    message.append(": ")
    message.append(read(error).message.as_str())
    read(error).release()
    return message


## Load the rules that reach the pack root from above it when it sits inside a
## git work tree: `.git/info/exclude`, then the `.gitignore` of every ancestor
## from the work-tree root down to the pack root's parent, shallower rules
## first so deeper ones override them.  `prefix` receives the pack root's path
## relative to the work-tree root; it stays empty when no work tree encloses
## the pack root.
function load_ancestor_rules(
    root: str,
    excludes: ref[ignore.Rules],
    ignores: ref[ignore.Rules],
    prefix: ref[string.String],
) -> Result[bool, string.String]:
    var chain = vec.Vec[string.String].create()
    var origin = collect_ancestors(root, ref_of(chain))
    match origin:
        Option.none:
            return Result[bool, string.String].success(value = true)
        Option.some as found:
            var work_tree = found.value
            defer: work_tree.release()
            let loaded = load_rules_file(excludes, work_tree.as_str(), ".git/info/exclude", "")
            match loaded:
                Result.failure:
                    ignore.release_strings(ref_of(chain))
                    return loaded
                Result.success:
                    pass
            let ancestors = load_ancestor_ignores(ignores, ref_of(chain), work_tree.as_str())
            match ancestors:
                Result.failure:
                    ignore.release_strings(ref_of(chain))
                    return ancestors
                Result.success:
                    pass
            ignore.release_strings(ref_of(chain))
            var offset = path_ops.relative_path(root, work_tree.as_str()) else:
                return Result[bool, string.String].success(value = true)
            defer: offset.release()
            if not offset.as_str().equal("."):
                read(prefix).append(offset.as_str())
            return Result[bool, string.String].success(value = true)


## Add the `.gitignore` rules of every directory in `chain` (nearest the pack
## root first), each relative to `work_tree`.
function load_ancestor_ignores(
    ignores: ref[ignore.Rules],
    chain: ref[vec.Vec[string.String]],
    work_tree: str,
) -> Result[bool, string.String]:
    var index = read(chain).len()
    while index > 0:
        index -= 1
        let directory = read(chain).get(index) else:
            break
        let absolute = unsafe: read(directory).as_str()
        var base = path_ops.relative_path(absolute, work_tree) else:
            return Result[bool, string.String].success(value = true)
        if base.as_str().equal("."):
            base.clear()
        let loaded = load_rules_file(ignores, absolute, ".gitignore", base.as_str())
        base.release()
        match loaded:
            Result.failure:
                return loaded
            Result.success:
                pass
    return Result[bool, string.String].success(value = true)


## Walk up from `root`, recording every ancestor in `chain` (nearest first)
## until a directory holding `.git` is found, and return that work-tree root —
## or none when there is none, leaving `chain` released.
function collect_ancestors(root: str, chain: ref[vec.Vec[string.String]]) -> Option[string.String]:
    var cursor = string.String.from_str(root)
    var climbing = true
    while climbing:
        var marker = path_ops.join(cursor.as_str(), ".git")
        let is_work_tree = fs.exists(marker.as_str())
        marker.release()
        if is_work_tree:
            let origin = Option[string.String].some(value = string.String.from_str(cursor.as_str()))
            cursor.release()
            return origin
        # `dirname` returns a view of `cursor`, so the next cursor is copied
        # before the current one is released.
        let parent = path_ops.dirname(cursor.as_str())
        if parent.equal(cursor.as_str()):
            climbing = false
        else:
            read(chain).push(string.String.from_str(parent))
            var next = string.String.from_str(parent)
            cursor.release()
            cursor = next
    cursor.release()
    ignore.release_strings(chain)
    return Option[string.String].none


## Add the rules of `directory/file_name` when the file exists.  `base` is the
## file's directory relative to the rule origin.
function load_rules_file(
    rules: ref[ignore.Rules],
    directory: str,
    file_name: str,
    base: str,
) -> Result[bool, string.String]:
    var path = path_ops.join(directory, file_name)
    defer: path.release()
    if not fs.is_file(path.as_str()):
        return Result[bool, string.String].success(value = true)
    match fs.read_text(path.as_str()):
        Result.failure as failed:
            var reason = failed.error
            return Result[bool, string.String].failure(error = read_failure(path.as_str(), ref_of(reason)))
        Result.success as payload:
            var content = payload.value
            defer: content.release()
            read(rules).add_lines(content.as_str(), base)
            return Result[bool, string.String].success(value = true)


## Walk one directory.  `dir_rel` is its path relative to the pack root and
## `walk_rel` the same path relative to the rule origin; both are borrowed
## from the caller.  Inside an ignored directory (`inherited`) nothing is
## listed and only a forced include is kept.
function walk_dir(
    scope: WalkScope,
    ignores: ref[ignore.Rules],
    dir_rel: str,
    walk_rel: str,
    inherited: bool,
    selection: ref[Selection],
) -> Result[bool, string.String]:
    var absolute = path_ops.join(scope.root, dir_rel)
    defer: absolute.release()
    if not inherited:
        let loaded = load_rules_file(ignores, absolute.as_str(), ".gitignore", walk_rel)
        match loaded:
            Result.failure:
                return loaded
            Result.success:
                pass
    var listing = fs.Entries(values = vec.Vec[string.String].create(), skipped_non_utf8 = 0)
    match fs.list_entries_lossy(absolute.as_str()):
        Result.failure as failed:
            listing.release()
            var reason = failed.error
            return Result[bool, string.String].failure(error = read_failure(absolute.as_str(), ref_of(reason)))
        Result.success as payload:
            listing.release()
            listing = payload.value
    listing.values.sort_by(compare_names)
    var index: ptr_uint = 0
    while index < listing.values.len():
        let name = listing.values.get(index) else:
            break
        let visited = visit_entry(
            scope, ignores, absolute.as_str(), dir_rel, walk_rel, inherited, unsafe: read(name).as_str(), selection
        )
        match visited:
            Result.failure:
                listing.release()
                return visited
            Result.success:
                pass
        index += 1
    listing.release()
    return Result[bool, string.String].success(value = true)


function compare_names(left: ptr[string.String], right: ptr[string.String]) -> int:
    return unsafe: read(left).as_str().compare(unsafe: read(right).as_str())


## Classify one directory entry and record it, descending into directories.
function visit_entry(
    scope: WalkScope,
    ignores: ref[ignore.Rules],
    parent: str,
    dir_rel: str,
    walk_rel: str,
    inherited: bool,
    name: str,
    selection: ref[Selection],
) -> Result[bool, string.String]:
    var child_rel = string.String.from_str(dir_rel)
    if dir_rel.len > 0:
        child_rel.push_byte(47)
    child_rel.append(name)
    var absolute = path_ops.join(parent, name)

    var kind = fs.MetadataKind.none
    var size: ptr_uint = 0
    match fs.metadata(absolute.as_str()):
        Result.failure as failed:
            # A dangling symlink or an entry that vanished: nothing to pack.
            failed.error.release()
            child_rel.release()
            absolute.release()
            return Result[bool, string.String].success(value = true)
        Result.success as meta:
            kind = meta.value.kind
            size = meta.value.size

    # Symlinks and the other special files are never followed nor packed.
    let is_dir = kind == fs.MetadataKind.directory
    if not is_dir and kind != fs.MetadataKind.file:
        child_rel.release()
        absolute.release()
        return Result[bool, string.String].success(value = true)

    let verdict = decide_entry(scope, ignores, dir_rel, walk_rel, name, is_dir)
    let forced = verdict == Verdict.forced
    let dropped = (inherited and not forced) or verdict == Verdict.drop
    if is_dir:
        absolute.release()
        return descend(scope, ignores, ref_of(child_rel), walk_rel, name, dropped, selection)
    if dropped or (scope.skip.len > 0 and absolute.as_str().equal(scope.skip)):
        child_rel.release()
        absolute.release()
        return Result[bool, string.String].success(value = true)
    let visited = visit_file(ref_of(child_rel), name, absolute.as_str(), forced, size, selection)
    absolute.release()
    return visited


## Record a selected directory and walk it.  A dropped directory is not listed
## and is walked only while an `--include` pattern could still force a file
## inside it.  Consumes `child_rel`.
function descend(
    scope: WalkScope,
    ignores: ref[ignore.Rules],
    child_rel: ref[string.String],
    walk_rel: str,
    name: str,
    dropped: bool,
    selection: ref[Selection],
) -> Result[bool, string.String]:
    if dropped and scope.cli_include.is_empty():
        child_rel.release()
        return Result[bool, string.String].success(value = true)
    var child_walk = string.String.from_str(walk_rel)
    if walk_rel.len > 0:
        child_walk.push_byte(47)
    child_walk.append(name)
    let rel = child_rel.as_str()
    if dropped:
        let walked = walk_dir(scope, ignores, rel, child_walk.as_str(), true, selection)
        child_rel.release()
        child_walk.release()
        return walked
    selection.entries.push(Entry(rel = read(child_rel), size = 0, directory = true, text = false))
    let walked = walk_dir(scope, ignores, rel, child_walk.as_str(), false, selection)
    child_walk.release()
    return walked


## Lowest precedence first: defaults, `.git/info/exclude`, the `.gitignore`
## files, `--ignore`, and finally `--include`, which forces the entry in.
## The default and command-line patterns are relative to the pack root
## (`dir_rel`), the ignore files to their work tree (`walk_rel`).  An entry no
## rule decides is kept.
function decide_entry(
    scope: WalkScope,
    ignores: ref[ignore.Rules],
    dir_rel: str,
    walk_rel: str,
    name: str,
    is_dir: bool,
) -> Verdict:
    if ignore.forces(scope.cli_include, dir_rel, name, is_dir):
        return Verdict.forced
    var decision = ignore.Decision.undecided
    decision = ignore.redecide(decision, scope.defaults, dir_rel, name, is_dir)
    decision = ignore.redecide(decision, scope.excludes, walk_rel, name, is_dir)
    decision = ignore.redecide(decision, read(ignores), walk_rel, name, is_dir)
    decision = ignore.redecide(decision, scope.cli_ignore, dir_rel, name, is_dir)
    if decision == ignore.Decision.exclude:
        return Verdict.drop
    return Verdict.keep


## Classify a selected file — text or not, and whether the secret guard
## refuses it; a `forced` file bypasses the guard — and record it.  Consumes
## `child_rel`.
function visit_file(
    child_rel: ref[string.String],
    name: str,
    absolute: str,
    forced: bool,
    size: ptr_uint,
    selection: ref[Selection],
) -> Result[bool, string.String]:
    var content = bytes.Bytes.empty()
    match fs.read_bytes(absolute):
        Result.failure as failed:
            var reason = failed.error
            var message = read_failure(absolute, ref_of(reason))
            stdio.print_err("pack: ")
            stdio.print_err_line(message.as_str())
            message.release()
            child_rel.release()
            return Result[bool, string.String].success(value = true)
        Result.success as payload:
            content = payload.value
    let text = content.as_str()
    var is_text = text.is_some()
    var refusal: str = ""
    if is_text:
        let scanned = text.unwrap()
        is_text = not contains_nul(scanned)
        if is_text and not forced:
            refusal = guard.name_reason(name)
            if refusal.len == 0:
                refusal = guard.content_reason(scanned)
    content.release()
    if refusal.len > 0:
        selection.guarded.push(Guarded(rel = read(child_rel), reason = refusal))
        return Result[bool, string.String].success(value = true)
    if not is_text:
        selection.non_text += 1
    selection.entries.push(Entry(rel = read(child_rel), size = size, directory = false, text = is_text))
    return Result[bool, string.String].success(value = true)


function contains_nul(text: str) -> bool:
    return text.find_byte(0).is_some()
