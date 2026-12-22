## End-to-end smoke for `--platform android`: create a console package fixture
## with an asset, build a signed APK with the compiler under test, verify the
## APK with the Android SDK build-tools, and (when a device is available)
## install, launch with forwarded arguments, and assert logcat output.
##
##   mtc-tools android_smoke [--self PATH] [--keep] [--verbose] [--no-device]
##
## Skips (exit 0) when the Android SDK/NDK is unavailable.

import std.env as env_mod
import std.fs as fs
import std.path as path_ops
import std.process as process_mod
import std.stdio as io
import std.string as string
import std.time as time
import std.vec as vec
import common as common_mod

const SMOKE_PACKAGE: str = "com.mtlang.android_smoke"
const SMOKE_ACTIVITY: str = "org.mtlang.runtime.ConsoleActivity"
const NATIVE_SMOKE_PACKAGE: str = "com.mtlang.android_native_smoke"
const NATIVE_SMOKE_ACTIVITY: str = "org.mtlang.runtime.NativeShellActivity"
const MIN_BUILD_TOOLS_VERSION: str = "35.0.0"
const SMOKE_KS_ENV: str = "MT_ANDROID_SMOKE_KS_PASS"
const SMOKE_KEY_ENV: str = "MT_ANDROID_SMOKE_KEY_PASS"
const SMOKE_KEY_PASS: str = "smoke-release-pass"
const SMOKE_KEY_ALIAS: str = "android_smoke_release"


struct DeviceSelection:
    serial: string.String
    explicit: bool
    available: bool


function env_directory(name: str) -> Option[string.String]:
    match env_mod.get(name):
        Option.some as value:
            if value.value.len > 0 and fs.is_directory(value.value):
                return Option[string.String].some(value = string.String.from_str(value.value))
        Option.none:
            pass
    return Option[string.String].none


function find_sdk() -> Option[string.String]:
    match env_directory("ANDROID_HOME"):
        Option.some as value:
            return Option[string.String].some(value = value.value)
        Option.none:
            pass
    match env_directory("ANDROID_SDK_ROOT"):
        Option.some as value:
            return Option[string.String].some(value = value.value)
        Option.none:
            pass
    match env_mod.get("HOME"):
        Option.some as home:
            var candidate = path_ops.join(home.value, "Android/Sdk")
            if fs.is_directory(candidate.as_str()):
                return Option[string.String].some(value = candidate)
            candidate.release()
        Option.none:
            pass
    return Option[string.String].none


function ndk_available() -> bool:
    let names = array[str, 3]("ANDROID_NDK_HOME", "ANDROID_NDK_ROOT", "ANDROID_NDK")
    var index: ptr_uint = 0
    while index < 3:
        if env_directory(names[index]).is_some():
            return true
        index += 1
    return false


function find_highest_child(parent: str, required_file: str) -> Option[string.String]:
    var entries: fs.Entries
    match fs.list_entries(parent):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[string.String].none
        Result.success as payload:
            entries = payload.value
    defer: entries.release()

    var best = string.String.create()
    var index: ptr_uint = 0
    while index < entries.len():
        match entries.get(index):
            Option.none:
                pass
            Option.some as name:
                if name.value.len > 0 and name.value.byte_at(0) != 46:
                    var candidate = path_ops.join(parent, name.value)
                    var marker = path_ops.join(candidate.as_str(), required_file)
                    let valid = fs.is_directory(candidate.as_str()) and fs.is_file(marker.as_str())
                    marker.release()
                    if valid and (best.len == 0 or path_ops.compare_version_names(name.value, best.as_str()) > 0):
                        best.release()
                        best = string.String.from_str(name.value)
                    candidate.release()
        index += 1
    if best.len == 0:
        best.release()
        return Option[string.String].none
    var result = path_ops.join(parent, best.as_str())
    best.release()
    return Option[string.String].some(value = result)


function sdk_has_ndk(sdk: str) -> bool:
    if ndk_available():
        return true
    var ndk_parent = path_ops.join(sdk, "ndk")
    defer: ndk_parent.release()
    match find_highest_child(ndk_parent.as_str(), "source.properties"):
        Option.some as found:
            found.value.release()
            return true
        Option.none:
            return false


function is_build_tools_dir(path: str) -> bool:
    let required = array[str, 4]("aapt2", "d8", "zipalign", "apksigner")
    if not fs.is_directory(path):
        return false
    var index: ptr_uint = 0
    while index < 4:
        var tool = path_ops.join(path, required[index])
        let present = fs.is_file(tool.as_str())
        tool.release()
        if not present:
            return false
        index += 1
    return true


function find_build_tools(sdk: str) -> Option[string.String]:
    var parent = path_ops.join(sdk, "build-tools")
    defer: parent.release()
    var entries: fs.Entries
    match fs.list_entries(parent.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[string.String].none
        Result.success as payload:
            entries = payload.value
    defer: entries.release()
    var best = string.String.create()
    var index: ptr_uint = 0
    while index < entries.len():
        match entries.get(index):
            Option.none:
                pass
            Option.some as name:
                var candidate = path_ops.join(parent.as_str(), name.value)
                if (
                    is_build_tools_dir(candidate.as_str())
                    and (best.len == 0 or path_ops.compare_version_names(name.value, best.as_str()) > 0)
                ):
                    best.release()
                    best = string.String.from_str(name.value)
                candidate.release()
        index += 1
    if best.len == 0 or path_ops.compare_version_names(best.as_str(), MIN_BUILD_TOOLS_VERSION) < 0:
        best.release()
        return Option[string.String].none
    var result = path_ops.join(parent.as_str(), best.as_str())
    best.release()
    return Option[string.String].some(value = result)


function sdk_has_platform_jar(sdk: str, target_sdk: int) -> bool:
    var platforms = path_ops.join(sdk, "platforms")
    defer: platforms.release()
    var target = common_mod.int_string(target_sdk)
    defer: target.release()
    var wanted = string.String.from_str("android-")
    defer: wanted.release()
    wanted.append(target.as_str())
    var direct_dir = path_ops.join(platforms.as_str(), wanted.as_str())
    defer: direct_dir.release()
    var direct_jar = path_ops.join(direct_dir.as_str(), "android.jar")
    if fs.is_file(direct_jar.as_str()):
        direct_jar.release()
        return true
    direct_jar.release()

    var entries: fs.Entries
    match fs.list_entries(platforms.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success as payload:
            entries = payload.value
    defer: entries.release()
    var index: ptr_uint = 0
    while index < entries.len():
        match entries.get(index):
            Option.none:
                pass
            Option.some as name:
                let matches = (
                    name.value.equal(wanted.as_str())
                    or (
                        name.value.len > wanted.len
                        and name.value.starts_with(wanted.as_str())
                        and name.value.byte_at(wanted.len) == 46
                    )
                )
                if matches:
                    var dir = path_ops.join(platforms.as_str(), name.value)
                    var jar = path_ops.join(dir.as_str(), "android.jar")
                    let present = fs.is_file(jar.as_str())
                    jar.release()
                    dir.release()
                    if present:
                        return true
        index += 1
    return false


function is_executable_file(path: str) -> bool:
    if not fs.is_file(path):
        return false
    match fs.metadata(path):
        Result.success as payload:
            return (payload.value.mode & 73) != 0
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false


function find_adb(sdk: str) -> string.String:
    match env_mod.get("ADB"):
        Option.some as value:
            if value.value.len > 0:
                return string.String.from_str(value.value)
        Option.none:
            pass
    var candidate = path_ops.join(sdk, "platform-tools/adb")
    if is_executable_file(candidate.as_str()):
        return candidate
    candidate.release()
    return string.String.from_str("adb")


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


function ensure_directory(path: str) -> Option[string.String]:
    if fs.is_directory(path):
        return Option[string.String].none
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


function write_fixture(dir: str, abi: str, signing: str) -> Option[string.String]:
    var src_dir = path_ops.join(dir, "src")
    defer: src_dir.release()
    var assets_dir = path_ops.join(dir, "assets")
    defer: assets_dir.release()
    var package_path = path_ops.join(dir, "package.toml")
    defer: package_path.release()
    var main_path = path_ops.join(src_dir.as_str(), "main.mt")
    defer: main_path.release()
    var asset_path = path_ops.join(assets_dir.as_str(), "smoke.txt")
    defer: asset_path.release()

    match ensure_directory(src_dir.as_str()):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    match ensure_directory(assets_dir.as_str()):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass

    var package_text = string.String.create()
    defer: package_text.release()
    package_text.append("[package]\nname = \"android_smoke\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n")
    package_text.append("[platform]\ndefault = \"android\"\n\n")
    package_text.append("[build]\nentry = \"src/main.mt\"\nassets = [\"assets\"]\n\n")
    package_text.append("[android]\npackage = \"")
    package_text.append(SMOKE_PACKAGE)
    package_text.append("\"\nlabel = \"Android Smoke\"\nabi = \"")
    package_text.append(abi)
    package_text.append("\"\nmin_sdk = 28\ntarget_sdk = 36\npermissions = [\"VIBRATE\"]\n")
    if signing == "release":
        package_text.append("signing = \"release\"\nkeystore = \"release.jks\"\nkey_alias = \"")
        package_text.append(SMOKE_KEY_ALIAS)
        package_text.append("\"\nkeystore_password_env = \"")
        package_text.append(SMOKE_KS_ENV)
        package_text.append("\"\nkey_password_env = \"")
        package_text.append(SMOKE_KEY_ENV)
        package_text.append("\"\n")
    match write_file_checked(package_path.as_str(), package_text.as_str()):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass

    let main_text = <<-MAIN
        import std.android as android
        import std.async as aio
        import std.fs as fs
        import std.net as net
        import std.process as process
        import std.stdio as stdio
        import std.sync as sync
        import std.thread as thread
        import std.time as time

        var smoke_counter: sync.AtomicUint

        function smoke_worker() -> void:
            let _ = smoke_counter.fetch_add(1u)

        async function smoke_async_value() -> int:
            let _ = await aio.sleep(0)
            return 7

        function main(args: span[str]) -> int:
            var asset_first = false
            match fs.read_text("assets/smoke.txt"):
                Result.failure:
                    stdio.print_line("ANDROID_SMOKE_ASSET_FAIL")
                    return 2
                Result.success as payload:
                    var content = payload.value
                    let text = content.as_str().trim_ascii_whitespace()
                    if text == "ok":
                        asset_first = true
                    else if text != "mutated":
                        content.release()
                        stdio.print_line("ANDROID_SMOKE_BAD_ASSET")
                        return 3
                    content.release()
            if asset_first:
                match fs.write_text("assets/smoke.txt", "mutated\n"):
                    Result.failure:
                        stdio.print_line("ANDROID_SMOKE_ASSET_MUTATE_FAIL")
                        return 4
                    Result.success:
                        pass
            else:
                stdio.print_line("ANDROID_SMOKE_ASSET_CACHED")
            if android.sdk_int() < 21:
                stdio.print_line("ANDROID_SMOKE_SDK_FAIL")
                return 5
            if android.device_model().len == 0:
                stdio.print_line("ANDROID_SMOKE_MODEL_FAIL")
                return 6
            if not android.has_permission("VIBRATE") or not android.request_permission("VIBRATE"):
                stdio.print_line("ANDROID_SMOKE_PERM_FAIL")
                return 7
            android.log(android.LogPriority.info, "MilkTea", "ANDROID_SMOKE_PLATFORM_LOG")
            if not android.toast("android smoke"):
                stdio.print_line("ANDROID_SMOKE_TOAST_FAIL")
                return 8
            stdio.print_line("ANDROID_SMOKE_PLATFORM_OK")
            if args.len > 1 and args[1] == "__CRASH__":
                fatal(c"android smoke crash")
            stdio.print_line("ANDROID_SMOKE_STREAM_BEGIN")
            let _ = time.sleep_milliseconds(1200)
            match fs.write_text("smoke_runtime.txt", "ok\n"):
                Result.failure:
                    stdio.print_line("ANDROID_SMOKE_FS_WRITE_FAIL")
                    return 9
                Result.success:
                    pass
            match fs.read_text("smoke_runtime.txt"):
                Result.failure:
                    stdio.print_line("ANDROID_SMOKE_FS_READ_FAIL")
                    return 10
                Result.success as payload:
                    var content = payload.value
                    if content.as_str().trim_ascii_whitespace() != "ok":
                        content.release()
                        stdio.print_line("ANDROID_SMOKE_FS_BAD")
                        return 11
                    content.release()
            var temp_dir = fs.temporary_directory()
            if temp_dir.len == 0:
                temp_dir.release()
                stdio.print_line("ANDROID_SMOKE_TMP_FAIL")
                return 12
            temp_dir.release()
            smoke_counter = sync.create_atomic_uint(0)
            var worker = thread.spawn(smoke_worker) else:
                smoke_counter.release()
                stdio.print_line("ANDROID_SMOKE_THREAD_SPAWN_FAIL")
                return 13
            let joined = worker.join()
            worker.release()
            match joined:
                Result.failure:
                    smoke_counter.release()
                    stdio.print_line("ANDROID_SMOKE_THREAD_JOIN_FAIL")
                    return 14
                Result.success:
                    pass
            if smoke_counter.load() != 1u:
                smoke_counter.release()
                stdio.print_line("ANDROID_SMOKE_ATOMIC_FAIL")
                return 15
            smoke_counter.release()
            if aio.wait[int](smoke_async_value()) != 7:
                stdio.print_line("ANDROID_SMOKE_ASYNC_FAIL")
                return 16
            var command = array[str, 2]("/system/bin/getprop", "ro.build.version.sdk")
            match process.capture(command.as_span()):
                Result.failure:
                    stdio.print_line("ANDROID_SMOKE_PROCESS_FAIL")
                    return 17
                Result.success as captured:
                    var result = captured.value
                    let ok = result.status.exit_code == 0
                    result.release()
                    if not ok:
                        stdio.print_line("ANDROID_SMOKE_PROCESS_STATUS_FAIL")
                        return 18
            let address = net.ipv4("127.0.0.1", 0) else:
                stdio.print_line("ANDROID_SMOKE_NET_FAIL")
                return 19
            var addr = address
            addr.release()
            stdio.print_line("ANDROID_SMOKE_OK")
            if args.len > 1:
                stdio.print_line(args[1])
            if args.len > 2:
                stdio.print_line(args[2])
            return 0
    MAIN
    match write_file_checked(main_path.as_str(), main_text):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    match write_file_checked(asset_path.as_str(), "ok\n"):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    return Option[string.String].none


function write_native_fixture(dir: str, abi: str) -> Option[string.String]:
    var src_dir = path_ops.join(dir, "src")
    defer: src_dir.release()
    var assets_dir = path_ops.join(dir, "assets")
    defer: assets_dir.release()
    var package_path = path_ops.join(dir, "package.toml")
    defer: package_path.release()
    var main_path = path_ops.join(src_dir.as_str(), "main.mt")
    defer: main_path.release()
    var asset_path = path_ops.join(assets_dir.as_str(), "smoke.txt")
    defer: asset_path.release()

    match ensure_directory(src_dir.as_str()):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    match ensure_directory(assets_dir.as_str()):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass

    var package_text = string.String.create()
    defer: package_text.release()
    package_text.append("[package]\nname = \"android_native_smoke\"\nversion = \"0.1.0\"\nsource_root = \"src\"\n\n")
    package_text.append("[platform]\ndefault = \"android\"\n\n")
    package_text.append("[build]\nentry = \"src/main.mt\"\nassets = [\"assets\"]\n\n")
    package_text.append("[android]\npackage = \"")
    package_text.append(NATIVE_SMOKE_PACKAGE)
    package_text.append("\"\nlabel = \"Android Native Smoke\"\nabi = \"")
    package_text.append(abi)
    package_text.append("\"\nmin_sdk = 28\ntarget_sdk = 36\nactivity = \"native\"\npermissions = [\"VIBRATE\"]\n")
    match write_file_checked(package_path.as_str(), package_text.as_str()):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass

    let main_text = <<-MAIN
        import std.android as android
        import std.fs as fs
        import std.raylib as rl
        import std.stdio as stdio

        function main() -> int:
            var asset_first = false
            match fs.read_text("assets/smoke.txt"):
                Result.failure:
                    stdio.print_line("ANDROID_NATIVE_SMOKE_ASSET_FAIL")
                    return 2
                Result.success as payload:
                    var content = payload.value
                    let text = content.as_str().trim_ascii_whitespace()
                    if text == "ok":
                        asset_first = true
                    else if text != "mutated":
                        content.release()
                        stdio.print_line("ANDROID_NATIVE_SMOKE_BAD_ASSET")
                        return 3
                    content.release()
            if asset_first:
                match fs.write_text("assets/smoke.txt", "mutated\n"):
                    Result.failure:
                        stdio.print_line("ANDROID_NATIVE_SMOKE_ASSET_MUTATE_FAIL")
                        return 4
                    Result.success:
                        pass
            else:
                stdio.print_line("ANDROID_NATIVE_SMOKE_ASSET_CACHED")
            if android.sdk_int() < 21:
                stdio.print_line("ANDROID_NATIVE_SMOKE_SDK_FAIL")
                return 5
            if android.device_model().len == 0:
                stdio.print_line("ANDROID_NATIVE_SMOKE_MODEL_FAIL")
                return 6
            if not android.has_permission("VIBRATE") or not android.request_permission("VIBRATE"):
                stdio.print_line("ANDROID_NATIVE_SMOKE_PERM_FAIL")
                return 7
            android.log(android.LogPriority.info, "MilkTea", "ANDROID_NATIVE_SMOKE_PLATFORM_LOG")
            if not android.toast("android native smoke"):
                stdio.print_line("ANDROID_NATIVE_SMOKE_TOAST_FAIL")
                return 8
            rl.init_window(64, 64, "android native smoke")
            stdio.print_line("ANDROID_NATIVE_SMOKE_OK")
            return 0
    MAIN
    match write_file_checked(main_path.as_str(), main_text):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    match write_file_checked(asset_path.as_str(), "ok\n"):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    return Option[string.String].none


function failure_from_capture(
    result: process_mod.CaptureResult,
    label: str,
) -> string.String:
    var message = string.String.create()
    message.append(label)
    message.append(" failed (exit ")
    var code_text = common_mod.int_string(int<-result.status.exit_code)
    message.append(code_text.as_str())
    code_text.release()
    message.append(")")
    if result.stderr.len > 0:
        message.append("\n")
        message.append(result.stderr.as_str())
    else if result.stdout.len > 0:
        message.append("\n")
        message.append(result.stdout.as_str())
    return message


function parse_online_serials(text_value: str) -> vec.Vec[string.String]:
    var result = vec.Vec[string.String].create()
    var index: ptr_uint = 0
    while index < text_value.len:
        var end = index
        while end < text_value.len and text_value.byte_at(end) != 10:
            end += 1
        var line = text_value.slice(index, end - index)
        if line.len > 0 and line.byte_at(line.len - 1) == 13:
            line = line.slice(0, line.len - 1)
        var tab: ptr_uint = line.len
        var cursor: ptr_uint = 0
        while cursor < line.len:
            if line.byte_at(cursor) == 9:
                tab = cursor
                break
            cursor += 1
        if tab > 0 and tab < line.len:
            var after = tab + 1
            while after < line.len and line.byte_at(after) == 32:
                after += 1
            let rest = line.slice(after, line.len - after)
            if rest.starts_with("device") and (
                rest.len == 6 or rest.byte_at(6) == 32 or rest.byte_at(6) == 9
            ):
                result.push(string.String.from_str(line.slice(0, tab)))
        if end >= text_value.len:
            break
        index = end + 1
    return result


function select_device(adb: str) -> DeviceSelection:
    match env_mod.get("ANDROID_SERIAL"):
        Option.some as value:
            if value.value.len > 0:
                return DeviceSelection(
                    serial = string.String.from_str(value.value),
                    explicit = true,
                    available = true,
                )
        Option.none:
            pass
    var command = array[str, 2](adb, "devices")
    var result = common_mod.run_capture(command.as_span(), ".", 15, false)
    defer: common_mod.release_capture_result(ref_of(result))
    if result.status.exit_code != 0 or result.status.term_signal != 0:
        return DeviceSelection(serial = string.String.create(), explicit = false, available = false)
    var serials = parse_online_serials(result.stdout.as_str())
    defer:
        var index: ptr_uint = 0
        while index < serials.len():
            let item = serials.get(index) else:
                break
            unsafe: read(item).release()
            index += 1
        serials.release()
    if serials.len() == 1:
        let only = serials.get(0) else:
            return DeviceSelection(serial = string.String.create(), explicit = false, available = false)
        return DeviceSelection(
            serial = string.String.from_str(unsafe: read(only).as_str()),
            explicit = false,
            available = true,
        )
    return DeviceSelection(serial = string.String.create(), explicit = false, available = false)


function detect_device_abi(adb: str, serial: str) -> Option[string.String]:
    var command = array[str, 6](adb, "-s", serial, "shell", "getprop", "ro.product.cpu.abi")
    var result = common_mod.run_capture(command.as_span(), ".", 15, false)
    defer: common_mod.release_capture_result(ref_of(result))
    if result.status.exit_code != 0 or result.status.term_signal != 0:
        return Option[string.String].none
    let abi = result.stdout.as_str().trim_ascii_whitespace()
    if abi.equal("x86_64"):
        return Option[string.String].some(value = string.String.from_str("x86_64"))
    if abi.starts_with("arm64") or abi.starts_with("aarch64"):
        return Option[string.String].some(value = string.String.from_str("arm64-v8a"))
    return Option[string.String].none


function monotonic_ms() -> double:
    var snapshot = zero[time.TimeSpec]
    let status_code = time.monotonic(ref_of(snapshot))
    if status_code != 0:
        return 0.0
    return snapshot.tv_sec * 1000.0 + snapshot.tv_nsec / 1000000.0


function make_token() -> string.String:
    var token = string.String.from_str("smoke-")
    var seconds = common_mod.int_string(int<-time.now())
    defer: seconds.release()
    token.append(seconds.as_str())
    token.push_byte('-')
    var snapshot = zero[time.TimeSpec]
    let _ = time.monotonic(ref_of(snapshot))
    let nanos = int<-(snapshot.tv_nsec % 1000000000)
    var nanos_text = common_mod.int_string(nanos)
    defer: nanos_text.release()
    token.append(nanos_text.as_str())
    return token


function capture_with_env(
    args: ref[vec.Vec[string.String]],
    cwd: str,
    timeout_s: int,
    env_entries: span[process_mod.EnvironmentEntry],
) -> process_mod.CaptureResult:
    var plan = common_mod.make_run_plan_strings(args, timeout_s, false)
    var result: process_mod.CaptureResult
    match process_mod.capture_inheriting_env(
        plan.argv.as_span(), Option[str].some(value = cwd), env_entries
    ):
        Result.success as payload:
            result = payload.value
        Result.failure as failure:
            var error = failure.error
            var message = string.String.create()
            message.append("error: command failed: ")
            message.append(error.message.as_str())
            error.release()
            result = process_mod.CaptureResult(
                stdout = string.String.create(),
                stderr = message,
                status = process_mod.ExitStatus(exit_code = -1, term_signal = 0),
            )
    common_mod.release_run_plan(ref_of(plan))
    return result


function build_fixture_apk(
    self_path: str,
    root: str,
    fixture_dir: str,
    output_path: str,
    extra_args: span[str],
    env_entries: span[process_mod.EnvironmentEntry],
) -> process_mod.CaptureResult:
    var command = vec.Vec[string.String].create()
    defer: common_mod.release_arg_strings(ref_of(command))
    common_mod.push_arg(ref_of(command), self_path)
    common_mod.push_arg(ref_of(command), "build")
    common_mod.push_arg(ref_of(command), fixture_dir)
    common_mod.push_arg(ref_of(command), "-I")
    common_mod.push_arg(ref_of(command), root)
    common_mod.push_arg(ref_of(command), "--platform")
    common_mod.push_arg(ref_of(command), "android")
    common_mod.push_arg(ref_of(command), "-o")
    common_mod.push_arg(ref_of(command), output_path)
    var ei: ptr_uint = 0
    while ei < extra_args.len:
        common_mod.push_arg(ref_of(command), unsafe: read(extra_args.data + ei))
        ei += 1
    return capture_with_env(ref_of(command), root, 600, env_entries)


function verify_apk(
    tools: str,
    apk_path: str,
    abi: str,
    expected_package: str,
    expected_activity: str,
) -> Option[string.String]:
    var apksigner = path_ops.join(tools, "apksigner")
    defer: apksigner.release()
    var verify_cmd = array[str, 3](apksigner.as_str(), "verify", apk_path)
    var result = common_mod.run_capture(verify_cmd.as_span(), ".", 60, false)
    if result.status.exit_code != 0 or result.status.term_signal != 0:
        let message = failure_from_capture(result, "apksigner verify")
        common_mod.release_capture_result(ref_of(result))
        return Option[string.String].some(value = message)
    common_mod.release_capture_result(ref_of(result))

    var zipalign = path_ops.join(tools, "zipalign")
    defer: zipalign.release()
    var align_check = array[str, 6](zipalign.as_str(), "-c", "-P", "16", "4", apk_path)
    var align_result = common_mod.run_capture(align_check.as_span(), ".", 60, false)
    if align_result.status.exit_code != 0 or align_result.status.term_signal != 0:
        let message = failure_from_capture(align_result, "zipalign verify")
        common_mod.release_capture_result(ref_of(align_result))
        return Option[string.String].some(value = message)
    common_mod.release_capture_result(ref_of(align_result))

    var aapt2 = path_ops.join(tools, "aapt2")
    defer: aapt2.release()
    var badging = array[str, 4](aapt2.as_str(), "dump", "badging", apk_path)
    var badging_result = common_mod.run_capture(badging.as_span(), ".", 60, false)
    defer: common_mod.release_capture_result(ref_of(badging_result))
    if badging_result.status.exit_code != 0 or badging_result.status.term_signal != 0:
        return Option[string.String].some(
            value = failure_from_capture(badging_result, "aapt2 dump badging")
        )
    let text_value = badging_result.stdout.as_str()
    var expected_package_text = string.String.from_str("package: name='")
    defer: expected_package_text.release()
    expected_package_text.append(expected_package)
    expected_package_text.push_byte(39)
    if not text_value.contains_substring(expected_package_text.as_str()):
        return Option[string.String].some(
            value = string.String.from_str("aapt2 badging is missing the expected package name")
        )
    var expected_activity_text = string.String.from_str("launchable-activity: name='")
    defer: expected_activity_text.release()
    expected_activity_text.append(expected_activity)
    expected_activity_text.push_byte(39)
    if not text_value.contains_substring(expected_activity_text.as_str()):
        return Option[string.String].some(
            value = string.String.from_str("aapt2 badging is missing the expected launchable activity")
        )
    if not text_value.contains_substring("icon='res/drawable/ic_launcher.xml'"):
        return Option[string.String].some(
            value = string.String.from_str("aapt2 badging is missing the generated launcher icon")
        )
    var expected_abi = string.String.from_str("native-code: '")
    defer: expected_abi.release()
    expected_abi.append(abi)
    expected_abi.push_byte(39)
    if not text_value.contains_substring(expected_abi.as_str()):
        return Option[string.String].some(
            value = string.String.from_str("aapt2 badging is missing the expected native ABI")
        )
    if not text_value.contains_substring("uses-permission: name='android.permission.VIBRATE'"):
        return Option[string.String].some(
            value = string.String.from_str("aapt2 badging is missing the configured VIBRATE permission")
        )
    if not text_value.contains_substring("minSdkVersion:'28'"):
        return Option[string.String].some(
            value = string.String.from_str("aapt2 badging is missing minSdkVersion 28")
        )
    return Option[string.String].none


function shell_quote_argument(value: str) -> string.String:
    var result = string.String.with_capacity(value.len + 2)
    result.push_byte(39)
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value == 39:
            result.append("'\\''")
        else:
            result.push_byte(byte_value)
        index += 1
    result.push_byte(39)
    return result


function capture_adb(
    adb: str,
    serial: str,
    tail: span[str],
    timeout_s: int,
) -> process_mod.CaptureResult:
    var command = vec.Vec[string.String].create()
    defer: common_mod.release_arg_strings(ref_of(command))
    common_mod.push_arg(ref_of(command), adb)
    common_mod.push_arg(ref_of(command), "-s")
    common_mod.push_arg(ref_of(command), serial)
    var index: ptr_uint = 0
    while index < tail.len:
        common_mod.push_arg(ref_of(command), unsafe: read(tail.data + index))
        index += 1
    return common_mod.run_capture_strings(ref_of(command), ".", timeout_s, false)


function adb_ignore(adb: str, serial: str, tail: span[str]) -> void:
    var result = capture_adb(adb, serial, tail, 30)
    common_mod.release_capture_result(ref_of(result))


function clear_device_logcat(adb: str, serial: str) -> void:
    let clear_args = array[str, 2]("logcat", "-c")
    adb_ignore(adb, serial, clear_args.as_span())


function install_device_apk(
    adb: str,
    selection: ref[DeviceSelection],
    apk_path: str,
) -> Option[string.String]:
    let serial = read(selection).serial.as_str()
    let install_args = array[str, 3]("install", "-r", apk_path)
    var install_result = capture_adb(adb, serial, install_args.as_span(), 120)
    if install_result.status.exit_code == 0 and install_result.status.term_signal == 0:
        common_mod.release_capture_result(ref_of(install_result))
        return Option[string.String].none
    var message = failure_from_capture(install_result, "adb install")
    common_mod.release_capture_result(ref_of(install_result))
    if not read(selection).explicit:
        var skipped = string.String.from_str("android smoke: device=skipped (")
        skipped.append(message.as_str())
        skipped.push_byte(41)
        io.print_line(skipped.as_str())
        skipped.release()
        message.release()
        read(selection).available = false
        return Option[string.String].none
    return Option[string.String].some(value = message)


function start_device_component(
    adb: str,
    serial: str,
    package_name: str,
    activity_class: str,
    extras: span[str],
) -> Option[string.String]:
    var command = vec.Vec[string.String].create()
    defer: common_mod.release_arg_strings(ref_of(command))
    common_mod.push_arg(ref_of(command), adb)
    common_mod.push_arg(ref_of(command), "-s")
    common_mod.push_arg(ref_of(command), serial)
    common_mod.push_arg(ref_of(command), "shell")
    common_mod.push_arg(ref_of(command), "am")
    common_mod.push_arg(ref_of(command), "start")
    common_mod.push_arg(ref_of(command), "-W")
    common_mod.push_arg(ref_of(command), "-n")
    var component = string.String.from_str(package_name)
    defer: component.release()
    component.push_byte(47)
    component.append(activity_class)
    common_mod.push_arg(ref_of(command), component.as_str())
    var index: ptr_uint = 0
    while index < extras.len:
        common_mod.push_arg(ref_of(command), unsafe: read(extras.data + index))
        index += 1
    var result = common_mod.run_capture_strings(ref_of(command), ".", 60, false)
    defer: common_mod.release_capture_result(ref_of(result))
    if result.status.exit_code != 0 or result.status.term_signal != 0:
        return Option[string.String].some(value = failure_from_capture(result, "adb start activity"))
    if (
        result.stdout.as_str().contains_substring("Error:")
        or result.stdout.as_str().contains_substring("Error type")
    ):
        var message = string.String.from_str("adb start activity reported an error: ")
        message.append(result.stdout.as_str().trim_ascii_whitespace())
        return Option[string.String].some(value = message)
    return Option[string.String].none


function count_substring(text_value: str, needle: str) -> ptr_uint:
    if needle.len == 0:
        return 0
    var count: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text_value.len:
        match text_value.slice(index, text_value.len - index).find_substring(needle):
            Option.some as found:
                count += 1
                index += found.value + needle.len
            Option.none:
                break
    return count


function wait_for_logcat_markers(
    adb: str,
    serial: str,
    markers: span[str],
    timeout_ms: int,
    description: str,
) -> Option[string.String]:
    let deadline = monotonic_ms() + double<-timeout_ms
    var last_log = string.String.create()
    defer: last_log.release()
    while true:
        let log_args = array[str, 4]("logcat", "-d", "-s", "MilkTea:I")
        var poll = capture_adb(adb, serial, log_args.as_span(), 20)
        if poll.status.exit_code == 0 and poll.status.term_signal == 0:
            last_log.release()
            last_log = string.String.from_str(poll.stdout.as_str())
            common_mod.release_capture_result(ref_of(poll))
            var complete = true
            var index: ptr_uint = 0
            while index < markers.len:
                let marker = unsafe: read(markers.data + index)
                if not last_log.as_str().contains_substring(marker):
                    complete = false
                    break
                index += 1
            if complete:
                return Option[string.String].none
        else:
            common_mod.release_capture_result(ref_of(poll))
        if monotonic_ms() >= deadline:
            var message = string.String.from_str("android device timed out waiting for ")
            message.append(description)
            if last_log.len > 0:
                message.push_byte(10)
                message.append(last_log.as_str())
            return Option[string.String].some(value = message)
        time.sleep_milliseconds(200)
    return Option[string.String].none


function wait_console_stream_and_exit(
    adb: str,
    serial: str,
    token: str,
    timeout_ms: int,
    verbose: bool,
) -> Option[string.String]:
    let deadline = monotonic_ms() + double<-timeout_ms
    var last_log = string.String.create()
    defer: last_log.release()
    var stream_verified = false
    var stream_announced = false
    while true:
        let log_args = array[str, 4]("logcat", "-d", "-s", "MilkTea:I")
        var poll = capture_adb(adb, serial, log_args.as_span(), 20)
        if poll.status.exit_code == 0 and poll.status.term_signal == 0:
            last_log.release()
            last_log = string.String.from_str(poll.stdout.as_str())
            common_mod.release_capture_result(ref_of(poll))
            let text_value = last_log.as_str()
            let has_exit = text_value.contains_substring("MTAPP_EXIT")
            if text_value.contains_substring("ANDROID_SMOKE_STREAM_BEGIN") and not has_exit:
                stream_verified = true
                if verbose and not stream_announced:
                    io.print_line("android smoke: device streaming=ok")
                    stream_announced = true
            if (
                has_exit
                and text_value.contains_substring("MTAPP_EXIT 0")
                and text_value.contains_substring("ANDROID_SMOKE_OK")
                and text_value.contains_substring("ANDROID_SMOKE_PLATFORM_OK")
                and text_value.contains_substring("ANDROID_SMOKE_PLATFORM_LOG")
                and text_value.contains_substring(token)
                and text_value.contains_substring("two words")
            ):
                if not stream_verified:
                    return Option[string.String].some(
                        value = string.String.from_str("console output was not streamed before exit")
                    )
                let starts = count_substring(text_value, "MTAPP_START")
                let exits = count_substring(text_value, "MTAPP_EXIT 0")
                if starts != 1 or exits != 1:
                    return Option[string.String].some(
                        value = string.String.from_str("console main did not run exactly once")
                    )
                return Option[string.String].none
        else:
            common_mod.release_capture_result(ref_of(poll))
        if monotonic_ms() >= deadline:
            var message = string.String.from_str(
                "android device did not report ANDROID_SMOKE_OK/MTAPP_EXIT 0 within timeout"
            )
            if last_log.len > 0:
                message.push_byte(10)
                message.append(last_log.as_str())
            return Option[string.String].some(value = message)
        time.sleep_milliseconds(150)
    return Option[string.String].none


function exercise_device(
    adb: str,
    selection: ref[DeviceSelection],
    apk_path: str,
    verbose: bool,
) -> Option[string.String]:
    let serial = selection.serial.as_str()
    match install_device_apk(adb, selection, apk_path):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    if not selection.available:
        return Option[string.String].none
    let clear_args = array[str, 4]("shell", "pm", "clear", SMOKE_PACKAGE)
    adb_ignore(adb, serial, clear_args.as_span())
    clear_device_logcat(adb, serial)

    var token = make_token()
    defer: token.release()
    var spaced_arg = shell_quote_argument("two words")
    defer: spaced_arg.release()
    let normal_args = array[str, 9](
        "--ei",
        "mtc_argc",
        "2",
        "--es",
        "mtc_arg0",
        token.as_str(),
        "--es",
        "mtc_arg1",
        spaced_arg.as_str(),
    )
    match start_device_component(
        adb, serial, SMOKE_PACKAGE, SMOKE_ACTIVITY, normal_args.as_span()
    ):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    match wait_console_stream_and_exit(adb, serial, token.as_str(), 30000, verbose):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    if verbose:
        io.print_line("android smoke: device logcat matched")

    let stop_console = array[str, 4]("shell", "am", "force-stop", SMOKE_PACKAGE)
    adb_ignore(adb, serial, stop_console.as_span())
    clear_device_logcat(adb, serial)
    match start_device_component(
        adb, serial, SMOKE_PACKAGE, SMOKE_ACTIVITY, span[str]()
    ):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    let cached_markers = array[str, 3](
        "ANDROID_SMOKE_ASSET_CACHED", "ANDROID_SMOKE_OK", "MTAPP_EXIT 0"
    )
    match wait_for_logcat_markers(
        adb, serial, cached_markers.as_span(), 20000, "console cached-asset run"
    ):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    if verbose:
        io.print_line("android smoke: device asset-cache=ok")

    adb_ignore(adb, serial, stop_console.as_span())
    clear_device_logcat(adb, serial)
    let crash_args = array[str, 6](
        "--ei",
        "mtc_argc",
        "1",
        "--es",
        "mtc_arg0",
        "__CRASH__",
    )
    match start_device_component(
        adb, serial, SMOKE_PACKAGE, SMOKE_ACTIVITY, crash_args.as_span()
    ):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    let crash_markers = array[str, 1]("MTAPP_CRASH")
    match wait_for_logcat_markers(
        adb, serial, crash_markers.as_span(), 15000, "console crash logcat"
    ):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    adb_ignore(adb, serial, stop_console.as_span())
    if verbose:
        io.print_line("android smoke: device crash-log=ok")
    return Option[string.String].none


function exercise_native_device(
    adb: str,
    selection: ref[DeviceSelection],
    apk_path: str,
    verbose: bool,
) -> Option[string.String]:
    let serial = selection.serial.as_str()
    match install_device_apk(adb, selection, apk_path):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    if not selection.available:
        return Option[string.String].none
    let clear_args = array[str, 4]("shell", "pm", "clear", NATIVE_SMOKE_PACKAGE)
    adb_ignore(adb, serial, clear_args.as_span())
    clear_device_logcat(adb, serial)
    match start_device_component(
        adb, serial, NATIVE_SMOKE_PACKAGE, NATIVE_SMOKE_ACTIVITY, span[str]()
    ):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    let first_markers = array[str, 2](
        "ANDROID_NATIVE_SMOKE_OK", "ANDROID_NATIVE_SMOKE_PLATFORM_LOG"
    )
    match wait_for_logcat_markers(
        adb, serial, first_markers.as_span(), 25000, "native smoke logcat"
    ):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    let stop_native = array[str, 4]("shell", "am", "force-stop", NATIVE_SMOKE_PACKAGE)
    adb_ignore(adb, serial, stop_native.as_span())
    clear_device_logcat(adb, serial)
    match start_device_component(
        adb, serial, NATIVE_SMOKE_PACKAGE, NATIVE_SMOKE_ACTIVITY, span[str]()
    ):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    let cached_markers = array[str, 2](
        "ANDROID_NATIVE_SMOKE_ASSET_CACHED", "ANDROID_NATIVE_SMOKE_OK"
    )
    match wait_for_logcat_markers(
        adb, serial, cached_markers.as_span(), 25000, "native cached-asset logcat"
    ):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    adb_ignore(adb, serial, stop_native.as_span())
    if verbose:
        io.print_line("android smoke: native device=ok")
    return Option[string.String].none


function exercise_native_smoke(
    self_path: str,
    root: str,
    temp_dir: str,
    abi: str,
    tools: str,
    adb: str,
    selection: ref[DeviceSelection],
    run_device: bool,
    verbose: bool,
) -> Option[string.String]:
    var fixture_dir = path_ops.join(temp_dir, "native_fixture")
    defer: fixture_dir.release()
    var apk_path = path_ops.join(temp_dir, "android-native-smoke.apk")
    defer: apk_path.release()
    match ensure_directory(fixture_dir.as_str()):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    match write_native_fixture(fixture_dir.as_str(), abi):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    let no_cache = array[str, 1]("--no-cache")
    var build_result = build_fixture_apk(
        self_path,
        root,
        fixture_dir.as_str(),
        apk_path.as_str(),
        no_cache.as_span(),
        span[process_mod.EnvironmentEntry](),
    )
    if build_result.status.exit_code != 0 or build_result.status.term_signal != 0:
        let message = failure_from_capture(build_result, "native android build")
        common_mod.release_capture_result(ref_of(build_result))
        return Option[string.String].some(value = message)
    common_mod.release_capture_result(ref_of(build_result))
    if not fs.is_file(apk_path.as_str()):
        return Option[string.String].some(
            value = string.String.from_str("native android build did not produce an APK")
        )
    match verify_apk(
        tools, apk_path.as_str(), abi, NATIVE_SMOKE_PACKAGE, NATIVE_SMOKE_ACTIVITY
    ):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    if verbose:
        io.print_line("android smoke: native=ok")
    if run_device:
        return exercise_native_device(adb, selection, apk_path.as_str(), verbose)
    return Option[string.String].none


function resolve_self_path(root: str, explicit: Option[str]) -> string.String:
    var selected: str = "build/stage2/mtc"
    match explicit:
        Option.some as value:
            selected = value.value
        Option.none:
            match env_mod.get("SELF"):
                Option.some as value:
                    selected = value.value
                Option.none:
                    pass
    return common_mod.resolve_path(root, selected)


function java_keytool_path() -> string.String:
    match env_mod.get("JAVA_HOME"):
        Option.some as home:
            if home.value.len > 0:
                var candidate = path_ops.join(home.value, "bin/keytool")
                if fs.is_file(candidate.as_str()):
                    return candidate
                candidate.release()
        Option.none:
            pass
    return string.String.from_str("keytool")


function exercise_release_signing(
    self_path: str,
    root: str,
    temp_dir: str,
    abi: str,
    tools: str,
) -> Option[string.String]:
    var fixture_dir = path_ops.join(temp_dir, "release_fixture")
    defer: fixture_dir.release()
    match ensure_directory(fixture_dir.as_str()):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    match write_fixture(fixture_dir.as_str(), abi, "release"):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    var keystore = path_ops.join(fixture_dir.as_str(), "release.jks")
    defer: keystore.release()
    var keytool = java_keytool_path()
    defer: keytool.release()
    var key_cmd = vec.Vec[string.String].create()
    defer: common_mod.release_arg_strings(ref_of(key_cmd))
    common_mod.push_arg(ref_of(key_cmd), keytool.as_str())
    common_mod.push_arg(ref_of(key_cmd), "-genkeypair")
    common_mod.push_arg(ref_of(key_cmd), "-keystore")
    common_mod.push_arg(ref_of(key_cmd), keystore.as_str())
    common_mod.push_arg(ref_of(key_cmd), "-storepass")
    common_mod.push_arg(ref_of(key_cmd), SMOKE_KEY_PASS)
    common_mod.push_arg(ref_of(key_cmd), "-alias")
    common_mod.push_arg(ref_of(key_cmd), SMOKE_KEY_ALIAS)
    common_mod.push_arg(ref_of(key_cmd), "-keypass")
    common_mod.push_arg(ref_of(key_cmd), SMOKE_KEY_PASS)
    common_mod.push_arg(ref_of(key_cmd), "-dname")
    common_mod.push_arg(ref_of(key_cmd), "CN=Android Smoke Release,O=MTLang,C=US")
    common_mod.push_arg(ref_of(key_cmd), "-keyalg")
    common_mod.push_arg(ref_of(key_cmd), "RSA")
    common_mod.push_arg(ref_of(key_cmd), "-keysize")
    common_mod.push_arg(ref_of(key_cmd), "2048")
    common_mod.push_arg(ref_of(key_cmd), "-validity")
    common_mod.push_arg(ref_of(key_cmd), "10000")
    var key_result = common_mod.run_capture_strings(ref_of(key_cmd), root, 60, false)
    if key_result.status.exit_code != 0 or key_result.status.term_signal != 0:
        let message = failure_from_capture(key_result, "keytool release keystore")
        common_mod.release_capture_result(ref_of(key_result))
        return Option[string.String].some(value = message)
    common_mod.release_capture_result(ref_of(key_result))

    var signed_apk = path_ops.join(temp_dir, "android-smoke-release.apk")
    defer: signed_apk.release()
    let env_entries = array[process_mod.EnvironmentEntry, 2](
        process_mod.EnvironmentEntry(name = SMOKE_KS_ENV, value = SMOKE_KEY_PASS),
        process_mod.EnvironmentEntry(name = SMOKE_KEY_ENV, value = SMOKE_KEY_PASS),
    )
    let extra = array[str, 1]("--single-file")
    var build_result = build_fixture_apk(
        self_path, root, fixture_dir.as_str(), signed_apk.as_str(), extra.as_span(), env_entries.as_span()
    )
    if build_result.status.exit_code != 0 or build_result.status.term_signal != 0:
        var message = failure_from_capture(build_result, "release-signed android build")
        common_mod.release_capture_result(ref_of(build_result))
        return Option[string.String].some(value = message)
    common_mod.release_capture_result(ref_of(build_result))
    if not fs.is_file(signed_apk.as_str()):
        return Option[string.String].some(
            value = string.String.from_str("release-signed build did not produce an APK")
        )
    var apksigner = path_ops.join(tools, "apksigner")
    defer: apksigner.release()
    var verify_cmd = array[str, 4](apksigner.as_str(), "verify", "--print-certs", signed_apk.as_str())
    var verify_result = common_mod.run_capture(verify_cmd.as_span(), root, 60, false)
    defer: common_mod.release_capture_result(ref_of(verify_result))
    if verify_result.status.exit_code != 0 or verify_result.status.term_signal != 0:
        return Option[string.String].some(value = failure_from_capture(verify_result, "apksigner release verify"))
    if not verify_result.stdout.as_str().contains_substring("CN=Android Smoke Release"):
        return Option[string.String].some(
            value = string.String.from_str("release-signed APK certificate does not match the configured release key")
        )

    var cached_result = build_fixture_apk(
        self_path, root, fixture_dir.as_str(), signed_apk.as_str(), extra.as_span(), env_entries.as_span()
    )
    let release_cached = (
        cached_result.status.exit_code == 0
        and cached_result.status.term_signal == 0
        and (
            cached_result.stderr.as_str().contains_substring("[cached]")
            or cached_result.stdout.as_str().contains_substring("[cached]")
        )
    )
    common_mod.release_capture_result(ref_of(cached_result))
    if not release_cached:
        return Option[string.String].some(
            value = string.String.from_str("second identical release-signed build was not reported as [cached]")
        )

    let empty_env = array[process_mod.EnvironmentEntry, 2](
        process_mod.EnvironmentEntry(name = SMOKE_KS_ENV, value = ""),
        process_mod.EnvironmentEntry(name = SMOKE_KEY_ENV, value = ""),
    )
    var rejected_result = build_fixture_apk(
        self_path, root, fixture_dir.as_str(), signed_apk.as_str(), extra.as_span(), empty_env.as_span()
    )
    let rejected = rejected_result.status.exit_code != 0 or rejected_result.status.term_signal != 0
    common_mod.release_capture_result(ref_of(rejected_result))
    if not rejected:
        return Option[string.String].some(
            value = string.String.from_str("cached release build succeeded without signing environment variables")
        )
    return Option[string.String].none


function exercise_cache_reuse(
    self_path: str,
    root: str,
    fixture_dir: str,
    temp_dir: str,
) -> Option[string.String]:
    var cache_apk = path_ops.join(temp_dir, "android-smoke-cache.apk")
    defer: cache_apk.release()
    let extra = array[str, 1]("--single-file")
    var first_result = build_fixture_apk(
        self_path, root, fixture_dir, cache_apk.as_str(), extra.as_span(),
        span[process_mod.EnvironmentEntry](),
    )
    if first_result.status.exit_code != 0 or first_result.status.term_signal != 0:
        let message = failure_from_capture(first_result, "android cache build")
        common_mod.release_capture_result(ref_of(first_result))
        return Option[string.String].some(value = message)
    common_mod.release_capture_result(ref_of(first_result))
    var second_result = build_fixture_apk(
        self_path, root, fixture_dir, cache_apk.as_str(), extra.as_span(),
        span[process_mod.EnvironmentEntry](),
    )
    if second_result.status.exit_code != 0 or second_result.status.term_signal != 0:
        let message = failure_from_capture(second_result, "android cached build")
        common_mod.release_capture_result(ref_of(second_result))
        return Option[string.String].some(value = message)
    let cached = (
        second_result.stderr.as_str().contains_substring("[cached]")
        or second_result.stdout.as_str().contains_substring("[cached]")
    )
    common_mod.release_capture_result(ref_of(second_result))
    if not cached:
        return Option[string.String].some(
            value = string.String.from_str("second identical single-file Android build was not reported as [cached]")
        )

    var asset_path = path_ops.join(fixture_dir, "assets/smoke.txt")
    defer: asset_path.release()
    match write_file_checked(asset_path.as_str(), "ok \n"):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    var third_result = build_fixture_apk(
        self_path, root, fixture_dir, cache_apk.as_str(), extra.as_span(),
        span[process_mod.EnvironmentEntry](),
    )
    let third_cached = (
        third_result.status.exit_code == 0
        and third_result.status.term_signal == 0
        and (
            third_result.stderr.as_str().contains_substring("[cached]")
            or third_result.stdout.as_str().contains_substring("[cached]")
        )
    )
    let third_ok = third_result.status.exit_code == 0 and third_result.status.term_signal == 0
    var third_message = if third_ok: string.String.create() else: failure_from_capture(
        third_result, "android asset cache invalidation build"
    )
    common_mod.release_capture_result(ref_of(third_result))
    match write_file_checked(asset_path.as_str(), "ok\n"):
        Option.some as failed:
            third_message.release()
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass
    if not third_ok:
        return Option[string.String].some(value = third_message)
    third_message.release()
    if third_cached:
        return Option[string.String].some(
            value = string.String.from_str("asset content change did not invalidate the single-file Android cache")
        )
    return Option[string.String].none


function exercise_clean_outputs(
    self_path: str,
    root: str,
    fixture_dir: str,
    temp_dir: str,
) -> Option[string.String]:
    var clean_base = path_ops.join(temp_dir, "android-smoke-clean")
    defer: clean_base.release()
    var clean_apk = string.String.from_str(clean_base.as_str())
    defer: clean_apk.release()
    clean_apk.append(".apk")
    var clean_idsig = string.String.from_str(clean_apk.as_str())
    defer: clean_idsig.release()
    clean_idsig.append(".idsig")
    let extra = array[str, 1]("--no-cache")
    var build_result = build_fixture_apk(
        self_path, root, fixture_dir, clean_base.as_str(), extra.as_span(),
        span[process_mod.EnvironmentEntry](),
    )
    if build_result.status.exit_code != 0 or build_result.status.term_signal != 0:
        var message = failure_from_capture(build_result, "extensionless android build")
        common_mod.release_capture_result(ref_of(build_result))
        return Option[string.String].some(value = message)
    common_mod.release_capture_result(ref_of(build_result))
    if not fs.is_file(clean_apk.as_str()):
        return Option[string.String].some(
            value = string.String.from_str("extensionless Android output did not normalize to .apk")
        )
    var clean_cmd = vec.Vec[string.String].create()
    defer: common_mod.release_arg_strings(ref_of(clean_cmd))
    common_mod.push_arg(ref_of(clean_cmd), self_path)
    common_mod.push_arg(ref_of(clean_cmd), "build")
    common_mod.push_arg(ref_of(clean_cmd), fixture_dir)
    common_mod.push_arg(ref_of(clean_cmd), "-I")
    common_mod.push_arg(ref_of(clean_cmd), root)
    common_mod.push_arg(ref_of(clean_cmd), "--platform")
    common_mod.push_arg(ref_of(clean_cmd), "android")
    common_mod.push_arg(ref_of(clean_cmd), "-o")
    common_mod.push_arg(ref_of(clean_cmd), clean_base.as_str())
    common_mod.push_arg(ref_of(clean_cmd), "--clean")
    var clean_result = common_mod.run_capture_strings(ref_of(clean_cmd), root, 60, false)
    if clean_result.status.exit_code != 0 or clean_result.status.term_signal != 0:
        let message = failure_from_capture(clean_result, "android --clean")
        common_mod.release_capture_result(ref_of(clean_result))
        return Option[string.String].some(value = message)
    common_mod.release_capture_result(ref_of(clean_result))
    if fs.exists(clean_apk.as_str()) or fs.exists(clean_idsig.as_str()):
        return Option[string.String].some(
            value = string.String.from_str("android --clean left the .apk or .idsig artifact behind")
        )
    return Option[string.String].none


function cleanup_temp(path: str, keep: bool) -> void:
    if keep:
        var line = string.String.create()
        line.append("kept fixture: ")
        line.append(path)
        io.print_line(line.as_str())
        line.release()
        return
    match fs.remove_tree(path):
        Result.failure as failure:
            var error = failure.error
            error.release()
        Result.success:
            pass


public function run(args: span[str]) -> int:
    var self_arg: Option[str] = Option[str].none
    var keep = false
    var verbose = false
    var no_device = false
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
        else if argument == "--no-device":
            no_device = true

    if missing_self_value:
        common_mod.die(2, "missing value for --self")
        return 2

    var root = common_mod.repo_root()
    defer: root.release()
    var self_path = resolve_self_path(root.as_str(), self_arg)
    defer: self_path.release()
    if not is_executable_file(self_path.as_str()):
        var message = common_mod.build_message(
            array[str, 3]("self compiler not found: ", self_path.as_str(), "")
        )
        io.print_err_line(message.as_str())
        return 1

    var sdk_owner = find_sdk() else:
        io.print_line("android smoke: skipped (Android SDK not found)")
        return 0
    defer: sdk_owner.release()
    if not sdk_has_ndk(sdk_owner.as_str()):
        io.print_line("android smoke: skipped (Android NDK not found)")
        return 0
    var tools_owner = find_build_tools(sdk_owner.as_str()) else:
        io.print_line("android smoke: skipped (Android build-tools >= 35.0.0 not found)")
        return 0
    defer: tools_owner.release()
    if not sdk_has_platform_jar(sdk_owner.as_str(), 36):
        io.print_line("android smoke: skipped (Android platform android-36 not installed)")
        return 0

    var adb = find_adb(sdk_owner.as_str())
    defer: adb.release()
    var selection = select_device(adb.as_str())
    defer: selection.serial.release()
    var abi_owner = string.String.create()
    defer: abi_owner.release()
    abi_owner.append("arm64-v8a")
    var run_device = selection.available and not no_device
    if run_device:
        match detect_device_abi(adb.as_str(), selection.serial.as_str()):
            Option.some as detected:
                abi_owner.release()
                abi_owner = detected.value
            Option.none:
                run_device = false
                if selection.explicit:
                    io.print_line("android smoke: device=skipped (unsupported device ABI)")
                    selection.explicit = false

    var temp_dir = string.String.create()
    defer: temp_dir.release()
    match fs.create_temporary_directory_in_system_temp("android-smoke"):
        Result.success as payload:
            temp_dir = payload.value
        Result.failure as failure:
            var error = failure.error
            error.release()
            io.print_err_line("android smoke: cannot create temporary directory")
            return 1

    var fixture_dir = path_ops.join(temp_dir.as_str(), "fixture")
    defer: fixture_dir.release()
    var apk_path = path_ops.join(temp_dir.as_str(), "android-smoke.apk")
    defer: apk_path.release()

    match ensure_directory(fixture_dir.as_str()):
        Option.some as failed:
            cleanup_temp(temp_dir.as_str(), keep)
            io.print_err_line(failed.value.as_str())
            failed.value.release()
            return 1
        Option.none:
            pass
    match write_fixture(fixture_dir.as_str(), abi_owner.as_str(), ""):
        Option.some as failed:
            cleanup_temp(temp_dir.as_str(), keep)
            io.print_err_line(failed.value.as_str())
            failed.value.release()
            return 1
        Option.none:
            pass

    let no_cache = array[str, 1]("--no-cache")
    var build_result = build_fixture_apk(
        self_path.as_str(), root.as_str(), fixture_dir.as_str(), apk_path.as_str(),
        no_cache.as_span(), span[process_mod.EnvironmentEntry](),
    )
    if build_result.status.exit_code != 0 or build_result.status.term_signal != 0:
        var message = failure_from_capture(build_result, "android build")
        common_mod.release_capture_result(ref_of(build_result))
        cleanup_temp(temp_dir.as_str(), keep)
        io.print_err_line(message.as_str())
        message.release()
        return 1
    common_mod.release_capture_result(ref_of(build_result))
    if not fs.is_file(apk_path.as_str()):
        cleanup_temp(temp_dir.as_str(), keep)
        io.print_err_line("android smoke: compiler did not produce an APK")
        return 1

    match verify_apk(
        tools_owner.as_str(),
        apk_path.as_str(),
        abi_owner.as_str(),
        SMOKE_PACKAGE,
        SMOKE_ACTIVITY,
    ):
        Option.some as failed:
            cleanup_temp(temp_dir.as_str(), keep)
            io.print_err_line(failed.value.as_str())
            failed.value.release()
            return 1
        Option.none:
            pass

    match exercise_release_signing(
        self_path.as_str(), root.as_str(), temp_dir.as_str(), abi_owner.as_str(), tools_owner.as_str()
    ):
        Option.some as failed:
            cleanup_temp(temp_dir.as_str(), keep)
            io.print_err_line(failed.value.as_str())
            failed.value.release()
            return 1
        Option.none:
            pass
    match exercise_clean_outputs(
        self_path.as_str(), root.as_str(), fixture_dir.as_str(), temp_dir.as_str()
    ):
        Option.some as failed:
            cleanup_temp(temp_dir.as_str(), keep)
            io.print_err_line(failed.value.as_str())
            failed.value.release()
            return 1
        Option.none:
            pass
    match exercise_cache_reuse(
        self_path.as_str(), root.as_str(), fixture_dir.as_str(), temp_dir.as_str()
    ):
        Option.some as failed:
            cleanup_temp(temp_dir.as_str(), keep)
            io.print_err_line(failed.value.as_str())
            failed.value.release()
            return 1
        Option.none:
            pass

    match exercise_native_smoke(
        self_path.as_str(),
        root.as_str(),
        temp_dir.as_str(),
        abi_owner.as_str(),
        tools_owner.as_str(),
        adb.as_str(),
        ref_of(selection),
        run_device,
        verbose,
    ):
        Option.some as failed:
            cleanup_temp(temp_dir.as_str(), keep)
            io.print_err_line(failed.value.as_str())
            failed.value.release()
            return 1
        Option.none:
            pass

    if run_device:
        match exercise_device(adb.as_str(), ref_of(selection), apk_path.as_str(), verbose):
            Option.some as failed:
                cleanup_temp(temp_dir.as_str(), keep)
                io.print_err_line(failed.value.as_str())
                failed.value.release()
                return 1
            Option.none:
                pass
    if verbose:
        var line = string.String.create()
        line.append("android smoke: abi=")
        line.append(abi_owner.as_str())
        io.print_line(line.as_str())
        line.release()
        io.print_line("android smoke: release-signing=ok")
        io.print_line("android smoke: clean=ok")
        io.print_line("android smoke: cache=ok")

    io.print_line("android smoke: ok")
    cleanup_temp(temp_dir.as_str(), keep)
    return 0
