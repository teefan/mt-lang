## In-language tests for `mtc new` / `mtc init` scaffold generation.

import std.env as env
import std.fs as fs
import std.libuv as libuv
import std.path as path_ops
import std.string as string

import mtc.main.scaffold_cli as scaffold
import mtc.packages.manifest as manifest


function make_temp(prefix: str) -> string.String:
    return fs.create_temporary_directory_in_system_temp(prefix).expect("temp directory")


function remove_temp(dir: ref[string.String]) -> void:
    match fs.remove_tree(dir.as_str()):
        Result.success:
            pass
        Result.failure as failure:
            var error = failure.error
            error.release()
    dir.release()


function write_file(path: str, content: str) -> void:
    fs.write_text(path, content).expect("write fixture")


function read_file_text(path: str) -> string.String:
    return fs.read_text(path).expect("read fixture")


@[test]
function test_scaffold_name_normalization() -> void:
    var valid = scaffold.normalize_project_identifier("MyHTTPServer2D").expect("acronym")
    defer: valid.release()
    expect_eq(valid.as_str(), "my_http_server2_d")

    var spaced = scaffold.normalize_project_identifier("my project").expect("space")
    defer: spaced.release()
    expect_eq(spaced.as_str(), "my_project")

    var quoted = scaffold.normalize_project_identifier("a\"b").expect("quote encoded")
    defer: quoted.release()
    expect_eq(quoted.as_str(), "a_b")

    var unicode_name = scaffold.normalize_project_identifier("café").expect("unicode")
    defer: unicode_name.release()
    expect(unicode_name.as_str().starts_with("caf_x"), unicode_name.as_str())

    match scaffold.normalize_project_identifier("3dgame"):
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("starts with a digit"))
        Result.success as payload:
            var value = payload.value
            value.release()
            expect(false, "digit-leading name should be rejected")

    match scaffold.normalize_project_identifier("match"):
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("reserved keyword"))
        Result.success as payload:
            var value = payload.value
            value.release()
            expect(false, "keyword name should be rejected")

    match scaffold.normalize_project_identifier("---"):
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("valid identifier"))
        Result.success as payload:
            var value = payload.value
            value.release()
            expect(false, "empty normalized name should be rejected")


@[test]
function test_scaffold_templates_generate_valid_packages() -> void:
    var root = make_temp("mt-scaffold-templates-")
    defer: remove_temp(ref_of(root))
    let templates = array[str, 5]("app", "empty", "lib", "cli", "game2d")
    var ti: ptr_uint = 0
    while ti < templates.as_span().len:
        let template = templates[ti]
        var relative = string.String.from_str("proj_")
        defer: relative.release()
        relative.append(template)
        var target = path_ops.join(root.as_str(), relative.as_str())
        defer: target.release()
        let command_args = array[str, 4]("new", target.as_str(), "--template", template)
        let status = scaffold.scaffold_command(command_args.as_span())
        expect(status == 0, "scaffold failed for template")

        var manifest_path = path_ops.join(target.as_str(), "package.toml")
        defer: manifest_path.release()
        expect(fs.is_file(manifest_path.as_str()), "missing package.toml")
        var loaded = manifest.load(target.as_str()).expect("manifest")
        defer: loaded.release()
        expect_eq(loaded.package_name.as_str(), relative.as_str())

        var main_path = path_ops.join(target.as_str(), "src/main.mt")
        if not fs.is_file(main_path.as_str()):
            main_path.release()
            var module_path = path_ops.join(target.as_str(), "src/")
            defer: module_path.release()
            module_path.append(relative.as_str())
            module_path.append(".mt")
            expect(fs.is_file(module_path.as_str()), "missing library module")
            var test_path = path_ops.join(target.as_str(), "tests/")
            test_path.append(relative.as_str())
            test_path.append("_test.mt")
            defer: test_path.release()
            expect(fs.is_file(test_path.as_str()), "missing library test")
            var test_text = read_file_text(test_path.as_str())
            defer: test_text.release()
            expect(test_text.as_str().contains_substring("import proj_lib"))
        else:
            # lib only path was handled above; others have main.mt
            if template == "lib":
                expect(false, "lib template should not create src/main.mt")
            main_path.release()
        ti += 1
    var gitignore_path = path_ops.join(root.as_str(), "proj_app/.gitignore")
    defer: gitignore_path.release()
    expect(fs.is_file(gitignore_path.as_str()), "missing .gitignore")


@[test]
function test_scaffold_refuses_nonempty_and_invalid_arguments() -> void:
    var root = make_temp("mt-scaffold-refuse-")
    defer: remove_temp(ref_of(root))
    var occupied = path_ops.join(root.as_str(), "occupied")
    defer: occupied.release()
    fs.create_directories(occupied.as_str()).expect("occupied")
    var sentinel = path_ops.join(occupied.as_str(), "keep.txt")
    defer: sentinel.release()
    write_file(sentinel.as_str(), "sentinel")
    let refused_args = array[str, 2]("new", occupied.as_str())
    expect(scaffold.scaffold_command(refused_args.as_span()) == 1)
    var sentinel_text = read_file_text(sentinel.as_str())
    defer: sentinel_text.release()
    expect_eq(sentinel_text.as_str(), "sentinel")
    var occupied_manifest = path_ops.join(occupied.as_str(), "package.toml")
    defer: occupied_manifest.release()
    expect(not fs.exists(occupied_manifest.as_str()))

    var unknown_target = path_ops.join(root.as_str(), "unknown_tmpl")
    defer: unknown_target.release()
    let unknown_args = array[str, 4]("new", unknown_target.as_str(), "--template", "nope")
    expect(scaffold.scaffold_command(unknown_args.as_span()) == 1)
    expect(not fs.exists(unknown_target.as_str()))

    var bad_name_target = path_ops.join(root.as_str(), "3dgame")
    defer: bad_name_target.release()
    let bad_name_args = array[str, 2]("new", bad_name_target.as_str())
    expect(scaffold.scaffold_command(bad_name_args.as_span()) == 1)
    expect(not fs.exists(bad_name_target.as_str()))

    var flag_args = array[str, 2]("new", "--unknown-template")
    expect(scaffold.scaffold_command(flag_args.as_span()) == 1)


@[test]
function test_scaffold_init_preserves_sentinel_and_collisions() -> void:
    var root = make_temp("mt-scaffold-init-")
    defer: remove_temp(ref_of(root))
    var original_cwd = fs.current_directory().expect("cwd")
    defer:
        let _ = libuv.chdir(original_cwd.as_str())
        original_cwd.release()
    let _ = libuv.chdir(root.as_str())
    var sentinel_path = path_ops.join(root.as_str(), "keep.txt")
    defer: sentinel_path.release()
    write_file(sentinel_path.as_str(), "keep")
    let init_args = array[str, 1]("init")
    expect(scaffold.init_command(init_args.as_span()) == 0)
    var manifest_path = path_ops.join(root.as_str(), "package.toml")
    defer: manifest_path.release()
    expect(fs.is_file(manifest_path.as_str()), "init did not create package.toml")
    var sentinel_text = read_file_text(sentinel_path.as_str())
    defer: sentinel_text.release()
    expect_eq(sentinel_text.as_str(), "keep")
    var init_name = path_ops.basename(root.as_str())
    var expected_name = scaffold.normalize_project_identifier(init_name).expect("normalized cwd")
    defer: expected_name.release()
    var loaded = manifest.load(root.as_str()).expect("manifest")
    defer: loaded.release()
    expect_eq(loaded.package_name.as_str(), expected_name.as_str())

    # A second init sees the colliding files and refuses without changes.
    expect(scaffold.init_command(init_args.as_span()) == 1)


@[test]
function test_scaffold_injected_failure_rolls_back_only_new_files() -> void:
    var root = make_temp("mt-scaffold-rollback-")
    defer: remove_temp(ref_of(root))
    env.set("MTC_SCAFFOLD_FAIL_AFTER", "1", 1)
    var target = path_ops.join(root.as_str(), "new_fail")
    defer: target.release()
    let new_args = array[str, 2]("new", target.as_str())
    expect(scaffold.scaffold_command(new_args.as_span()) == 1)
    expect(not fs.exists(target.as_str()), "failed new left target behind")

    var existing = path_ops.join(root.as_str(), "existing")
    defer: existing.release()
    fs.create_directories(existing.as_str()).expect("existing")
    var sentinel = path_ops.join(existing.as_str(), "keep.txt")
    defer: sentinel.release()
    write_file(sentinel.as_str(), "sentinel")
    var original_cwd = fs.current_directory().expect("cwd")
    defer:
        let _ = libuv.chdir(original_cwd.as_str())
        original_cwd.release()
    let _ = libuv.chdir(existing.as_str())
    let init_args = array[str, 1]("init")
    expect(scaffold.init_command(init_args.as_span()) == 1)
    let _ = libuv.chdir(original_cwd.as_str())
    var sentinel_text = read_file_text(sentinel.as_str())
    defer: sentinel_text.release()
    expect_eq(sentinel_text.as_str(), "sentinel")
    var manifest_path = path_ops.join(existing.as_str(), "package.toml")
    defer: manifest_path.release()
    expect(not fs.exists(manifest_path.as_str()), "rollback left package.toml")
    let _ = env.remove("MTC_SCAFFOLD_FAIL_AFTER")
