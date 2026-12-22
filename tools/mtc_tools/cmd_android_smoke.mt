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
                    if valid and (best.len == 0 or name.value.compare(best.as_str()) > 0):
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
                if is_build_tools_dir(candidate.as_str()) and (best.len == 0 or name.value.compare(best.as_str()) > 0):
                    best.release()
                    best = string.String.from_str(name.value)
                candidate.release()
        index += 1
    if best.len == 0:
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


function write_fixture(dir: str, abi: str) -> Option[string.String]:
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
    match write_file_checked(package_path.as_str(), package_text.as_str()):
        Option.some as failed:
            return Option[string.String].some(value = failed.value)
        Option.none:
            pass

    let main_text = "import std.fs as fs\n"
        "import std.stdio as stdio\n\n"
        "function main(args: span[str]) -> int:\n"
        "    match fs.read_text(\"assets/smoke.txt\"):\n"
        "        Result.failure:\n"
        "            stdio.print_line(\"ANDROID_SMOKE_ASSET_FAIL\")\n"
        "            return 2\n"
        "        Result.success as payload:\n"
        "            var content = payload.value\n"
        "            defer: content.release()\n"
        "            if content.as_str().trim_ascii_whitespace() != \"ok\":\n"
        "                stdio.print_line(\"ANDROID_SMOKE_BAD_ASSET\")\n"
        "                return 3\n"
        "    stdio.print_line(\"ANDROID_SMOKE_OK\")\n"
        "    if args.len > 1:\n"
        "        stdio.print_line(args[1])\n"
        "    if args.len > 2:\n"
        "        stdio.print_line(args[2])\n"
        "    return 0\n"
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


function verify_apk(tools: str, apk_path: str, abi: str) -> Option[string.String]:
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
    if not text_value.contains_substring("package: name='com.mtlang.android_smoke'"):
        return Option[string.String].some(
            value = string.String.from_str("aapt2 badging is missing the expected package name")
        )
    if not text_value.contains_substring("launchable-activity: name='org.mtlang.runtime.ConsoleActivity'"):
        return Option[string.String].some(
            value = string.String.from_str("aapt2 badging is missing the console launchable activity")
        )
    if not text_value.contains_substring("native-code: '") or not text_value.contains_substring(abi):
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


function exercise_device(
    adb: str,
    selection: ref[DeviceSelection],
    apk_path: str,
    verbose: bool,
) -> Option[string.String]:
    let serial = selection.serial.as_str()
    var install_cmd = vec.Vec[string.String].create()
    defer: common_mod.release_arg_strings(ref_of(install_cmd))
    common_mod.push_arg(ref_of(install_cmd), adb)
    common_mod.push_arg(ref_of(install_cmd), "-s")
    common_mod.push_arg(ref_of(install_cmd), serial)
    common_mod.push_arg(ref_of(install_cmd), "install")
    common_mod.push_arg(ref_of(install_cmd), "-r")
    common_mod.push_arg(ref_of(install_cmd), apk_path)
    var install_result = common_mod.run_capture_strings(ref_of(install_cmd), ".", 120, false)
    if install_result.status.exit_code != 0 or install_result.status.term_signal != 0:
        var message = failure_from_capture(install_result, "adb install")
        common_mod.release_capture_result(ref_of(install_result))
        if not selection.explicit:
            var skipped = string.String.from_str("android smoke: device=skipped (")
            skipped.append(message.as_str())
            skipped.append(")")
            io.print_line(skipped.as_str())
            skipped.release()
            message.release()
            return Option[string.String].none
        return Option[string.String].some(value = message)
    common_mod.release_capture_result(ref_of(install_result))

    var token = make_token()
    defer: token.release()
    var spaced_arg = shell_quote_argument("two words")
    defer: spaced_arg.release()
    var start_cmd = vec.Vec[string.String].create()
    defer: common_mod.release_arg_strings(ref_of(start_cmd))
    common_mod.push_arg(ref_of(start_cmd), adb)
    common_mod.push_arg(ref_of(start_cmd), "-s")
    common_mod.push_arg(ref_of(start_cmd), serial)
    common_mod.push_arg(ref_of(start_cmd), "shell")
    common_mod.push_arg(ref_of(start_cmd), "am")
    common_mod.push_arg(ref_of(start_cmd), "start")
    common_mod.push_arg(ref_of(start_cmd), "-W")
    common_mod.push_arg(ref_of(start_cmd), "-n")
    var component = string.String.from_str(SMOKE_PACKAGE)
    defer: component.release()
    component.push_byte('/')
    component.append(SMOKE_ACTIVITY)
    common_mod.push_arg(ref_of(start_cmd), component.as_str())
    common_mod.push_arg(ref_of(start_cmd), "--ei")
    common_mod.push_arg(ref_of(start_cmd), "mtc_argc")
    common_mod.push_arg(ref_of(start_cmd), "2")
    common_mod.push_arg(ref_of(start_cmd), "--es")
    common_mod.push_arg(ref_of(start_cmd), "mtc_arg0")
    common_mod.push_arg(ref_of(start_cmd), token.as_str())
    common_mod.push_arg(ref_of(start_cmd), "--es")
    common_mod.push_arg(ref_of(start_cmd), "mtc_arg1")
    common_mod.push_arg(ref_of(start_cmd), spaced_arg.as_str())
    var start_result = common_mod.run_capture_strings(ref_of(start_cmd), ".", 60, false)
    defer: common_mod.release_capture_result(ref_of(start_result))
    if start_result.status.exit_code != 0 or start_result.status.term_signal != 0:
        return Option[string.String].some(value = failure_from_capture(start_result, "adb start activity"))
    if (
        start_result.stdout.as_str().contains_substring("Error:")
        or start_result.stdout.as_str().contains_substring("Error type")
    ):
        var message = string.String.from_str("adb start activity reported an error: ")
        message.append(start_result.stdout.as_str().trim_ascii_whitespace())
        return Option[string.String].some(value = message)

    let deadline = monotonic_ms() + 30000.0
    var last_log = string.String.create()
    defer: last_log.release()
    while true:
        var log_cmd = vec.Vec[string.String].create()
        defer: common_mod.release_arg_strings(ref_of(log_cmd))
        common_mod.push_arg(ref_of(log_cmd), adb)
        common_mod.push_arg(ref_of(log_cmd), "-s")
        common_mod.push_arg(ref_of(log_cmd), serial)
        common_mod.push_arg(ref_of(log_cmd), "logcat")
        common_mod.push_arg(ref_of(log_cmd), "-d")
        common_mod.push_arg(ref_of(log_cmd), "-s")
        common_mod.push_arg(ref_of(log_cmd), "MilkTea:I")
        var log_result = common_mod.run_capture_strings(ref_of(log_cmd), ".", 20, false)
        if log_result.status.exit_code == 0 and log_result.status.term_signal == 0:
            last_log.release()
            last_log = string.String.from_str(log_result.stdout.as_str())
            let text_value = last_log.as_str()
            if (
                text_value.contains_substring("ANDROID_SMOKE_OK")
                and text_value.contains_substring(token.as_str())
                and text_value.contains_substring("two words")
                and text_value.contains_substring("MTAPP_EXIT 0")
            ):
                common_mod.release_capture_result(ref_of(log_result))
                if verbose:
                    io.print_line("android smoke: device logcat matched")
                return Option[string.String].none
        common_mod.release_capture_result(ref_of(log_result))
        if monotonic_ms() >= deadline:
            var message = string.String.from_str("android device did not report ANDROID_SMOKE_OK/MTAPP_EXIT 0 within timeout")
            if last_log.len > 0:
                message.append("\n")
                message.append(last_log.as_str())
            return Option[string.String].some(value = message)
        time.sleep_milliseconds(300)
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
        io.print_line("android smoke: skipped (Android build-tools not found)")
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
    match write_fixture(fixture_dir.as_str(), abi_owner.as_str()):
        Option.some as failed:
            cleanup_temp(temp_dir.as_str(), keep)
            io.print_err_line(failed.value.as_str())
            failed.value.release()
            return 1
        Option.none:
            pass

    var build_cmd = vec.Vec[string.String].create()
    defer: common_mod.release_arg_strings(ref_of(build_cmd))
    common_mod.push_arg(ref_of(build_cmd), self_path.as_str())
    common_mod.push_arg(ref_of(build_cmd), "build")
    common_mod.push_arg(ref_of(build_cmd), fixture_dir.as_str())
    common_mod.push_arg(ref_of(build_cmd), "-I")
    common_mod.push_arg(ref_of(build_cmd), root.as_str())
    common_mod.push_arg(ref_of(build_cmd), "--platform")
    common_mod.push_arg(ref_of(build_cmd), "android")
    common_mod.push_arg(ref_of(build_cmd), "-o")
    common_mod.push_arg(ref_of(build_cmd), apk_path.as_str())
    common_mod.push_arg(ref_of(build_cmd), "--no-cache")
    var build_result = common_mod.run_capture_strings(ref_of(build_cmd), root.as_str(), 600, false)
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

    match verify_apk(tools_owner.as_str(), apk_path.as_str(), abi_owner.as_str()):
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

    io.print_line("android smoke: ok")
    cleanup_temp(temp_dir.as_str(), keep)
    return 0
