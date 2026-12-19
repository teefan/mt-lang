# In-language tests for `mtc pack`: the gitignore-style matcher, the secret
# guard, the selecting tree walk, and the two document styles.
# Run with: mtc test projects/mtc

import std.fs as fs
import std.path as path_ops
import std.process as process
import std.str
import std.string as string
import std.vec as vec

import mtc.pack.collect as collect
import mtc.pack.guard as guard
import mtc.pack.ignore as ignore
import mtc.pack.output as output

const NUL_BYTES: array[ubyte, 4] = array[ubyte, 4](65, 0, 66, 10)
const INVALID_UTF8: array[ubyte, 3] = array[ubyte, 3](255, 254, 97)


## A fresh directory, resolved so that paths built from it compare equal with
## the ones the walk builds from its canonical root.
function make_temp(prefix: str) -> string.String:
    var created = fs.create_temporary_directory_in_system_temp(prefix).expect("temp directory")
    let resolved = fs.canonicalize(created.as_str()) else:
        return created
    created.release()
    return resolved


## Create `rel`'s parent directories and write `content` there.
function write_in(dir: str, rel: str, content: str) -> void:
    var path = path_ops.join(dir, rel)
    defer: path.release()
    fs.create_directories(path_ops.dirname(path.as_str())).expect("directories")
    fs.write_text(path.as_str(), content).expect("write fixture")


function write_bytes_in(dir: str, rel: str, content: const_span[ubyte]) -> void:
    var path = path_ops.join(dir, rel)
    defer: path.release()
    fs.create_directories(path_ops.dirname(path.as_str())).expect("directories")
    fs.write_bytes(path.as_str(), content).expect("write bytes fixture")


function remove_temp(dir: ref[string.String]) -> void:
    match fs.remove_tree(dir.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
    dir.release()


## Whether `ln -s` could create the link.
function make_symlink(target: str, link_path: str) -> bool:
    var command = vec.Vec[str].create()
    defer: command.release()
    command.push("ln")
    command.push("-s")
    command.push(target)
    command.push(link_path)
    var linked = false
    match process.capture(command.as_span()):
        Result.failure as failure:
            var reason = failure.error
            reason.release()
        Result.success as captured:
            var done = captured.value
            done.release()
            linked = true
    return linked


## Collect `root` with no command-line patterns.  The caller releases the
## result; a failed collection is reported and yields an empty selection.
function select(root: str, include_patterns: str) -> collect.Selection:
    return select_with(root, "", include_patterns)


## Collect `root` with `--ignore` and `--include` pattern lists, each
## comma-separated.
function select_with(root: str, ignore_list: str, include_list: str) -> collect.Selection:
    var cli_ignore = ignore.Rules.create()
    var cli_include = ignore.Rules.create()
    if ignore_list.len > 0:
        add_patterns(ref_of(cli_ignore), ignore_list)
    if include_list.len > 0:
        add_patterns(ref_of(cli_include), include_list)
    var selection = collect.Selection.create()
    match collect.collect(root, ref_of(cli_ignore), ref_of(cli_include), ""):
        Result.failure as failure:
            var reason = failure.error
            expect(false, reason.as_str())
            reason.release()
        Result.success as selected:
            selection.release()
            selection = selected.value
    cli_ignore.release()
    cli_include.release()
    return selection


function add_patterns(rules: ref[ignore.Rules], list: str) -> void:
    var rest = list
    while true:
        let comma = rest.find_byte(44) else:
            read(rules).add_line(rest, "")
            return
        read(rules).add_line(rest.slice(0, comma), "")
        rest = rest.slice(comma + 1, rest.len - comma - 1)


## The selected paths in walk order, one per line, directories with a
## trailing slash.  The caller releases the text.
function render_paths(selection: ref[collect.Selection]) -> string.String:
    var text = string.String.create()
    var index: ptr_uint = 0
    while index < selection.entries.len():
        let entry = selection.entries.get(index) else:
            break
        if index > 0:
            text.push_byte(10)
        text.append(unsafe: read(entry).rel.as_str())
        if unsafe: read(entry).directory:
            text.push_byte(47)
        index += 1
    return text


## The refused paths in walk order as `path: reason`, one per line.  The
## caller releases the text.
function render_refusals(selection: ref[collect.Selection]) -> string.String:
    var text = string.String.create()
    var index: ptr_uint = 0
    while index < selection.guarded.len():
        let guarded = selection.guarded.get(index) else:
            break
        if index > 0:
            text.push_byte(10)
        text.append(unsafe: read(guarded).rel.as_str())
        text.append(": ")
        text.append(unsafe: read(guarded).reason)
        index += 1
    return text


## The text is bound and released: an unnamed result passed straight to
## `expect_eq` would leak, which fails the file under `mtc test --sanitize`.
function expect_paths(selection: ref[collect.Selection], expected: str) -> void:
    var actual = render_paths(selection)
    expect_eq(actual.as_str(), expected)
    actual.release()


function expect_refusals(selection: ref[collect.Selection], expected: str) -> void:
    var actual = render_refusals(selection)
    expect_eq(actual.as_str(), expected)
    actual.release()


## Whether the entry at `index` is rendered with its content.
function is_text(selection: ref[collect.Selection], index: ptr_uint) -> bool:
    let entry = selection.entries.get(index) else:
        return false
    return unsafe: read(entry).text


## Read a text file; an empty string when it cannot be read.
function read_text(path: str) -> string.String:
    var content = string.String.create()
    match fs.read_text(path):
        Result.success as payload:
            content.release()
            content = payload.value
        Result.failure as failure:
            var reason = failure.error
            reason.release()
    return content


## Render `selection` to a file under `root` in `style` and return its text.
function render_to_text(root: str, selection: ref[collect.Selection], style: output.Style) -> string.String:
    var path = path_ops.join(root, "pack-output.txt")
    var sink = output.Sink.open(path.as_str()) else:
        path.release()
        expect(false, "open output")
        return string.String.create()
    expect(output.render(ref_of(sink), style, selection, root), "render")
    expect(sink.close(), "close")
    let rendered = read_text(path.as_str())
    path.release()
    return rendered


@[test]
function test_ignore_line_flags() -> void:
    var rules = ignore.Rules.create()
    rules.add_line("*.log", "")
    rules.add_line("!keep.log", "")
    rules.add_line("/build", "")
    rules.add_line("build/", "")
    rules.add_line("/tmp/", "")
    rules.add_line("doc/frotz/", "")
    rules.add_line("**/foo", "")
    rules.add_line("a/**/b", "")
    rules.add_line("abc/**", "")
    rules.add_line("", "")
    rules.add_line("   ", "")
    rules.add_line("# comment", "")
    rules.add_line("\\#literal", "")
    rules.add_line("name with spaces   ", "")
    rules.add_line("escaped\\ ", "")
    rules.add_line("!", "")
    rules.add_line("/", "")
    expect(rules.len() == 12, "12 rules; blank lines, comments and empty patterns are skipped")
    let items = rules.rules.as_span()
    expect_eq(items[0].pattern, "*.log")
    expect(not items[0].negated and not items[0].dir_only and not items[0].anchored, "*.log")
    expect_eq(items[1].pattern, "keep.log")
    expect(items[1].negated, "!keep.log is negated")
    expect_eq(items[2].pattern, "build")
    expect(items[2].anchored and not items[2].dir_only, "/build is anchored")
    expect_eq(items[3].pattern, "build")
    expect(items[3].dir_only and not items[3].anchored, "build/ is directory-only")
    expect_eq(items[4].pattern, "tmp")
    expect(items[4].anchored and items[4].dir_only, "/tmp/ is anchored and directory-only")
    expect_eq(items[5].pattern, "doc/frotz")
    expect(items[5].anchored and items[5].dir_only, "doc/frotz/")
    expect_eq(items[6].pattern, "**/foo")
    expect(items[6].anchored, "**/foo is matched against the path")
    expect_eq(items[9].pattern, "#literal")
    expect_eq(items[10].pattern, "name with spaces")
    expect_eq(items[11].pattern, "escaped ")
    rules.release()


@[test]
function test_ignore_lines_split_files_and_drop_carriage_returns() -> void:
    var rules = ignore.Rules.create()
    rules.add_lines("# header\r\n*.log\r\n\r\n!keep.log\r", "sub")
    expect(rules.len() == 2, "two rules")
    expect_eq(rules.rules.as_span()[1].pattern, "keep.log")
    expect_eq(rules.rules.as_span()[1].base, "sub")
    rules.release()


@[test]
function test_wildmatch_follows_gitignore_semantics() -> void:
    expect(ignore.wildmatch("*.log", ignore.MatchText(a = "debug.log", b = "", c = "")), "* matches a name")
    expect(not ignore.wildmatch("*.log", ignore.MatchText(a = "logs/", b = "", c = "x.log")), "* stops at a separator")
    expect(ignore.wildmatch("**/foo", ignore.MatchText(a = "a/b/", b = "", c = "foo")), "** crosses separators")
    expect(ignore.wildmatch("a/**/b", ignore.MatchText(a = "a/", b = "", c = "b")), "**/ matches zero directories")
    expect(ignore.wildmatch("a/**/b", ignore.MatchText(a = "a/x/y/", b = "", c = "b")), "**/ matches many directories")
    expect(
        ignore.wildmatch("abc/**", ignore.MatchText(a = "abc/x/", b = "", c = "y")), "** last matches everything inside"
    )
    expect(
        not ignore.wildmatch("abc/**", ignore.MatchText(a = "", b = "", c = "abc")), "abc/** does not match abc itself"
    )
    expect(ignore.wildmatch("a?c", ignore.MatchText(a = "", b = "", c = "abc")), "? matches one byte")
    expect(not ignore.wildmatch("a?c", ignore.MatchText(a = "a", b = "/", c = "c")), "? does not match a separator")
    expect(ignore.wildmatch("[a-c]x", ignore.MatchText(a = "", b = "", c = "bx")), "class range")
    expect(not ignore.wildmatch("[!a-c]x", ignore.MatchText(a = "", b = "", c = "bx")), "negated class")
    expect(ignore.wildmatch("[!a-c]x", ignore.MatchText(a = "", b = "", c = "dx")), "negated class matches outside")
    expect(ignore.wildmatch("a[b", ignore.MatchText(a = "", b = "", c = "a[b")), "an unterminated class is literal")
    expect(ignore.wildmatch("AKIA*", ignore.MatchText(a = "", b = "", c = "AKIA123")), "class bytes are literal")
    expect(not ignore.wildmatch("core", ignore.MatchText(a = "", b = "", c = "core.x")), "no implicit prefix")


@[test]
function test_rules_apply_only_below_their_base_and_the_last_match_wins() -> void:
    var rules = ignore.Rules.create()
    rules.add_line("*.log", "")
    rules.add_line("!keep.log", "")
    rules.add_line("*.tmp", "sub")
    rules.add_line("build/", "")
    rules.add_line("/cache", "sub")
    expect(ignore.decide(rules, "", "a.log", false) == ignore.Decision.exclude, "a.log excluded")
    expect(ignore.decide(rules, "", "keep.log", false) == ignore.Decision.include, "the later negation wins")
    expect(
        ignore.decide(rules, "", "x.tmp", false) == ignore.Decision.undecided, "a rule never reaches outside its base"
    )
    expect(ignore.decide(rules, "other", "x.tmp", false) == ignore.Decision.undecided, "a sibling is outside the base")
    expect(ignore.decide(rules, "sub", "x.tmp", false) == ignore.Decision.exclude, "inside the base")
    expect(ignore.decide(rules, "sub/deep", "x.tmp", false) == ignore.Decision.exclude, "below the base")
    expect(ignore.decide(rules, "", "build", true) == ignore.Decision.exclude, "a directory matches build/")
    expect(ignore.decide(rules, "", "build", false) == ignore.Decision.undecided, "a file named build does not")
    expect(ignore.decide(rules, "sub", "cache", true) == ignore.Decision.exclude, "/cache at its base")
    expect(ignore.decide(rules, "sub/x", "cache", true) == ignore.Decision.undecided, "/cache only at its base")
    rules.release()


@[test]
function test_forces_reads_an_include_list_by_its_own_polarity() -> void:
    var patterns = ignore.Rules.create()
    patterns.add_line("src/**", "")
    patterns.add_line("!src/skip.mt", "")
    expect(ignore.forces(patterns, "src", "main.mt", false), "src/** forces a file inside")
    expect(not ignore.forces(patterns, "", "src", true), "src/** does not match the directory itself")
    expect(not ignore.forces(patterns, "", "README.md", false), "an unmatched path is not forced")
    expect(not ignore.forces(patterns, "src", "skip.mt", false), "a negated include pattern gives it up")
    patterns.release()


@[test]
function test_guard_refuses_credential_file_names() -> void:
    expect_eq(guard.name_reason(".env"), "credential file name")
    expect_eq(guard.name_reason(".env.local"), "credential file name")
    expect_eq(guard.name_reason(".netrc"), "credential file name")
    expect_eq(guard.name_reason("server.pem"), "key or certificate file name")
    expect_eq(guard.name_reason("client.p12"), "key or certificate file name")
    expect_eq(guard.name_reason("id_ed25519"), "private key file name")
    expect(guard.name_reason(".env.example") == "", ".env.example is a template")
    expect(guard.name_reason(".env.sample") == "", ".env.sample is a template")
    expect(guard.name_reason("id_ed25519.pub") == "", "a public key is public")
    expect(guard.name_reason("environment.md") == "", "an ordinary name passes")
    expect(guard.name_reason("keys.txt") == "", "an ordinary extension passes")


@[test]
function test_guard_refuses_credential_shaped_content() -> void:
    expect_eq(guard.content_reason("aws = AKIAIOSFODNN7EXAMPLE\n"), "AWS access key id")
    expect(guard.content_reason("prefix AKIA123\n") == "", "a short run is not a key")
    expect_eq(guard.content_reason("token: ghp_0123456789abcdefghijABCDEFGHIJKLMNOP\n"), "GitHub token")
    expect_eq(guard.content_reason("github_pat_11ABCDEFG0123456789ABCDEFGH\n"), "GitHub token")
    expect_eq(guard.content_reason("xoxb-qqqqqqqqqqqqqqqqqqqqq\n"), "Slack token")
    expect(guard.content_reason("xoxb-12-34\n") == "", "a shortened example is not a token")
    expect_eq(guard.content_reason("key = AIzaSyA1234567890abcdefghijklmnopqrstuv\n"), "Google API key")
    expect_eq(guard.content_reason("stripe sk_live_0123456789abcdefghij\n"), "Stripe secret key")
    expect_eq(guard.content_reason("-----BEGIN RSA PRIVATE KEY-----\nMIIE\n"), "private key block")
    expect_eq(guard.content_reason("-----BEGIN OPENSSH PRIVATE KEY-----\n"), "private key block")
    expect_eq(guard.content_reason("-----BEGIN PGP PRIVATE KEY BLOCK-----\n"), "private key block")
    expect(guard.content_reason("-----BEGIN PUBLIC KEY-----\nMIIB\n") == "", "a public key is public")
    expect(guard.content_reason("-----BEGIN CERTIFICATE-----\nMIIB\n") == "", "a certificate is public")
    expect(guard.content_reason("let x = AKIA + 1\npass\n") == "", "ordinary source passes")


@[test]
function test_collect_applies_defaults_and_gitignore_in_sorted_walk_order() -> void:
    var root = make_temp("mt-pack-select-")
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n")
    write_in(root.as_str(), "src/util.mt", "pass\n")
    write_in(root.as_str(), "README.md", "# demo\n")
    write_in(root.as_str(), ".gitignore", "*.md\n/logs\n")
    write_in(root.as_str(), "build/out.c", "int x;\n")
    write_in(root.as_str(), "logs/app.txt", "x\n")
    write_in(root.as_str(), "node_modules/pkg/index.js", "x\n")
    write_bytes_in(root.as_str(), "src/blob.bin", NUL_BYTES.as_span())
    write_bytes_in(root.as_str(), "src/latin.bin", INVALID_UTF8.as_span())
    var selection = select(root.as_str(), "")
    defer: selection.release()
    expect_paths(
        ref_of(selection),
        ".gitignore\nsrc/\nsrc/blob.bin\nsrc/latin.bin\nsrc/main.mt\nsrc/util.mt",
    )
    expect(selection.non_text == 2, "a NUL byte and invalid UTF-8 make a file non-text")
    expect(not is_text(ref_of(selection), 2) and not is_text(ref_of(selection), 3), "non-text entries")
    expect(is_text(ref_of(selection), 4) and is_text(ref_of(selection), 5), "text entries")
    expect(selection.guarded.len() == 0, "nothing was refused")


## A regression: the rule path of a top-level directory used to begin with a
## separator, so no anchored root pattern (`vendor/**/*`) ever matched.
@[test]
function test_collect_matches_anchored_root_patterns_in_top_level_directories() -> void:
    var root = make_temp("mt-pack-anchor-")
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), ".gitignore", "vendor/**/*\n/generated\n")
    write_in(root.as_str(), "vendor/lib/a.mt", "pass\n")
    write_in(root.as_str(), "generated/x.mt", "pass\n")
    write_in(root.as_str(), "keep.mt", "pass\n")
    write_in(root.as_str(), "sub/generated/y.mt", "pass\n")
    var selection = select(root.as_str(), "")
    defer: selection.release()
    expect_paths(
        ref_of(selection),
        ".gitignore\nkeep.mt\nsub/\nsub/generated/\nsub/generated/y.mt\nvendor/",
    )


@[test]
function test_include_forces_files_and_walks_ignored_directories_unlisted() -> void:
    var root = make_temp("mt-pack-include-")
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), ".gitignore", "build/\n*.log\n")
    write_in(root.as_str(), "build/keep.me", "keep\n")
    write_in(root.as_str(), "build/skip.me", "skip\n")
    write_in(root.as_str(), "build/nested/other.me", "other\n")
    write_in(root.as_str(), "app.log", "log\n")
    var plain = select(root.as_str(), "")
    defer: plain.release()
    expect_paths(ref_of(plain), ".gitignore")
    var forced = select(root.as_str(), "build/keep.me,*.log")
    defer: forced.release()
    expect_paths(ref_of(forced), ".gitignore\napp.log\nbuild/keep.me")


@[test]
function test_guard_keeps_files_out_and_include_overrides_it() -> void:
    var root = make_temp("mt-pack-guard-")
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), ".env", "TOKEN=1\n")
    write_in(root.as_str(), "config/prod.pem", "x\n")
    write_in(root.as_str(), "notes.txt", "plain\n")
    write_in(root.as_str(), "src/keys.mt", "let key = \"AKIAIOSFODNN7EXAMPLE\"\n")
    var plain = select(root.as_str(), "")
    defer: plain.release()
    expect_paths(ref_of(plain), "config/\nnotes.txt\nsrc/")
    expect_refusals(
        ref_of(plain),
        ".env: credential file name\nconfig/prod.pem: key or certificate file name\nsrc/keys.mt: AWS access key id",
    )
    var forced = select(root.as_str(), ".env,src/keys.mt")
    defer: forced.release()
    expect_paths(ref_of(forced), ".env\nconfig/\nnotes.txt\nsrc/\nsrc/keys.mt")
    expect_refusals(ref_of(forced), "config/prod.pem: key or certificate file name")


@[test]
function test_collect_leaves_the_packs_own_output_out() -> void:
    var root = make_temp("mt-pack-skip-")
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), "a.txt", "a\n")
    write_in(root.as_str(), "b.txt", "b\n")
    var skipped = path_ops.join(root.as_str(), "a.txt")
    var cli_ignore = ignore.Rules.create()
    var cli_include = ignore.Rules.create()
    var selection = collect.Selection.create()
    match collect.collect(root.as_str(), ref_of(cli_ignore), ref_of(cli_include), skipped.as_str()):
        Result.failure as failure:
            var reason = failure.error
            expect(false, reason.as_str())
            reason.release()
        Result.success as selected:
            selection.release()
            selection = selected.value
    cli_ignore.release()
    cli_include.release()
    skipped.release()
    defer: selection.release()
    expect_paths(ref_of(selection), "b.txt")


@[test]
function test_collect_never_follows_symlinks() -> void:
    var root = make_temp("mt-pack-link-")
    defer: remove_temp(ref_of(root))
    var outside = make_temp("mt-pack-outside-")
    defer: remove_temp(ref_of(outside))
    write_in(root.as_str(), "real.txt", "inside\n")
    write_in(outside.as_str(), "secret.txt", "outside\n")
    var target = path_ops.join(outside.as_str(), "secret.txt")
    var link_path = path_ops.join(root.as_str(), "link.txt")
    var directory_link = path_ops.join(root.as_str(), "linked-dir")
    expect(make_symlink(target.as_str(), link_path.as_str()), "ln -s file")
    expect(make_symlink(outside.as_str(), directory_link.as_str()), "ln -s directory")
    target.release()
    link_path.release()
    directory_link.release()
    var selection = select(root.as_str(), "")
    defer: selection.release()
    expect_paths(ref_of(selection), "real.txt")


## A pack root below the git work-tree root still sees the work tree's
## `.gitignore` and `.git/info/exclude`, while its own `.gitignore` wins.
@[test]
function test_collect_applies_work_tree_rules_above_the_root() -> void:
    var work_tree = make_temp("mt-pack-tree-")
    defer: remove_temp(ref_of(work_tree))
    write_in(work_tree.as_str(), ".git/info/exclude", "skipme.txt\n")
    write_in(work_tree.as_str(), ".gitignore", "sub/generated\n*.log\n")
    write_in(work_tree.as_str(), "sub/.gitignore", "!special.log\n")
    write_in(work_tree.as_str(), "sub/a.log", "a\n")
    write_in(work_tree.as_str(), "sub/special.log", "special\n")
    write_in(work_tree.as_str(), "sub/generated/x.mt", "pass\n")
    write_in(work_tree.as_str(), "sub/skipme.txt", "skip\n")
    write_in(work_tree.as_str(), "sub/keep.mt", "pass\n")
    var sub = path_ops.join(work_tree.as_str(), "sub")
    defer: sub.release()
    var selection = select(sub.as_str(), "")
    defer: selection.release()
    expect_paths(ref_of(selection), ".gitignore\nkeep.mt\nspecial.log")


## A regression: the default and command-line patterns were matched against
## work-tree-relative paths, so `/build` and `--ignore src/skip.me` never hit
## when the pack root lay below the work-tree root.
@[test]
function test_default_and_command_line_patterns_are_relative_to_the_pack_root() -> void:
    var work_tree = make_temp("mt-pack-origin-")
    defer: remove_temp(ref_of(work_tree))
    write_in(work_tree.as_str(), ".git/HEAD", "ref\n")
    write_in(work_tree.as_str(), "sub/build/out.o", "x\n")
    write_in(work_tree.as_str(), "sub/src/main.mt", "pass\n")
    write_in(work_tree.as_str(), "sub/src/skip.me", "skip\n")
    write_in(work_tree.as_str(), "sub/src/debug.log", "log\n")
    var sub = path_ops.join(work_tree.as_str(), "sub")
    defer: sub.release()
    var selection = select_with(sub.as_str(), "src/skip.me", "src/*.log")
    defer: selection.release()
    expect_paths(ref_of(selection), "src/\nsrc/debug.log\nsrc/main.mt")


@[test]
function test_collect_rejects_a_root_that_is_not_a_directory() -> void:
    var root = make_temp("mt-pack-nodir-")
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), "file.txt", "x\n")
    var file = path_ops.join(root.as_str(), "file.txt")
    var cli_ignore = ignore.Rules.create()
    var cli_include = ignore.Rules.create()
    var refused = false
    match collect.collect(file.as_str(), ref_of(cli_ignore), ref_of(cli_include), ""):
        Result.failure as failure:
            var reason = failure.error
            expect(reason.as_str().starts_with("not a directory: "), "the message names the operand")
            reason.release()
            refused = true
        Result.success as selected:
            var unexpected = selected.value
            unexpected.release()
    cli_ignore.release()
    cli_include.release()
    file.release()
    expect(refused, "a file is not a pack root")


@[test]
function test_style_from_name() -> void:
    let xml = output.style_from_name("xml") else:
        expect(false, "xml")
        return
    expect(xml == output.Style.xml, "xml")
    expect(output.style_from_name("markdown").is_some(), "markdown")
    expect(output.style_from_name("XML").is_none(), "style names are case-sensitive")
    expect(output.style_from_name("").is_none(), "empty")


@[test]
function test_render_xml_and_markdown_documents() -> void:
    var root = make_temp("mt-pack-render-")
    defer: remove_temp(ref_of(root))
    write_in(root.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n")
    write_in(root.as_str(), "docs/README.md", "# Title\n```mt\ncode\n```\n")
    write_in(root.as_str(), "plain.txt", "no newline at end")
    write_in(root.as_str(), "a&b<c>\"d.txt", "x\n")
    write_bytes_in(root.as_str(), "blob.bin", NUL_BYTES.as_span())
    var selection = select(root.as_str(), "")
    defer: selection.release()

    var xml = render_to_text(root.as_str(), ref_of(selection), output.Style.xml)
    defer: xml.release()
    let text = xml.as_str()
    expect(text.starts_with("This file is a merged representation"), "xml preamble")
    expect(
        text.contains_substring(
            "<directory_structure>\na&b<c>\"d.txt\nblob.bin\ndocs/\n  README.md\nplain.txt\nsrc/\n  main.mt\n</directory_structure>\n"
        ),
        "xml tree",
    )
    expect(
        text.contains_substring("<file path=\"a&amp;b&lt;c&gt;&quot;d.txt\">\nx\n</file>\n"),
        "the path attribute is escaped",
    )
    expect(
        text.contains_substring("<file path=\"src/main.mt\">\nfunction main() -> int:\n    return 0\n</file>\n"),
        "xml file block",
    )
    expect(
        text.contains_substring("<file path=\"plain.txt\">\nno newline at end\n</file>\n"),
        "a missing final newline is added",
    )
    expect(not text.contains_substring("<file path=\"blob.bin\">"), "a non-text file has no block")
    expect(text.ends_with("</files>\n"), "xml closing")

    var markdown = render_to_text(root.as_str(), ref_of(selection), output.Style.markdown)
    defer: markdown.release()
    let md = markdown.as_str()
    expect(md.contains_substring("# Directory Structure\n```\na&b<c>\"d.txt\nblob.bin\n"), "markdown tree")
    expect(
        md.contains_substring("## File: docs/README.md\n````md\n# Title\n```mt\ncode\n```\n````\n"),
        "the fence outgrows the file's own",
    )
    expect(
        md.contains_substring("## File: src/main.mt\n```mt\nfunction main() -> int:\n    return 0\n```\n"),
        "markdown file block",
    )
    expect(
        md.contains_substring("## File: plain.txt\n```text\nno newline at end\n```\n"),
        "the tag comes from the extension",
    )
