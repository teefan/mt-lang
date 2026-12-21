# In-language tests for the package subsystem (`lib/milk_tea/packages/*`):
# manifest parsing, the dependency graph, and deterministic lockfiles.
# Run with: mtc test projects/mtc/test/packages_test.mt

import std.fs as fs
import std.path as path_ops
import std.str
import std.string as string
import std.vec as vec

import mtc.packages.graph as graph
import mtc.packages.lock as lock
import mtc.packages.manifest as manifest
import mtc.packages.source as source


function make_temp(prefix: str) -> string.String:
    return fs.create_temporary_directory_in_system_temp(prefix).expect("temp directory")


function write_file(path: str, content: str) -> void:
    fs.write_text(path, content).expect("write fixture")


function remove_temp(dir: ref[string.String]) -> void:
    match fs.remove_tree(dir.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
    dir.release()


@[test]
function test_manifest_default_name_and_source_root() -> void:
    var dir = make_temp("mt-pkg-manifest-")
    defer: remove_temp(ref_of(dir))
    var src = path_ops.join(dir.as_str(), "src")
    fs.create_directories(src.as_str()).expect("src")
    src.release()
    var main_file = path_ops.join(dir.as_str(), "src/main.mt")
    write_file(main_file.as_str(), "function main() -> int:\n    return 0\n")
    main_file.release()
    var toml = path_ops.join(dir.as_str(), "package.toml")
    write_file(toml.as_str(), "[package]\nversion = \"0.1.0\"\n\n[build]\nentry = \"src/main.mt\"\n")
    toml.release()

    var loaded = manifest.load(dir.as_str()).expect("manifest")
    defer: loaded.release()
    expect(loaded.package_kind == manifest.PackageKind.application)
    expect(loaded.package_version.is_some())
    let source_root = loaded.source_root.as_str()
    var expected = path_ops.join(dir.as_str(), "src")
    defer: expected.release()
    expect(source_root.equal(expected.as_str()))


@[test]
function test_manifest_parses_registry_and_path_dependencies() -> void:
    var dir = make_temp("mt-pkg-deps-")
    defer: remove_temp(ref_of(dir))
    var src = path_ops.join(dir.as_str(), "src")
    fs.create_directories(src.as_str()).expect("src")
    src.release()
    var main_file = path_ops.join(dir.as_str(), "src/main.mt")
    write_file(main_file.as_str(), "function main() -> int:\n    return 0\n")
    main_file.release()
    var lib = path_ops.join(dir.as_str(), "../lib")
    fs.create_directories(lib.as_str()).expect("lib")
    lib.release()

    var toml = path_ops.join(dir.as_str(), "package.toml")
    write_file(
        toml.as_str(),
        "[package]\nname = \"demo\"\nsource_root = \"src\"\n\n[dependencies]\n\"ui\" = \"1.2.3\"\nlib = { path = \"../lib\", version = \">=1.0.0\" }\n",
    )
    toml.release()

    var loaded = manifest.load(dir.as_str()).expect("manifest")
    defer: loaded.release()
    expect(loaded.dependencies.len() == 2)
    let first = loaded.dependencies.get(0) else:
        expect(false, "first dependency")
        return
    expect(unsafe: read(first).registry())
    expect(unsafe: read(first).exact_registry_version())
    let second = loaded.dependencies.get(1) else:
        expect(false, "second dependency")
        return
    expect(unsafe: read(second).path_dependency())
    expect(not unsafe: read(second).registry())


@[test]
function test_manifest_rejects_conflicting_git_and_version() -> void:
    var dir = make_temp("mt-pkg-bad-")
    defer: remove_temp(ref_of(dir))
    var toml = path_ops.join(dir.as_str(), "package.toml")
    write_file(
        toml.as_str(),
        "[package]\nname = \"demo\"\nsource_root = \".\"\n\n[dependencies]\nlib = { git = \"https://example.com/lib.git\", rev = \"deadbeef\", version = \"1.0.0\" }\n",
    )
    toml.release()

    match manifest.load(dir.as_str()):
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("cannot combine version with git resolution"))
        Result.success as payload:
            var loaded = payload.value
            loaded.release()
            expect(false, "conflicting dependency should fail")


@[test]
function test_graph_tree_and_source_roots() -> void:
    var dir = make_temp("mt-pkg-graph-")
    defer: remove_temp(ref_of(dir))

    var lib = path_ops.join(dir.as_str(), "lib")
    var lib_src = path_ops.join(lib.as_str(), "src")
    fs.create_directories(lib_src.as_str()).expect("lib src")
    lib_src.release()
    var lib_main = path_ops.join(lib.as_str(), "src/lib.mt")
    write_file(lib_main.as_str(), "public function twice(x: int) -> int:\n    return x * 2\n")
    lib_main.release()
    var lib_toml = path_ops.join(lib.as_str(), "package.toml")
    write_file(
        lib_toml.as_str(),
        "[package]\nname = \"demo.lib\"\nversion = \"1.0.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    lib_toml.release()
    lib.release()

    var app = path_ops.join(dir.as_str(), "app")
    var app_src = path_ops.join(app.as_str(), "src")
    fs.create_directories(app_src.as_str()).expect("app src")
    app_src.release()
    var app_main = path_ops.join(app.as_str(), "src/main.mt")
    write_file(app_main.as_str(), "function main() -> int:\n    return 0\n")
    app_main.release()
    var app_toml = path_ops.join(app.as_str(), "package.toml")
    write_file(
        app_toml.as_str(),
        "[package]\nname = \"demo.app\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\n\n[dependencies]\n\"demo.lib\" = { path = \"../lib\" }\n",
    )
    app_toml.release()

    var resolver = source.create_resolver(source.ResolutionMode.materialize)
    defer: resolver.release()
    var loaded = graph.load(app.as_str(), ref_of(resolver)).expect("graph")
    defer: loaded.release()

    var tree = graph.tree_text(ref_of(loaded))
    defer: tree.release()
    expect(tree.as_str().starts_with("demo.app"))
    expect(tree.as_str().contains_substring("demo.lib"))

    var roots = graph.source_roots(ref_of(loaded))
    defer: source.release_strings(ref_of(roots))
    expect(roots.len() == 2)
    app.release()


@[test]
function test_lock_round_trip_and_check() -> void:
    var dir = make_temp("mt-pkg-lock-")
    defer: remove_temp(ref_of(dir))
    var src = path_ops.join(dir.as_str(), "src")
    fs.create_directories(src.as_str()).expect("src")
    src.release()
    var main_file = path_ops.join(dir.as_str(), "src/main.mt")
    write_file(main_file.as_str(), "function main() -> int:\n    return 0\n")
    main_file.release()
    var toml = path_ops.join(dir.as_str(), "package.toml")
    write_file(
        toml.as_str(),
        "[package]\nname = \"demo\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\n",
    )
    toml.release()

    var resolver = source.create_resolver(source.ResolutionMode.materialize)
    defer: resolver.release()
    var lock_path = lock.write(dir.as_str(), ref_of(resolver)).expect("write lock")
    defer: lock_path.release()

    var first_content = fs.read_text(lock_path.as_str()).expect("read lock")
    defer: first_content.release()
    expect(first_content.as_str().starts_with("schema_version = 3\nroot_package = \"demo\"\n"))

    var check = lock.check(dir.as_str(), ref_of(resolver)).expect("check lock")
    defer: check.release()
    expect(check.current())

    var locked_graph = lock.load_graph(dir.as_str(), ref_of(resolver)).expect("locked graph")
    defer: locked_graph.release()
    expect(graph.node_count(ref_of(locked_graph)) == 1)


@[test]
function test_manifest_resolves_ancestor_for_directory_operand() -> void:
    var dir = make_temp("mt-pkg-ancestor-")
    defer: remove_temp(ref_of(dir))
    var toml = path_ops.join(dir.as_str(), "package.toml")
    write_file(
        toml.as_str(),
        "[package]\nname = \"demo\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n",
    )
    toml.release()
    var tests_dir = path_ops.join(dir.as_str(), "tests")
    fs.create_directories(tests_dir.as_str()).expect("tests dir")

    var location = manifest.resolve_manifest_path(tests_dir.as_str()).expect("ancestor manifest")
    defer: location.manifest_path.release()
    defer: location.root_dir.release()
    var expected_manifest = path_ops.join(dir.as_str(), "package.toml")
    defer: expected_manifest.release()
    expect(location.manifest_path.as_str().equal(expected_manifest.as_str()))
    expect(location.root_dir.as_str().equal(dir.as_str()))
    tests_dir.release()


function write_nested_file(root: str, relative: str, content: str) -> void:
    var path = path_ops.join(root, relative)
    defer: path.release()
    let parent = path_ops.dirname(path.as_str())
    if parent.len > 0:
        fs.create_directories(parent).expect("fixture parent")
    fs.write_text(path.as_str(), content).expect("write fixture")


function write_lock_project(root: str, label: str) -> void:
    write_nested_file(
        root,
        "package.toml",
        "[package]\nname = \"demo\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\n\n[dependencies]\nlogic = { path = \"packages/logic\", version = \"0.1.0\" }\n",
    )
    write_nested_file(
        root,
        "src/main.mt",
        "import logic\n\nfunction main() -> int:\n    return 0\n",
    )
    write_nested_file(
        root,
        "packages/logic/package.toml",
        "[package]\nname = \"logic\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n\n[dependencies]\ncommon = { path = \"../common\" }\n",
    )
    var logic_source = string.String.create()
    defer: logic_source.release()
    logic_source.append("public function label() -> str:\n    return \"")
    logic_source.append(label)
    logic_source.append("\"\n")
    write_nested_file(root, "packages/logic/src/logic.mt", logic_source.as_str())
    write_nested_file(
        root,
        "packages/common/package.toml",
        "[package]\nname = \"common\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_nested_file(root, "packages/common/src/common.mt", "public function value() -> int:\n    return 1\n")


function roots_contain(roots: ref[vec.Vec[string.String]], candidate: str) -> bool:
    var i: ptr_uint = 0
    while i < roots.len():
        let entry = roots.get(i) else:
            break
        if unsafe: read(entry).as_str().equal(candidate):
            return true
        i += 1
    return false


@[test]
function test_lock_paths_are_portable_and_identical_across_directories() -> void:
    var dir_a = make_temp("mt-pkg-portable-a-")
    defer: remove_temp(ref_of(dir_a))
    var dir_b = make_temp("mt-pkg-portable-b-")
    defer: remove_temp(ref_of(dir_b))
    write_lock_project(dir_a.as_str(), "FIRST")
    write_lock_project(dir_b.as_str(), "FIRST")

    var resolver = source.create_resolver(source.ResolutionMode.materialize)
    defer: resolver.release()

    var rendered_a = lock.render(dir_a.as_str(), ref_of(resolver)).expect("render a")
    defer: rendered_a.release()
    var rendered_b = lock.render(dir_b.as_str(), ref_of(resolver)).expect("render b")
    defer: rendered_b.release()
    expect_eq(rendered_a.as_str(), rendered_b.as_str())
    expect(rendered_a.as_str().contains_substring("source_path = \"packages/logic\""))
    expect(rendered_a.as_str().contains_substring("source_path = \"packages/common\""))
    expect(not rendered_a.as_str().contains_substring(dir_a.as_str()))


@[test]
function test_moved_checkout_uses_its_own_local_dependencies() -> void:
    var dir_a = make_temp("mt-pkg-moved-a-")
    var dir_moved = make_temp("mt-pkg-moved-b-")
    defer: remove_temp(ref_of(dir_moved))
    write_lock_project(dir_a.as_str(), "FIRST")
    var resolver = source.create_resolver(source.ResolutionMode.materialize)
    defer: resolver.release()
    var lock_path = lock.write(dir_a.as_str(), ref_of(resolver)).expect("write lock")
    defer: lock_path.release()

    fs.remove_tree(dir_moved.as_str()).expect("clear moved target")
    fs.copy_entry(dir_a.as_str(), dir_moved.as_str()).expect("copy checkout")
    remove_temp(ref_of(dir_a))

    var check = lock.check(dir_moved.as_str(), ref_of(resolver)).expect("check moved lock")
    defer: check.release()
    expect(check.current())

    var loaded = lock.load_graph(dir_moved.as_str(), ref_of(resolver)).expect("moved locked graph")
    defer: loaded.release()
    var roots = graph.source_roots(ref_of(loaded))
    defer: source.release_strings(ref_of(roots))
    var expected_logic = path_ops.join(dir_moved.as_str(), "packages/logic/src")
    defer: expected_logic.release()
    expect(roots_contain(ref_of(roots), expected_logic.as_str()))


@[test]
function test_simultaneous_clones_are_isolated() -> void:
    var clone_one = make_temp("mt-pkg-clone-one-")
    defer: remove_temp(ref_of(clone_one))
    var clone_two = make_temp("mt-pkg-clone-two-")
    defer: remove_temp(ref_of(clone_two))
    write_lock_project(clone_one.as_str(), "FIRST")
    write_lock_project(clone_two.as_str(), "SECOND")

    var resolver = source.create_resolver(source.ResolutionMode.materialize)
    defer: resolver.release()
    var lock_one = lock.write(clone_one.as_str(), ref_of(resolver)).expect("lock one")
    defer: lock_one.release()
    var lock_two = lock.write(clone_two.as_str(), ref_of(resolver)).expect("lock two")
    defer: lock_two.release()
    var text_one = fs.read_text(lock_one.as_str()).expect("read lock one")
    defer: text_one.release()
    var text_two = fs.read_text(lock_two.as_str()).expect("read lock two")
    defer: text_two.release()
    expect_eq(text_one.as_str(), text_two.as_str())

    var loaded_one = lock.load_graph(clone_one.as_str(), ref_of(resolver)).expect("locked graph one")
    defer: loaded_one.release()
    var roots_one = graph.source_roots(ref_of(loaded_one))
    defer: source.release_strings(ref_of(roots_one))
    var expected_one = path_ops.join(clone_one.as_str(), "packages/logic/src")
    defer: expected_one.release()
    expect(roots_contain(ref_of(roots_one), expected_one.as_str()))

    var loaded_two = lock.load_graph(clone_two.as_str(), ref_of(resolver)).expect("locked graph two")
    defer: loaded_two.release()
    var roots_two = graph.source_roots(ref_of(loaded_two))
    defer: source.release_strings(ref_of(roots_two))
    var expected_two = path_ops.join(clone_two.as_str(), "packages/logic/src")
    defer: expected_two.release()
    expect(roots_contain(ref_of(roots_two), expected_two.as_str()))
    expect(not roots_contain(ref_of(roots_two), expected_one.as_str()))


@[test]
function test_legacy_lock_schema_requires_migration_and_frozen_never_rewrites() -> void:
    var dir = make_temp("mt-pkg-legacy-")
    defer: remove_temp(ref_of(dir))
    write_lock_project(dir.as_str(), "FIRST")
    var resolver = source.create_resolver(source.ResolutionMode.materialize)
    defer: resolver.release()
    var lock_path = lock.write(dir.as_str(), ref_of(resolver)).expect("write lock")
    defer: lock_path.release()

    var original = fs.read_text(lock_path.as_str()).expect("read lock")
    defer: original.release()
    var legacy = original.replace("schema_version = 3", "schema_version = 2")
    defer: legacy.release()
    fs.write_text(lock_path.as_str(), legacy.as_str()).expect("write legacy lock")

    match lock.check(dir.as_str(), ref_of(resolver)):
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("legacy package.lock schema version 2"), message.as_str())
            expect(message.as_str().contains_substring("mtc deps lock"), message.as_str())
        Result.success:
            expect(false, "legacy schema 2 lock should be rejected")

    match lock.load_graph(dir.as_str(), ref_of(resolver)):
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("mtc deps lock"), message.as_str())
        Result.success as payload:
            var loaded = payload.value
            loaded.release()
            expect(false, "legacy schema 2 graph should be rejected")

    match lock.ensure_current(dir.as_str(), false):
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("mtc deps lock"), message.as_str())
        Result.success:
            expect(false, "frozen check should reject a legacy lock")

    var after_frozen = fs.read_text(lock_path.as_str()).expect("read lock after frozen")
    defer: after_frozen.release()
    expect_eq(after_frozen.as_str(), legacy.as_str())

    var regenerated = lock.write(dir.as_str(), ref_of(resolver)).expect("regenerate lock")
    defer: regenerated.release()
    var regenerated_text = fs.read_text(regenerated.as_str()).expect("read regenerated lock")
    defer: regenerated_text.release()
    expect_eq(regenerated_text.as_str(), original.as_str())
    var check = lock.check(dir.as_str(), ref_of(resolver)).expect("check regenerated lock")
    defer: check.release()
    expect(check.current())


@[test]
function test_manifest_change_invalidates_frozen_lock_without_rewriting() -> void:
    var dir = make_temp("mt-pkg-stale-")
    defer: remove_temp(ref_of(dir))
    write_lock_project(dir.as_str(), "FIRST")
    var resolver = source.create_resolver(source.ResolutionMode.materialize)
    defer: resolver.release()
    var lock_path = lock.write(dir.as_str(), ref_of(resolver)).expect("write lock")
    defer: lock_path.release()
    var before = fs.read_text(lock_path.as_str()).expect("read lock")
    defer: before.release()

    var manifest_path = path_ops.join(dir.as_str(), "package.toml")
    defer: manifest_path.release()
    var manifest_text = fs.read_text(manifest_path.as_str()).expect("read manifest")
    var bumped = manifest_text.replace(
        "name = \"demo\"\nversion = \"0.1.0\"",
        "name = \"demo\"\nversion = \"0.1.1\"",
    )
    manifest_text.release()
    defer: bumped.release()
    fs.write_text(manifest_path.as_str(), bumped.as_str()).expect("write manifest")

    var check = lock.check(dir.as_str(), ref_of(resolver)).expect("check stale lock")
    defer: check.release()
    expect(not check.current())

    match lock.ensure_current(dir.as_str(), false):
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("out of date"), message.as_str())
        Result.success:
            expect(false, "frozen check should report a stale lock")

    var after = fs.read_text(lock_path.as_str()).expect("read lock after failure")
    defer: after.release()
    expect_eq(after.as_str(), before.as_str())


@[test]
function test_absolute_external_path_dependency_stays_absolute() -> void:
    var ext_root = make_temp("mt-pkg-absolute-ext-")
    defer: remove_temp(ref_of(ext_root))
    var app_root = make_temp("mt-pkg-absolute-app-")
    defer: remove_temp(ref_of(app_root))

    write_nested_file(
        ext_root.as_str(),
        "package.toml",
        "[package]\nname = \"extlib\"\nversion = \"0.1.0\"\nkind = \"library\"\nsource_root = \"src\"\n",
    )
    write_nested_file(ext_root.as_str(), "src/extlib.mt", "public function value() -> int:\n    return 7\n")
    var ext_path = path_ops.join(ext_root.as_str(), "src")
    defer: ext_path.release()

    var manifest = string.String.create()
    defer: manifest.release()
    manifest.append("[package]\nname = \"demo\"\nversion = \"0.2.0\"\nsource_root = \"src\"\n\n[build]\nentry = \"src/main.mt\"\n\n[dependencies]\nextlib = { path = \"")
    manifest.append(ext_root.as_str())
    manifest.append("\" }\n")
    write_nested_file(app_root.as_str(), "package.toml", manifest.as_str())
    write_nested_file(
        app_root.as_str(),
        "src/main.mt",
        "import extlib\n\nfunction main() -> int:\n    return 0\n",
    )

    var resolver = source.create_resolver(source.ResolutionMode.materialize)
    defer: resolver.release()
    var rendered = lock.render(app_root.as_str(), ref_of(resolver)).expect("render absolute")
    defer: rendered.release()
    expect(rendered.as_str().contains_substring("source_path = \""))
    expect(rendered.as_str().contains_substring(ext_root.as_str()))

    var lock_path = lock.write(app_root.as_str(), ref_of(resolver)).expect("write absolute lock")
    defer: lock_path.release()
    var check = lock.check(app_root.as_str(), ref_of(resolver)).expect("check absolute lock")
    defer: check.release()
    expect(check.current())
    var loaded = lock.load_graph(app_root.as_str(), ref_of(resolver)).expect("absolute locked graph")
    defer: loaded.release()
    var roots = graph.source_roots(ref_of(loaded))
    defer: source.release_strings(ref_of(roots))
    expect(roots_contain(ref_of(roots), ext_path.as_str()))


@[test]
function test_remote_source_lock_attributes_preserve_pins() -> void:
    var git_identity = source.identity_git("https://example.com/lib.git", "deadbeef", Option[str].none).expect("git")
    defer: git_identity.release()
    var git_attributes = source.identity_lock_attributes(git_identity, "/some/project")
    defer: source.release_lock_attributes(ref_of(git_attributes))
    var saw_url = false
    var saw_rev = false
    var gi: ptr_uint = 0
    while gi < git_attributes.len():
        let entry = git_attributes.get(gi) else:
            break
        unsafe:
            if (
                read(entry).key.as_str().equal("git_url")
                and read(entry).value.as_str().equal("https://example.com/lib.git")
            ):
                saw_url = true
            if read(entry).key.as_str().equal("git_rev") and read(entry).value.as_str().equal("deadbeef"):
                saw_rev = true
        gi += 1
    expect(saw_url)
    expect(saw_rev)

    var registry_identity = source.identity_registry("demo.lib", "1.2.3").expect("registry")
    defer: registry_identity.release()
    var registry_attributes = source.identity_lock_attributes(registry_identity, "/some/project")
    defer: source.release_lock_attributes(ref_of(registry_attributes))
    var saw_name = false
    var saw_version = false
    var ri: ptr_uint = 0
    while ri < registry_attributes.len():
        let entry = registry_attributes.get(ri) else:
            break
        unsafe:
            if read(entry).key.as_str().equal("registry_package") and read(entry).value.as_str().equal("demo.lib"):
                saw_name = true
            if read(entry).key.as_str().equal("registry_version") and read(entry).value.as_str().equal("1.2.3"):
                saw_version = true
        ri += 1
    expect(saw_name)
    expect(saw_version)
