## On-disk store for serialized module interfaces (`.mti`).
##
## Interfaces live under
## `<mtc cache root>/interfaces/<module>-<module-path-hash>.mti`, so modules
## with the same logical name in different projects cannot collide.  Writes are
## atomic via a sibling temporary file, and reads validate the header and
## embedded source through `mtc.loader.interface.parse_interface`.

import std.fs as fs
import std.libc as libc
import std.path as path_ops
import std.str as text
import std.string as string

import mtc.loader.interface as interface_mod
import mtc.loader.path_resolver as resolver

const INTERFACE_DIR_NAME: str = "interfaces"


## True when an interface header was produced by this compiler build and for
## the active target platform.
public function header_matches(iface: interface_mod.ParsedInterface, platform: resolver.Platform) -> bool:
    var identity = compiler_identity()
    defer: identity.release()
    return (
        iface.compiler_identity.as_str() == identity.as_str()
        and iface.platform.as_str() == resolver.platform_suffix(platform)
    )

var cached_compiler_identity_ready: bool = false
var cached_compiler_identity_text: str = ""


## Content identity of the running compiler executable.  Shared with the build
## cache so generated artifacts and `.mti` interfaces from different compiler
## builds never mix.
public function compiler_identity() -> string.String:
    if cached_compiler_identity_ready:
        return string.String.from_str(cached_compiler_identity_text)
    var computed_text: str = "unknown-exe"
    match fs.read_bytes("/proc/self/exe"):
        Result.success as payload:
            var bytes = payload.value
            let view = unsafe: str(data = ptr[char]<-bytes.data, len = bytes.len)
            var digest = interface_mod.hash_text(view)
            bytes.release()
            computed_text = digest.as_str()
        Result.failure as failure:
            var error = failure.error
            error.release()
    cached_compiler_identity_text = computed_text
    cached_compiler_identity_ready = true
    return string.String.from_str(computed_text)


## Cache root: the checkout's `tmp/mtc-cache` when the compiler runs from a
## source tree containing `std/`, otherwise `$XDG_CACHE_HOME/milk_tea/mtc-cache`
## or `~/.cache/milk_tea/mtc-cache` (the same root `build_cache` uses).
function interfaces_cache_root() -> string.String:
    match fs.canonicalize("/proc/self/exe"):
        Result.success as exe_payload:
            var exe = exe_payload.value
            defer: exe.release()
            match fs.find_ancestor_containing(exe.as_str(), "std"):
                Option.some as root_payload:
                    var root = root_payload.value
                    defer: root.release()
                    return path_ops.join(root.as_str(), "tmp/mtc-cache")
                Option.none:
                    pass
        Result.failure as exe_failure:
            var exe_error = exe_failure.error
            exe_error.release()

    let xdg = libc.get_environment_variable("XDG_CACHE_HOME")
    if xdg != null:
        let xdg_path = text.cstr_as_str(xdg)
        if xdg_path.len > 0:
            return path_ops.join(xdg_path, "milk_tea/mtc-cache")
    let home = libc.get_environment_variable("HOME")
    if home != null:
        let home_path = text.cstr_as_str(home)
        if home_path.len > 0:
            return path_ops.join(home_path, ".cache/milk_tea/mtc-cache")
    return string.String.from_str("/tmp/milk_tea-mtc-cache")


public function interfaces_root() -> string.String:
    var root = interfaces_cache_root()
    var joined = path_ops.join(root.as_str(), INTERFACE_DIR_NAME)
    root.release()
    return joined


## Path of a module's cached interface.  Module names use `.` separators and
## identifier bytes only, so they are safe path components; the module source
## path hash separates projects that both define a module with the same name.
public function interface_path(module_name: str, module_path: str) -> string.String:
    var root = interfaces_root()
    defer: root.release()
    var path_hash = interface_mod.hash_text(module_path)
    defer: path_hash.release()
    var filename = string.String.create()
    defer: filename.release()
    filename.append(module_name)
    filename.push_byte('-')
    filename.append(path_hash.as_str())
    filename.append(".mti")
    return path_ops.join(root.as_str(), filename.as_str())


## Write one interface text atomically.  Returns true when the file exists at
## the destination afterward.
public function write_interface_text(module_name: str, module_path: str, text: str) -> bool:
    var root = interfaces_root()
    defer: root.release()
    match fs.create_directories(root.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success:
            pass
    var destination = interface_path(module_name, module_path)
    defer: destination.release()
    var temporary: string.String
    match fs.create_temporary_file(root.as_str(), "mti-", ".tmp"):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return false
        Result.success as payload:
            temporary = payload.value
    defer: temporary.release()
    match fs.write_text(temporary.as_str(), text):
        Result.failure as failure:
            var error = failure.error
            error.release()
            let _removed = fs.remove(temporary.as_str())
            return false
        Result.success:
            pass
    match fs.rename(temporary.as_str(), destination.as_str()):
        Result.success:
            return true
        Result.failure as failure:
            var error = failure.error
            error.release()
            let _removed = fs.remove(temporary.as_str())
            return false


## Load and parse a cached module interface, or none when absent/invalid.
public function read_cached_interface(module_name: str, module_path: str) -> Option[interface_mod.ParsedInterface]:
    var path = interface_path(module_name, module_path)
    defer: path.release()
    if not fs.is_file(path.as_str()):
        return Option[interface_mod.ParsedInterface].none
    match fs.read_text(path.as_str()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            return Option[interface_mod.ParsedInterface].none
        Result.success as payload:
            var text = payload.value
            defer: text.release()
            return interface_mod.parse_interface(text.as_str())
