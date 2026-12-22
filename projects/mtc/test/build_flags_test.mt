## In-language tests for the build flag collectors.
## Run with: mtc test projects/mtc

import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.android_pack as android_pack
import mtc.build as build
import mtc.loader.module_loader as loader
import mtc.loader.package_manifest as package_manifest
import mtc.loader.path_resolver as resolver


function write_file(dir: str, name: str, content: str) -> bool:
    var path = path_ops.join(dir, name)
    defer: path.release()

    match fs.create_directories(path_ops.dirname(path.as_str())):
        Result.failure as f:
            var e = f.error
            e.release()
            return false
        Result.success:
            pass

    match fs.write_text(path.as_str(), content):
        Result.failure as f:
            var e = f.error
            e.release()
            return false
        Result.success:
            return true


function release_flags(owned_flags: ref[vec.Vec[string.String]]) -> void:
    var i: ptr_uint = 0
    while i < owned_flags.len():
        let flag_ptr = owned_flags.get(i) else:
            break
        unsafe:
            read(flag_ptr).release()
        i += 1
    owned_flags.release()


@[test]
function test_compiler_flags_split_compile_and_link() -> void:
    ## `compiler_flag` used to be parsed and stored but never read.  A compile
    ## flag must reach every unit; `-L`/`-l`/`-Wl,` must reach only the link.
    var root = fs.create_temporary_directory_in_system_temp("mtc_bf_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()

    let lib_source = <<-SRC
        external

        compiler_flag "-DMT_PROBE=1"
        compiler_flag "-L/tmp/probe-lib"
        compiler_flag "-Wl,-rpath,/tmp/probe-lib"
    SRC
    let main_source = <<-SRC
        import lib as c

        function main() -> int:
            return 0
    SRC
    if not write_file(root.as_str(), "lib.mt", lib_source):
        expect(false, "write lib")
        return
    if not write_file(root.as_str(), "main.mt", main_source):
        expect(false, "write main")
        return

    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    let roots = array[str, 1](root.as_str())
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()

    var compile_flags = vec.Vec[string.String].create()
    defer: release_flags(ref_of(compile_flags))
    var link_flags = vec.Vec[string.String].create()
    defer: release_flags(ref_of(link_flags))
    build.collect_compiler_flags(program, ref_of(compile_flags), ref_of(link_flags))

    expect_eq(int<-compile_flags.len(), 1)
    expect_eq(int<-link_flags.len(), 2)
    let compile_ptr = compile_flags.get(0) else:
        expect(false, "missing compile flag")
        return
    expect_eq(unsafe: read(compile_ptr).as_str(), "-DMT_PROBE=1")
    let link_ptr = link_flags.get(0) else:
        expect(false, "missing link flag")
        return
    expect_eq(unsafe: read(link_ptr).as_str(), "-L/tmp/probe-lib")


@[test]
function test_header_fingerprint_tracks_local_header_content() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_header_fp_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()

    let lib_source = <<-SRC
        external

        include "probe.h"
    SRC
    let main_source = <<-SRC
        import lib as c

        function main() -> int:
            return 0
    SRC
    if not write_file(root.as_str(), "probe.h", "typedef int probe_t;\n"):
        expect(false, "write header")
        return
    if not write_file(root.as_str(), "lib.mt", lib_source):
        expect(false, "write lib")
        return
    if not write_file(root.as_str(), "main.mt", main_source):
        expect(false, "write main")
        return

    var main_path = path_ops.join(root.as_str(), "main.mt")
    defer: main_path.release()
    let roots = array[str, 1](root.as_str())
    var program = loader.check_program(main_path.as_str(), roots.as_span(), resolver.Platform.linux)
    defer: program.release()
    expect_eq(int<-program.diagnostic_count(), 0)

    var before = build.program_header_fingerprint(program, roots.as_span(), resolver.Platform.linux, 28, "arm64-v8a")
    defer: before.release()
    expect(before.as_str().contains_substring("header:probe.h="), "fingerprint names the local header")
    expect(not before.as_str().contains_substring("header:probe.h=missing"), "local header resolved")

    if not write_file(root.as_str(), "probe.h", "typedef long probe_t;\n"):
        expect(false, "rewrite header")
        return
    var after = build.program_header_fingerprint(program, roots.as_span(), resolver.Platform.linux, 28, "arm64-v8a")
    defer: after.release()
    expect(not before.as_str().equal(after.as_str()), "header content changes the fingerprint")


@[test]
function test_package_manifest_parses_native_freestanding_fields() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_native_pkg_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()

    if not write_file(root.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n"):
        expect(false, "write main")
        return
    if not write_file(root.as_str(), "boot.S", ".text\n"):
        expect(false, "write boot.S")
        return
    if not write_file(root.as_str(), "shim.c", "void shim(void) {}\n"):
        expect(false, "write shim.c")
        return
    if not write_file(root.as_str(), "linker.ld", "ENTRY(_start)\n"):
        expect(false, "write linker.ld")
        return
    let manifest_text = <<-SRC
        [package]
        name = "native_pkg"
        source_root = "src"

        [build]
        entry = "src/main.mt"
        freestanding = true
        target = "x86_64-unknown-none"
        linker_script = "linker.ld"
        sources = ["boot.S", "shim.c"]
        compiler_flags = ["-mno-red-zone", "-Wl,--gc-sections"]
    SRC
    if not write_file(root.as_str(), "package.toml", manifest_text):
        expect(false, "write package.toml")
        return

    match package_manifest.load_package_for(root.as_str()):
        Result.success as loaded:
            match loaded.value:
                Option.some as package_opt:
                    var pkg = package_opt.value
                    defer: pkg.release()
                    expect(pkg.freestanding, "freestanding flag parsed")
                    match pkg.target:
                        Option.some as target_name:
                            expect_eq(target_name.value.as_str(), "x86_64-unknown-none")
                        Option.none:
                            expect(false, "target missing")
                    expect_eq(int<-pkg.sources.len(), 2)
                    expect_eq(int<-pkg.compiler_flags.len(), 2)
                    match pkg.linker_script:
                        Option.some as script:
                            var expected = path_ops.join(root.as_str(), "linker.ld")
                            defer: expected.release()
                            expect_eq(script.value.as_str(), expected.as_str())
                        Option.none:
                            expect(false, "linker script missing")
                    let flag_ptr = pkg.compiler_flags.get(0) else:
                        expect(false, "missing compiler flag")
                        return
                    expect_eq(unsafe: read(flag_ptr).as_str(), "-mno-red-zone")
                Option.none:
                    expect(false, "package did not load")
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(false, message.as_str())


@[test]
function test_package_manifest_parses_android_fields() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_android_pkg_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()

    if not write_file(root.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n"):
        expect(false, "write main")
        return
    let manifest_text = <<-SRC
        [package]
        name = "android_pkg"
        source_root = "src"

        [platform]
        default = "android"

        [build]
        entry = "src/main.mt"

        [android]
        package = "com.example.android_pkg"
        label = "Android Pkg"
        min_sdk = 26
        target_sdk = 36
        version_code = 5
        version_name = "1.5"
        abi = "arm64"
        activity = "native"
    SRC
    if not write_file(root.as_str(), "package.toml", manifest_text):
        expect(false, "write package.toml")
        return

    match package_manifest.load_package_for(root.as_str()):
        Result.success as loaded:
            match loaded.value:
                Option.some as package_opt:
                    var pkg = package_opt.value
                    defer: pkg.release()
                    expect_eq(pkg.platform, "android")
                    expect_eq(pkg.android_activity, "native")
                    expect_eq(pkg.android_min_sdk, 26)
                    expect_eq(pkg.android_target_sdk, 36)
                    expect_eq(pkg.android_version_code, 5)
                    match pkg.android_package:
                        Option.some as package_name:
                            expect_eq(package_name.value.as_str(), "com.example.android_pkg")
                        Option.none:
                            expect(false, "android package missing")
                    match pkg.android_label:
                        Option.some as label:
                            expect_eq(label.value.as_str(), "Android Pkg")
                        Option.none:
                            expect(false, "android label missing")
                    match pkg.android_version_name:
                        Option.some as version_name:
                            expect_eq(version_name.value.as_str(), "1.5")
                        Option.none:
                            expect(false, "android version_name missing")
                    expect_eq(int<-pkg.android_abis.len(), 1)
                    let abi_ptr = pkg.android_abis.get(0) else:
                        expect(false, "android abi missing")
                        return
                    expect_eq(unsafe: read(abi_ptr).as_str(), "arm64-v8a")
                    expect_eq(pkg.android_format, "apk")
                    expect_eq(pkg.android_orientation, "unspecified")
                Option.none:
                    expect(false, "package did not load")
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(false, message.as_str())


@[test]
function test_package_manifest_rejects_unknown_android_abi() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_bad_android_abi_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()

    if not write_file(root.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n"):
        expect(false, "write main")
        return
    let manifest_text = <<-SRC
        [package]
        name = "bad_android_abi"
        source_root = "src"

        [build]
        entry = "src/main.mt"

        [android]
        abi = "mips64"
    SRC
    if not write_file(root.as_str(), "package.toml", manifest_text):
        expect(false, "write package.toml")
        return

    match package_manifest.load_package_for(root.as_str()):
        Result.success:
            expect(false, "unknown android ABI should be rejected")
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("unknown android.abi mips64"))


@[test]
function test_package_manifest_parses_android_multi_abi_format_and_orientation() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_android_multi_abi_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()

    if not write_file(root.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n"):
        expect(false, "write main")
        return
    let manifest_text = <<-SRC
        [package]
        name = "android_multi_abi"
        source_root = "src"

        [build]
        entry = "src/main.mt"

        [android]
        package = "com.example.multi"
        abi = ["arm64", "x86-64", "arm64-v8a"]
        format = "aab"
        orientation = "landscape"
    SRC
    if not write_file(root.as_str(), "package.toml", manifest_text):
        expect(false, "write package.toml")
        return
    match package_manifest.load_package_for(root.as_str()):
        Result.success as loaded:
            match loaded.value:
                Option.some as package_opt:
                    var pkg = package_opt.value
                    defer: pkg.release()
                    expect_eq(pkg.android_format, "aab")
                    expect_eq(pkg.android_orientation, "landscape")
                    expect_eq(int<-pkg.android_abis.len(), 2)
                    let first = pkg.android_abis.get(0) else:
                        expect(false, "first ABI missing")
                        return
                    let second = pkg.android_abis.get(1) else:
                        expect(false, "second ABI missing")
                        return
                    expect_eq(unsafe: read(first).as_str(), "arm64-v8a")
                    expect_eq(unsafe: read(second).as_str(), "x86_64")
                Option.none:
                    expect(false, "package did not load")
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(false, message.as_str())

    let bad_format = <<-SRC
        [package]
        name = "android_multi_abi"
        source_root = "src"

        [build]
        entry = "src/main.mt"

        [android]
        format = "zip"
    SRC
    if not write_file(root.as_str(), "package.toml", bad_format):
        expect(false, "write bad format package.toml")
        return
    match package_manifest.load_package_for(root.as_str()):
        Result.success:
            expect(false, "invalid Android format should be rejected")
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("unknown android.format zip"))

    let bad_orientation = <<-SRC
        [package]
        name = "android_multi_abi"
        source_root = "src"

        [build]
        entry = "src/main.mt"

        [android]
        orientation = "diagonal"
    SRC
    if not write_file(root.as_str(), "package.toml", bad_orientation):
        expect(false, "write bad orientation package.toml")
        return
    match package_manifest.load_package_for(root.as_str()):
        Result.success:
            expect(false, "invalid Android orientation should be rejected")
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("unknown android.orientation diagonal"))

    let empty_abis = <<-SRC
        [package]
        name = "android_multi_abi"
        source_root = "src"

        [build]
        entry = "src/main.mt"

        [android]
        abi = []
    SRC
    if not write_file(root.as_str(), "package.toml", empty_abis):
        expect(false, "write empty abi package.toml")
        return
    match package_manifest.load_package_for(root.as_str()):
        Result.success:
            expect(false, "empty Android abi list should be rejected")
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("android.abi must contain at least one ABI"))


@[test]
function test_package_manifest_android_signing_and_permissions() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_android_signing_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()

    if not write_file(root.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n"):
        expect(false, "write main")
        return
    if not write_file(root.as_str(), "release.jks", "placeholder keystore\n"):
        expect(false, "write keystore")
        return
    let manifest_text = <<-SRC
        [package]
        name = "signed_android_pkg"
        source_root = "src"

        [build]
        entry = "src/main.mt"

        [android]
        signing = "release"
        keystore = "release.jks"
        key_alias = "release"
        keystore_password_env = "TEST_KS_PASS"
        key_password_env = "TEST_KEY_PASS"
        permissions = ["INTERNET", "CAMERA", "com.example.permission.SPECIAL"]
    SRC
    if not write_file(root.as_str(), "package.toml", manifest_text):
        expect(false, "write package.toml")
        return

    match package_manifest.load_package_for(root.as_str()):
        Result.success as loaded:
            match loaded.value:
                Option.some as package_opt:
                    var pkg = package_opt.value
                    defer: pkg.release()
                    expect_eq(pkg.android_signing, "release")
                    match pkg.android_keystore:
                        Option.some as keystore:
                            expect(keystore.value.as_str().ends_with("/release.jks"))
                            expect(fs.is_file(keystore.value.as_str()))
                        Option.none:
                            expect(false, "android keystore missing")
                    match pkg.android_key_alias:
                        Option.some as alias:
                            expect_eq(alias.value.as_str(), "release")
                        Option.none:
                            expect(false, "android key alias missing")
                    match pkg.android_keystore_password_env:
                        Option.some as env_name:
                            expect_eq(env_name.value.as_str(), "TEST_KS_PASS")
                        Option.none:
                            expect(false, "android keystore password env missing")
                    match pkg.android_key_password_env:
                        Option.some as env_name:
                            expect_eq(env_name.value.as_str(), "TEST_KEY_PASS")
                        Option.none:
                            expect(false, "android key password env missing")
                    expect_eq(int<-pkg.android_permissions.len(), 3)
                    let first = pkg.android_permissions.get(0) else:
                        expect(false, "first permission missing")
                        return
                    expect_eq(unsafe: read(first).as_str(), "android.permission.INTERNET")
                    let second = pkg.android_permissions.get(1) else:
                        expect(false, "second permission missing")
                        return
                    expect_eq(unsafe: read(second).as_str(), "android.permission.CAMERA")
                    let third = pkg.android_permissions.get(2) else:
                        expect(false, "third permission missing")
                        return
                    expect_eq(unsafe: read(third).as_str(), "com.example.permission.SPECIAL")
                Option.none:
                    expect(false, "package did not load")
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(false, message.as_str())


@[test]
function test_android_missing_release_keystore_validated_at_signing() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_android_missing_ks_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()

    if not write_file(root.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n"):
        expect(false, "write main")
        return
    let manifest_text = <<-SRC
        [package]
        name = "bad_signing"
        source_root = "src"

        [build]
        entry = "src/main.mt"

        [android]
        signing = "release"
        keystore = "missing.jks"
        key_alias = "release"
    SRC
    if not write_file(root.as_str(), "package.toml", manifest_text):
        expect(false, "write package.toml")
        return

    match package_manifest.load_package_for(root.as_str()):
        Result.success as loaded:
            match loaded.value:
                Option.some as package_opt:
                    var pkg = package_opt.value
                    defer: pkg.release()
                    let keystore = pkg.android_keystore else:
                        expect(false, "android keystore path missing")
                        return
                    var abis = vec.Vec[string.String].create()
                    abis.push(string.String.from_str("arm64-v8a"))
                    defer:
                        let item = abis.get(0) else:
                            fatal(c"missing test ABI")
                        unsafe: read(item).release()
                        abis.release()
                    let config = android_pack.PackageConfig(
                        package_name = "com.example.bad_signing",
                        label = "Bad Signing",
                        min_sdk = pkg.android_min_sdk,
                        target_sdk = pkg.android_target_sdk,
                        version_code = pkg.android_version_code,
                        version_name = "1.0",
                        abis = abis.as_span(),
                        format = "apk",
                        orientation = "unspecified",
                        activity = "console",
                        signing = pkg.android_signing,
                        keystore = keystore.as_str(),
                        key_alias = "release",
                        keystore_password_env = "MT_KS_ENV",
                        key_password_env = "MT_KEY_ENV",
                        permissions = span[string.String](),
                    )
                    match android_pack.validate_signing(config):
                        Result.success:
                            expect(false, "missing release keystore should fail signing validation")
                        Result.failure as failure:
                            var message = failure.error
                            defer: message.release()
                            expect(message.as_str().contains_substring("Android release keystore not found"))
                Option.none:
                    expect(false, "package did not load")
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(false, message.as_str())


@[test]
function test_android_version_comparison_and_default_package_names() -> void:
    expect(path_ops.compare_version_names("9.0.0", "36.0.0") < 0)
    expect(path_ops.compare_version_names("36.0.0", "9.0.0") > 0)
    expect(path_ops.compare_version_names("36.0.0", "36.0.0") == 0)
    expect(path_ops.compare_version_names("37.0.0", "36.0.1") > 0)
    expect(path_ops.compare_version_names("36.10.0", "36.9.9") > 0)

    var packaged = android_pack.default_package_name("My-App")
    defer: packaged.release()
    expect_eq(packaged.as_str(), "com.mtlang.my_app")
    var numeric = android_pack.default_package_name("123")
    defer: numeric.release()
    expect_eq(numeric.as_str(), "com.mtlang.app_123")
    var empty = android_pack.default_package_name("---")
    defer: empty.release()
    expect_eq(empty.as_str(), "com.mtlang.app")


@[test]
function test_package_manifest_rejects_invalid_android_package_and_permissions() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_bad_android_fields_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()

    if not write_file(root.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n"):
        expect(false, "write main")
        return
    let package_manifest_text = <<-SRC
        [package]
        name = "bad_android_fields"
        source_root = "src"

        [build]
        entry = "src/main.mt"

        [android]
        package = "bad-package"
    SRC
    if not write_file(root.as_str(), "package.toml", package_manifest_text):
        expect(false, "write package.toml")
        return
    match package_manifest.load_package_for(root.as_str()):
        Result.success:
            expect(false, "invalid Android package should be rejected")
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("invalid android.package bad-package"))

    let permission_manifest_text = <<-SRC
        [package]
        name = "bad_android_fields"
        source_root = "src"

        [build]
        entry = "src/main.mt"

        [android]
        package = "com.example.bad_fields"
        permissions = ["bad..permission"]
    SRC
    if not write_file(root.as_str(), "package.toml", permission_manifest_text):
        expect(false, "write invalid permission package.toml")
        return
    match package_manifest.load_package_for(root.as_str()):
        Result.success:
            expect(false, "invalid Android permission should be rejected")
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("invalid android.permissions entry bad..permission"))


@[test]
function test_android_assets_fingerprint_tracks_content() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_android_assets_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()
    if not write_file(root.as_str(), "assets/file.txt", "one\n"):
        expect(false, "write asset")
        return
    var assets_dir = path_ops.join(root.as_str(), "assets")
    defer: assets_dir.release()
    var assets = vec.Vec[string.String].create()
    defer:
        var index: ptr_uint = 0
        while index < assets.len():
            let item = assets.get(index) else:
                break
            unsafe: read(item).release()
            index += 1
        assets.release()
    assets.push(string.String.from_str(assets_dir.as_str()))
    var before = android_pack.assets_fingerprint(assets.as_span())
    defer: before.release()
    if not write_file(root.as_str(), "assets/file.txt", "two\n"):
        expect(false, "rewrite asset")
        return
    var after = android_pack.assets_fingerprint(assets.as_span())
    defer: after.release()
    expect(not before.as_str().equal(after.as_str()))


@[test]
function test_android_manifest_renders_permissions() -> void:
    var permissions = vec.Vec[string.String].create()
    defer:
        var pi: ptr_uint = 0
        while pi < permissions.len():
            let item = permissions.get(pi) else:
                break
            unsafe: read(item).release()
            pi += 1
        permissions.release()
    permissions.push(string.String.from_str("android.permission.INTERNET"))
    permissions.push(string.String.from_str("android.permission.CAMERA"))
    var abis = vec.Vec[string.String].create()
    abis.push(string.String.from_str("x86_64"))
    defer:
        let item = abis.get(0) else:
            fatal(c"missing test ABI")
        unsafe: read(item).release()
        abis.release()
    let config = android_pack.PackageConfig(
        package_name = "com.example.manifest",
        label = "Manifest Test",
        min_sdk = 28,
        target_sdk = 36,
        version_code = 2,
        version_name = "2.0",
        abis = abis.as_span(),
        format = "aab",
        orientation = "landscape",
        activity = "native",
        signing = "debug",
        keystore = "",
        key_alias = "",
        keystore_password_env = "",
        key_password_env = "",
        permissions = permissions.as_span(),
    )
    var manifest = android_pack.render_manifest(config)
    defer: manifest.release()
    let rendered = manifest.as_str()
    expect(rendered.contains_substring("<uses-permission android:name=\"android.permission.INTERNET\" />"))
    expect(rendered.contains_substring("<uses-permission android:name=\"android.permission.CAMERA\" />"))
    expect(rendered.contains_substring("android:name=\"org.mtlang.runtime.NativeShellActivity\""))
    expect(rendered.contains_substring("android:value=\"mtapp\""))
    expect(rendered.contains_substring("android:icon=\"@drawable/ic_launcher\""))
    expect(rendered.contains_substring("android:launchMode=\"singleTask\""))
    expect(rendered.contains_substring("android:extractNativeLibs=\"false\""))
    expect(rendered.contains_substring("android:screenOrientation=\"landscape\""))
    expect(rendered.contains_substring("android:glEsVersion=\"0x00020000\""))
    expect(rendered.contains_substring("android:configChanges=\"mcc|mnc|locale|"))
    var key_material = android_pack.package_key_material(config, span[string.String]())
    defer: key_material.release()
    expect(key_material.as_str().contains_substring("format:aab\n"))
    expect(key_material.as_str().contains_substring("orientation:landscape\n"))
    expect(key_material.as_str().contains_substring("abi:x86_64\n"))
    var console_java = android_pack.render_console_java("abc123digest")
    defer: console_java.release()
    expect(console_java.as_str().contains_substring("ASSET_DIGEST = \"abc123digest\""))
    expect(not console_java.as_str().contains_substring("@MT_ASSET_DIGEST@"))


@[test]
function test_package_manifest_rejects_unknown_target() -> void:
    var root = fs.create_temporary_directory_in_system_temp("mtc_bad_target_") else:
        expect(false, "temp dir")
        return
    defer:
        match fs.remove_tree(root.as_str()):
            Result.success:
                pass
            Result.failure as f:
                var e = f.error
                e.release()

    if not write_file(root.as_str(), "src/main.mt", "function main() -> int:\n    return 0\n"):
        expect(false, "write main")
        return
    let manifest_text = <<-SRC
        [package]
        name = "bad_target"
        source_root = "src"

        [build]
        entry = "src/main.mt"
        target = "bogus-unknown-none"
    SRC
    if not write_file(root.as_str(), "package.toml", manifest_text):
        expect(false, "write package.toml")
        return

    match package_manifest.load_package_for(root.as_str()):
        Result.success:
            expect(false, "unknown target should be rejected")
        Result.failure as failure:
            var message = failure.error
            defer: message.release()
            expect(message.as_str().contains_substring("unknown build.target bogus-unknown-none"))
