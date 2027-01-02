## Package manifest lookup for module roots: the nearest ancestor
## `package.toml` and its `[package] source_root` (default `src`).
##
## Mirrors Ruby's `ModuleRoots.package_root_for_path` + `PackageGraph#source_roots`,
## which make a package's own modules resolvable by their bare names — with
## `SimpleGame/package.toml` (`source_root = "src"`), `import game` resolves
## `SimpleGame/src/game.mt` for a file anywhere inside the package.

import std.fs as fs
import std.path as path_ops
import std.str
import std.string as string
import std.toml as toml
import std.vec as vec

import mtc.loader.path_resolver as resolver
import mtc.target as target_mod

const DEFAULT_SOURCE_ROOT: str = "src"


## The `<package_dir>/<source_root>` directory of the nearest ancestor
## `package.toml` containing `path`, when that directory exists.
## Owned; the caller releases.
public function package_source_root_for_path(path: str) -> Option[string.String]:
    if path.len == 0:
        return Option[string.String].none

    var current = if fs.is_directory(path): path else: path_ops.dirname(path)
    while true:
        var manifest = path_ops.join(current, "package.toml")
        defer: manifest.release()
        if fs.is_file(manifest.as_str()):
            return source_root_in_manifest(current, manifest.as_str())

        let parent = path_ops.dirname(current)
        if parent.equal(current):
            return Option[string.String].none
        current = parent


## Read `[package] source_root` (default `src`) from a manifest and join it
## onto the package directory.
function source_root_in_manifest(package_dir: str, manifest_path: str) -> Option[string.String]:
    match fs.read_text(manifest_path):
        Result.success as payload:
            var text = payload.value
            defer: text.release()

            var source_root = string.String.from_str(DEFAULT_SOURCE_ROOT)
            defer: source_root.release()

            match toml.parse(text.as_str()):
                Result.success as document:
                    defer: document.value.release()
                    var di: ptr_uint = 0
                    while di < document.value.tables.len():
                        let entry = document.value.tables.get(di) else:
                            break
                        let table = unsafe: read(entry)
                        if table.name.as_str().equal("package"):
                            match table.entries.get_string("source_root"):
                                Option.some as value:
                                    if value.value.len > 0:
                                        source_root.release()
                                        source_root = string.String.from_str(value.value)
                                Option.none:
                                    pass
                            break
                        di += 1
                Result.failure as failure:
                    var parse_error = failure.error
                    parse_error.message.release()

            var joined = path_ops.join(package_dir, source_root.as_str())
            if fs.is_directory(joined.as_str()):
                return Option[string.String].some(value = joined)
            joined.release()
            return Option[string.String].none
        Result.failure as failure:
            var read_error = failure.error
            read_error.release()
            return Option[string.String].none


function platform_eligible_file(path: str, platform: resolver.Platform) -> bool:
    match resolver.platform_suffix_for_path(path):
        Option.some as suffix:
            if suffix.value == platform:
                return true
            if platform == resolver.Platform.android and suffix.value == resolver.Platform.linux:
                return true
            return false
        Option.none:
            return true


function relative_or_same(path: str, root: str) -> string.String:
    match path_ops.relative_path(path, root):
        Option.some as rel:
            return rel.value
        Option.none:
            return string.String.from_str(path)


function path_has_ignored_component(rel: str) -> bool:
    var start: ptr_uint = 0
    var i: ptr_uint = 0
    while i <= rel.len:
        if i == rel.len or rel.byte_at(i) == 47:
            let component = rel.slice(start, i - start)
            if component.len > 0 and component.byte_at(0) == 46:
                return true
            if (
                component.equal("build") or component.equal("dist")
                or component.equal("out") or component.equal("tmp")
                or component.equal("target") or component.equal("node_modules")
            ):
                return true
            start = i + 1
        i += 1
    return false


## Find the primary source file of a library package (no build.entry): prefer
## `<source_root>/<package_name>.mt` (or its platform variant), else the
## lexicographically first eligible module under the source root.
public function find_library_umbrella(
    source_root: str,
    package_name: str,
    platform: resolver.Platform,
) -> Option[string.String]:
    var candidate = path_ops.join(source_root, package_name)
    defer: candidate.release()
    var with_ext = string.String.create()
    defer: with_ext.release()
    with_ext.append(candidate.as_str())
    with_ext.append(".mt")
    var resolved = resolver.resolve_source_path(with_ext.as_str(), platform)
    if fs.is_file(resolved.as_str()):
        return Option[string.String].some(value = resolved)
    resolved.release()
    return Option[string.String].none()


public function find_library_primary(
    source_root: str,
    package_name: str,
    platform: resolver.Platform,
) -> Option[string.String]:
    match find_library_umbrella(source_root, package_name, platform):
        Option.some as found:
            return Option[string.String].some(value = found.value)
        Option.none:
            pass

    match fs.list_files_recursive(source_root):
        Result.success as payload:
            var entries = payload.value
            defer: entries.release()
            var best: Option[string.String] = Option[string.String].none
            var index: ptr_uint = 0
            while index < entries.len():
                let name = entries.get(index) else:
                    break
                if not name.ends_with(".mt") or not platform_eligible_file(name, platform):
                    index += 1
                    continue
                var rel = relative_or_same(name, source_root)
                defer: rel.release()
                if path_has_ignored_component(rel.as_str()):
                    index += 1
                    continue
                if not best.is_some():
                    best = Option[string.String].some(value = string.String.from_str(name))
                index += 1
            return best
        Result.failure:
            return Option[string.String].none

## The package identity and build settings the build CLI consumes — the subset
## of the host's `PackageManifest::DataView`
## (`lib/milk_tea/packages/manifest.rb`) that `build`/`run`/`test` read.
public enum PackageKind: ubyte
    application = 0
    library = 1

public struct PackageBuild:
    root_dir: string.String
    manifest_path: string.String
    name: string.String
    kind: PackageKind
    source_root: string.String
    source_path: Option[string.String]
    ## Canonical names (`debug`/`release`, `linux`/`windows`/`wasm`/`android`).
    profile: str
    platform: str
    output_path: Option[string.String]
    ## Absolute `build.assets` paths, in manifest order.
    assets: vec.Vec[string.String]
    html_template: Option[string.String]
    ## True for `build.freestanding = true`.
    freestanding: bool
    ## `build.target` triple/profile when configured.
    target: Option[string.String]
    ## Absolute `build.linker_script` path when configured.
    linker_script: Option[string.String]
    ## Absolute `build.sources` paths, in manifest order.
    sources: vec.Vec[string.String]
    ## Extra C compiler/linker flags from `build.compiler_flags`, in order.
    compiler_flags: vec.Vec[string.String]
    ## Android packaging settings from `[android]`.
    android_package: Option[string.String]
    android_label: Option[string.String]
    android_min_sdk: int
    android_target_sdk: int
    android_version_code: int
    android_version_name: Option[string.String]
    ## Canonical Android ABIs from `[android] abi` (default `arm64-v8a`).
    android_abis: vec.Vec[string.String]
    ## Canonical `[android] format`: `apk`/`aab`.
    android_format: str
    ## Canonical `[android] orientation` (default `unspecified`).
    android_orientation: str
    ## Canonical `[android] activity`: `auto`/`console`/`native`.
    android_activity: str
    ## Extra manifest permissions, normalized to `android.permission.*` or a
    ## fully-qualified custom permission name.
    android_permissions: vec.Vec[string.String]
    ## Canonical `[android] signing`: `debug`/`release`.
    android_signing: str
    android_keystore: Option[string.String]
    android_key_alias: Option[string.String]
    android_keystore_password_env: Option[string.String]
    android_key_password_env: Option[string.String]


extending PackageBuild:
    public editable function release() -> void:
        this.root_dir.release()
        this.manifest_path.release()
        this.name.release()
        this.source_root.release()
        match this.source_path:
            Option.some as source:
                source.value.release()
            Option.none:
                pass
        match this.output_path:
            Option.some as output:
                output.value.release()
            Option.none:
                pass
        match this.html_template:
            Option.some as template:
                template.value.release()
            Option.none:
                pass
        match this.target:
            Option.some as target_name:
                target_name.value.release()
            Option.none:
                pass
        match this.linker_script:
            Option.some as link_script:
                link_script.value.release()
            Option.none:
                pass
        var i: ptr_uint = 0
        while i < this.assets.len():
            let asset = this.assets.get(i) else:
                break
            unsafe:
                read(asset).release()
            i += 1
        this.assets.release()
        i = 0
        while i < this.sources.len():
            let source = this.sources.get(i) else:
                break
            unsafe:
                read(source).release()
            i += 1
        this.sources.release()
        i = 0
        while i < this.compiler_flags.len():
            let flag = this.compiler_flags.get(i) else:
                break
            unsafe:
                read(flag).release()
            i += 1
        this.compiler_flags.release()
        match this.android_package:
            Option.some as package_name:
                package_name.value.release()
            Option.none:
                pass
        match this.android_label:
            Option.some as label:
                label.value.release()
            Option.none:
                pass
        match this.android_version_name:
            Option.some as version_name:
                version_name.value.release()
            Option.none:
                pass
        var abi_index: ptr_uint = 0
        while abi_index < this.android_abis.len():
            let abi = this.android_abis.get(abi_index) else:
                break
            unsafe:
                read(abi).release()
            abi_index += 1
        this.android_abis.release()
        var android_index: ptr_uint = 0
        while android_index < this.android_permissions.len():
            let permission = this.android_permissions.get(android_index) else:
                break
            unsafe:
                read(permission).release()
            android_index += 1
        this.android_permissions.release()
        match this.android_keystore:
            Option.some as keystore:
                keystore.value.release()
            Option.none:
                pass
        match this.android_key_alias:
            Option.some as alias:
                alias.value.release()
            Option.none:
                pass
        match this.android_keystore_password_env:
            Option.some as env_name:
                env_name.value.release()
            Option.none:
                pass
        match this.android_key_password_env:
            Option.some as env_name:
                env_name.value.release()
            Option.none:
                pass


## Load the manifest governing `path` (absolute): a directory operand uses its
## own `package.toml`; a file operand uses the nearest ancestor manifest only
## when that manifest's entry resolves to the file — the host's
## `use_package_build_for?` rule.  `Ok(none)` means "not a package build".
public function load_package_for(path: str) -> Result[Option[PackageBuild], string.String]:
    var root_owner = string.String.create()
    defer: root_owner.release()
    var manifest_owner = string.String.create()
    defer: manifest_owner.release()
    var found = false

    if fs.is_directory(path):
        var candidate = path_ops.join(path, "package.toml")
        defer: candidate.release()
        if fs.is_file(candidate.as_str()):
            root_owner.append(path)
            manifest_owner.append(candidate.as_str())
            found = true
    else:
        var current: str = path_ops.dirname(path)
        while true:
            var candidate = path_ops.join(current, "package.toml")
            if fs.is_file(candidate.as_str()):
                root_owner.append(current)
                manifest_owner.append(candidate.as_str())
                candidate.release()
                found = true
                break
            candidate.release()
            let parent = path_ops.dirname(current)
            if parent.equal(current):
                break
            current = parent

    if not found:
        return Result[Option[PackageBuild], string.String].success(value = Option[PackageBuild].none)

    return parse_package_manifest(path, root_owner.as_str(), manifest_owner.as_str(), false)


## Load the nearest governing manifest regardless of whether `path` resolves to
## the manifest's build entry (the query/verify scope view).  A directory uses
## its own `package.toml`; a file uses the nearest ancestor manifest.  Returns
## `Ok(none)` only when no manifest exists.
public function load_package_manifest_for(path: str) -> Result[Option[PackageBuild], string.String]:
    var root_owner = string.String.create()
    defer: root_owner.release()
    var manifest_owner = string.String.create()
    defer: manifest_owner.release()
    var found = false

    if fs.is_directory(path):
        var candidate = path_ops.join(path, "package.toml")
        defer: candidate.release()
        if fs.is_file(candidate.as_str()):
            root_owner.append(path)
            manifest_owner.append(candidate.as_str())
            found = true
    else:
        var current: str = path_ops.dirname(path)
        while true:
            var candidate = path_ops.join(current, "package.toml")
            if fs.is_file(candidate.as_str()):
                root_owner.append(current)
                manifest_owner.append(candidate.as_str())
                candidate.release()
                found = true
                break
            candidate.release()
            let parent = path_ops.dirname(current)
            if parent.equal(current):
                break
            current = parent

    if not found:
        return Result[Option[PackageBuild], string.String].success(value = Option[PackageBuild].none)

    return parse_package_manifest(path, root_owner.as_str(), manifest_owner.as_str(), true)


function find_toml_table(document: ref[toml.Document], name: str) -> ptr[toml.Table]?:
    var i: ptr_uint = 0
    while i < document.tables.len():
        let table = document.tables.get(i) else:
            break
        unsafe:
            if read(table).name.as_str().equal(name):
                return table
        i += 1
    return null


function table_string(table: ptr[toml.Table]?, key: str) -> Option[str]:
    if table == null:
        return Option[str].none
    unsafe:
        return read(table).entries.get_string(key)


function table_array(table: ptr[toml.Table]?, key: str) -> ptr[toml.Array]?:
    if table == null:
        return null
    unsafe:
        return read(table).entries.get_array(key)


function table_bool(table: ptr[toml.Table]?, key: str) -> Option[bool]:
    if table == null:
        return Option[bool].none
    unsafe:
        return read(table).entries.get_boolean(key)


## `File.expand_path(value, root)`: absolute values stand, relative ones join.
function resolve_under(root: str, value: str) -> string.String:
    if path_ops.is_absolute(value):
        return string.String.from_str(value)
    return path_ops.join(root, value)


function parse_package_manifest(
    operand: str,
    root: str,
    manifest: str,
    allow_any: bool,
) -> Result[Option[PackageBuild], string.String]:
    var text_owner: string.String
    match fs.read_text(manifest):
        Result.failure as read_failure:
            var read_error = read_failure.error
            var message = string.String.from_str("invalid package.toml at ")
            message.append(manifest)
            message.append(": ")
            message.append(read_error.message.as_str())
            read_error.release()
            return Result[Option[PackageBuild], string.String].failure(error = message)
        Result.success as payload:
            text_owner = payload.value
    defer: text_owner.release()

    var document: toml.Document
    match toml.parse(text_owner.as_str()):
        Result.failure as parse_failure:
            var parse_error = parse_failure.error
            var message = string.String.from_str("invalid package.toml at ")
            message.append(manifest)
            message.append(": ")
            message.append(parse_error.message.as_str())
            parse_error.release()
            return Result[Option[PackageBuild], string.String].failure(error = message)
        Result.success as parsed:
            document = parsed.value

    let package_table = find_toml_table(ref_of(document), "package")
    let build_table = find_toml_table(ref_of(document), "build")
    let profile_table = find_toml_table(ref_of(document), "profile")
    let platform_table = find_toml_table(ref_of(document), "platform")
    let android_table = find_toml_table(ref_of(document), "android")

    var name = string.String.create()
    match table_string(package_table, "name"):
        Option.some as declared:
            if declared.value.len > 0:
                name.append(declared.value)
        Option.none:
            pass
    if name.len() == 0:
        name.append(path_ops.basename(root))

    var kind_text: str = "application"
    match table_string(package_table, "kind"):
        Option.some as declared_kind:
            kind_text = declared_kind.value
        Option.none:
            match table_string(build_table, "type"):
                Option.some as declared_type:
                    kind_text = declared_type.value
                Option.none:
                    pass
    var kind = PackageKind.application
    if kind_text == "library" or kind_text == "lib":
        kind = PackageKind.library
    else if not (kind_text == "" or kind_text == "application" or kind_text == "app" or kind_text == "executable"):
        var message = string.String.from_str("unknown package kind ")
        message.append(kind_text)
        message.append("; expected application|library")
        name.release()
        return Result[Option[PackageBuild], string.String].failure(error = message)

    var source_root_value = string.String.create()
    match table_string(package_table, "source_root"):
        Option.some as declared_root:
            if declared_root.value.len > 0:
                source_root_value.append(declared_root.value)
        Option.none:
            pass
    if source_root_value.len() == 0:
        var conventional = path_ops.join(root, "src")
        let has_src = fs.is_directory(conventional.as_str())
        conventional.release()
        if has_src:
            source_root_value.append("src")
        else:
            source_root_value.append(".")
    var source_root_abs = resolve_under(root, source_root_value.as_str())
    if not fs.is_directory(source_root_abs.as_str()):
        var message = string.String.from_str("package.source_root not found: ")
        message.append(source_root_value.as_str())
        message.append(" (resolved to ")
        message.append(source_root_abs.as_str())
        message.append(")")
        source_root_value.release()
        source_root_abs.release()
        name.release()
        return Result[Option[PackageBuild], string.String].failure(error = message)

    var profile: str = "debug"
    var profile_value: Option[str] = table_string(build_table, "profile")
    if profile_value.is_none():
        profile_value = table_string(profile_table, "default")
    match profile_value:
        Option.some as declared_profile:
            match normalize_package_profile(declared_profile.value):
                Option.some as canonical:
                    profile = canonical.value
                Option.none:
                    var message = string.String.from_str("unknown profile ")
                    message.append(declared_profile.value)
                    message.append("; expected debug|release")
                    source_root_value.release()
                    source_root_abs.release()
                    name.release()
                    return Result[Option[PackageBuild], string.String].failure(error = message)
        Option.none:
            pass

    var platform: str = "linux"
    var platform_value: Option[str] = table_string(build_table, "platform")
    if platform_value.is_none():
        platform_value = table_string(platform_table, "default")
    match platform_value:
        Option.some as declared_platform:
            match normalize_package_platform(declared_platform.value):
                Option.some as canonical:
                    platform = canonical.value
                Option.none:
                    var message = string.String.from_str("unknown platform ")
                    message.append(declared_platform.value)
                    message.append("; expected linux|windows|wasm|android")
                    source_root_value.release()
                    source_root_abs.release()
                    name.release()
                    return Result[Option[PackageBuild], string.String].failure(error = message)
        Option.none:
            pass

    var source_path: Option[string.String] = Option[string.String].none
    if kind != PackageKind.library:
        match table_string(build_table, "entry"):
            Option.some as declared_entry:
                var entry_abs = resolve_under(root, declared_entry.value)
                if not fs.is_file(entry_abs.as_str()):
                    var message = string.String.from_str("build.entry not found: ")
                    message.append(declared_entry.value)
                    message.append(" (resolved to ")
                    message.append(entry_abs.as_str())
                    message.append(")")
                    entry_abs.release()
                    source_root_value.release()
                    source_root_abs.release()
                    name.release()
                    return Result[Option[PackageBuild], string.String].failure(error = message)
                source_path = Option[string.String].some(value = entry_abs)
            Option.none:
                var default_main = path_ops.join(root, "src/main.mt")
                if fs.is_file(default_main.as_str()):
                    source_path = Option[string.String].some(value = default_main)
                else:
                    default_main.release()
                    if not allow_any and fs.is_file(operand) and path_within(operand, root):
                        source_path = Option[string.String].some(value = string.String.from_str(operand))

    # The host's `use_package_build_for?` requires a resolved entry (a library
    # package or one with no entry/`src/main.mt` is not a package build), and a
    # file operand must be that entry.  The scope-view loader accepts any
    # package manifest.
    var applies = true
    if not allow_any:
        match source_path:
            Option.none:
                applies = false
            Option.some as declared_source:
                if not fs.is_directory(operand) and not path_ops.basename(operand).equal("package.toml"):
                    if not declared_source.value.as_str().equal(operand):
                        applies = false
    if not applies:
        source_root_value.release()
        source_root_abs.release()
        name.release()
        match source_path:
            Option.some as owned_source:
                owned_source.value.release()
            Option.none:
                pass
        return Result[Option[PackageBuild], string.String].success(value = Option[PackageBuild].none)

    source_root_value.release()
    match finish_package_build(
        root, manifest, build_table, android_table, name, kind, source_root_abs, source_path, profile, platform
    ):
        Result.success as built:
            return Result[Option[PackageBuild], string.String].success(value = built.value)
        Result.failure as failure:
            name.release()
            source_root_abs.release()
            match source_path:
                Option.some as owned_source:
                    owned_source.value.release()
                Option.none:
                    pass
            return Result[Option[PackageBuild], string.String].failure(error = failure.error)


## Parsed `[android]` packaging settings, owned by the caller until either
## transferred to PackageBuild or released on a parse error.
struct AndroidSettings:
    package_name: Option[string.String]
    label: Option[string.String]
    min_sdk: int
    target_sdk: int
    version_code: int
    version_name: Option[string.String]
    abis: vec.Vec[string.String]
    format: str
    orientation: str
    activity: str
    permissions: vec.Vec[string.String]
    signing: str
    keystore: Option[string.String]
    key_alias: Option[string.String]
    keystore_password_env: Option[string.String]
    key_password_env: Option[string.String]


function release_optional_android_string(opt: ref[Option[string.String]]) -> void:
    match read(opt):
        Option.some as owned:
            owned.value.release()
        Option.none:
            pass


function release_owned_string_list(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let value = values.get(index) else:
            break
        unsafe: read(value).release()
        index += 1
    values.release()


function release_android_settings(settings: ref[AndroidSettings]) -> void:
    release_optional_android_string(ref_of(settings.package_name))
    release_optional_android_string(ref_of(settings.label))
    release_optional_android_string(ref_of(settings.version_name))
    release_owned_string_list(ref_of(settings.abis))
    release_owned_string_list(ref_of(settings.permissions))
    release_optional_android_string(ref_of(settings.keystore))
    release_optional_android_string(ref_of(settings.key_alias))
    release_optional_android_string(ref_of(settings.keystore_password_env))
    release_optional_android_string(ref_of(settings.key_password_env))


function normalize_android_abi(value: str) -> Option[str]:
    if value == "" or value == "arm64" or value == "arm64-v8a" or value == "aarch64":
        return Option[str].some(value = "arm64-v8a")
    if value == "x86_64" or value == "x86-64":
        return Option[str].some(value = "x86_64")
    return Option[str].none


function normalize_android_format(value: str) -> Option[str]:
    if value == "" or value == "apk":
        return Option[str].some(value = "apk")
    if value == "aab" or value == "bundle":
        return Option[str].some(value = "aab")
    return Option[str].none


function normalize_android_orientation(value: str) -> Option[str]:
    if value == "" or value == "auto" or value == "unspecified":
        return Option[str].some(value = "unspecified")
    if (
        value == "portrait"
        or value == "landscape"
        or value == "sensor"
        or value == "sensorLandscape"
        or value == "sensorPortrait"
        or value == "reverseLandscape"
        or value == "reversePortrait"
        or value == "fullSensor"
        or value == "user"
        or value == "userPortrait"
        or value == "userLandscape"
        or value == "behind"
        or value == "nosensor"
        or value == "locked"
    ):
        return Option[str].some(value = value)
    return Option[str].none


function normalize_android_activity(value: str) -> Option[str]:
    if value == "" or value == "auto":
        return Option[str].some(value = "auto")
    if value == "console" or value == "cli":
        return Option[str].some(value = "console")
    if value == "native" or value == "game":
        return Option[str].some(value = "native")
    return Option[str].none


function normalize_android_signing(value: str) -> Option[str]:
    if value == "" or value == "debug":
        return Option[str].some(value = "debug")
    if value == "release":
        return Option[str].some(value = "release")
    return Option[str].none


function valid_android_dotted_name(value: str, min_segments: ptr_uint) -> bool:
    if value.len == 0:
        return false
    var segments: ptr_uint = 0
    var segment_len: ptr_uint = 0
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value == 46:
            if segment_len == 0:
                return false
            segments += 1
            segment_len = 0
        else:
            let upper = byte_value >= 65 and byte_value <= 90
            let lower = byte_value >= 97 and byte_value <= 122
            let digit = byte_value >= 48 and byte_value <= 57
            if segment_len == 0 and not (upper or lower):
                return false
            if not (upper or lower or digit or byte_value == 95):
                return false
            segment_len += 1
        index += 1
    if segment_len == 0:
        return false
    segments += 1
    return segments >= min_segments


function normalize_android_permission(value: str) -> Option[string.String]:
    let trimmed = value.trim_ascii_whitespace()
    if trimmed.len == 0:
        return Option[string.String].none
    var has_dot = false
    var index: ptr_uint = 0
    while index < trimmed.len:
        if trimmed.byte_at(index) == 46:
            has_dot = true
            break
        index += 1
    if has_dot:
        if not valid_android_dotted_name(trimmed, 2):
            return Option[string.String].none
        return Option[string.String].some(value = string.String.from_str(trimmed))
    var qualified = string.String.from_str("android.permission.")
    qualified.append(trimmed)
    if not valid_android_dotted_name(qualified.as_str(), 3):
        qualified.release()
        return Option[string.String].none
    return Option[string.String].some(value = qualified)


function push_android_permission(
    permissions: ref[vec.Vec[string.String]],
    normalized: string.String,
) -> void:
    var owned = normalized
    var index: ptr_uint = 0
    while index < permissions.len():
        let existing = permissions.get(index) else:
            break
        if unsafe: read(existing).as_str().equal(owned.as_str()):
            owned.release()
            return
        index += 1
    permissions.push(owned)


function push_android_abi(abis: ref[vec.Vec[string.String]], normalized: string.String) -> void:
    var owned = normalized
    var index: ptr_uint = 0
    while index < abis.len():
        let existing = abis.get(index) else:
            break
        if unsafe: read(existing).as_str().equal(owned.as_str()):
            owned.release()
            return
        index += 1
    abis.push(owned)


function table_integer(table: ptr[toml.Table]?, key: str) -> Option[long]:
    if table == null:
        return Option[long].none
    unsafe:
        return read(table).entries.get_integer(key)


function parse_android_settings(table: ptr[toml.Table]?, root: str) -> Result[AndroidSettings, string.String]:
    var settings = AndroidSettings(
        package_name = Option[string.String].none,
        label = Option[string.String].none,
        min_sdk = 28,
        target_sdk = 36,
        version_code = 1,
        version_name = Option[string.String].none,
        abis = vec.Vec[string.String].create(),
        format = "apk",
        orientation = "unspecified",
        activity = "auto",
        permissions = vec.Vec[string.String].create(),
        signing = "debug",
        keystore = Option[string.String].none,
        key_alias = Option[string.String].none,
        keystore_password_env = Option[string.String].none,
        key_password_env = Option[string.String].none,
    )

    match table_string(table, "package"):
        Option.some as declared:
            if declared.value.len == 0:
                var message = string.String.from_str("android.package must not be empty")
                release_android_settings(ref_of(settings))
                return Result[AndroidSettings, string.String].failure(error = message)
            if not valid_android_dotted_name(declared.value, 2):
                var message = string.String.from_str("invalid android.package ")
                message.append(declared.value)
                message.append("; expected a dotted Java package name such as com.example.app")
                release_android_settings(ref_of(settings))
                return Result[AndroidSettings, string.String].failure(error = message)
            settings.package_name = Option[string.String].some(value = string.String.from_str(declared.value))
        Option.none:
            pass

    match table_string(table, "label"):
        Option.some as declared:
            settings.label = Option[string.String].some(value = string.String.from_str(declared.value))
        Option.none:
            pass

    match table_string(table, "version_name"):
        Option.some as declared:
            if declared.value.len == 0:
                var message = string.String.from_str("android.version_name must not be empty")
                release_android_settings(ref_of(settings))
                return Result[AndroidSettings, string.String].failure(error = message)
            settings.version_name = Option[string.String].some(value = string.String.from_str(declared.value))
        Option.none:
            pass

    let abi_array = table_array(table, "abi")
    if abi_array != null:
        let values = unsafe: read(abi_array)
        var abi_index: ptr_uint = 0
        while abi_index < values.len():
            match values.get_string(abi_index):
                Option.some as raw:
                    match normalize_android_abi(raw.value):
                        Option.some as canonical:
                            push_android_abi(ref_of(settings.abis), string.String.from_str(canonical.value))
                        Option.none:
                            var message = string.String.from_str("unknown android.abi ")
                            message.append(raw.value)
                            message.append("; expected arm64-v8a|x86_64")
                            release_android_settings(ref_of(settings))
                            return Result[AndroidSettings, string.String].failure(error = message)
                Option.none:
                    release_android_settings(ref_of(settings))
                    return Result[AndroidSettings, string.String].failure(
                        error = string.String.from_str("android.abi entries must be strings")
                    )
            abi_index += 1
        if settings.abis.len() == 0:
            release_android_settings(ref_of(settings))
            return Result[AndroidSettings, string.String].failure(
                error = string.String.from_str("android.abi must contain at least one ABI")
            )
    else:
        match table_string(table, "abi"):
            Option.some as declared:
                match normalize_android_abi(declared.value):
                    Option.some as canonical:
                        push_android_abi(ref_of(settings.abis), string.String.from_str(canonical.value))
                    Option.none:
                        var message = string.String.from_str("unknown android.abi ")
                        message.append(declared.value)
                        message.append("; expected arm64-v8a|x86_64")
                        release_android_settings(ref_of(settings))
                        return Result[AndroidSettings, string.String].failure(error = message)
            Option.none:
                push_android_abi(ref_of(settings.abis), string.String.from_str("arm64-v8a"))

    match table_string(table, "format"):
        Option.some as declared:
            match normalize_android_format(declared.value):
                Option.some as canonical:
                    settings.format = canonical.value
                Option.none:
                    var message = string.String.from_str("unknown android.format ")
                    message.append(declared.value)
                    message.append("; expected apk|aab")
                    release_android_settings(ref_of(settings))
                    return Result[AndroidSettings, string.String].failure(error = message)
        Option.none:
            pass

    match table_string(table, "orientation"):
        Option.some as declared:
            match normalize_android_orientation(declared.value):
                Option.some as canonical:
                    settings.orientation = canonical.value
                Option.none:
                    var message = string.String.from_str("unknown android.orientation ")
                    message.append(declared.value)
                    message.append("; expected unspecified|portrait|landscape|sensor|sensorLandscape|sensorPortrait|reverseLandscape|reversePortrait|fullSensor|user|userPortrait|userLandscape|behind|nosensor|locked")
                    release_android_settings(ref_of(settings))
                    return Result[AndroidSettings, string.String].failure(error = message)
        Option.none:
            pass

    match table_string(table, "activity"):
        Option.some as declared:
            match normalize_android_activity(declared.value):
                Option.some as canonical:
                    settings.activity = canonical.value
                Option.none:
                    var message = string.String.from_str("unknown android.activity ")
                    message.append(declared.value)
                    message.append("; expected auto|console|native")
                    release_android_settings(ref_of(settings))
                    return Result[AndroidSettings, string.String].failure(error = message)
        Option.none:
            pass

    var permission_values = vec.Vec[str].create()
    defer: permission_values.release()
    let permission_array = table_array(table, "permissions")
    if permission_array != null:
        let values = unsafe: read(permission_array)
        var permission_index: ptr_uint = 0
        while permission_index < values.len():
            match values.get_string(permission_index):
                Option.some as raw:
                    permission_values.push(raw.value)
                Option.none:
                    var message = string.String.from_str("android.permissions entries must be strings")
                    release_android_settings(ref_of(settings))
                    return Result[AndroidSettings, string.String].failure(error = message)
            permission_index += 1
    else:
        match table_string(table, "permissions"):
            Option.some as raw:
                permission_values.push(raw.value)
            Option.none:
                pass
    var permission_index: ptr_uint = 0
    while permission_index < permission_values.len():
        let raw_permission = permission_values.get(permission_index) else:
            break
        match normalize_android_permission(unsafe: read(raw_permission)):
            Option.some as normalized:
                push_android_permission(ref_of(settings.permissions), normalized.value)
            Option.none:
                var message = string.String.from_str("invalid android.permissions entry ")
                message.append(unsafe: read(raw_permission))
                release_android_settings(ref_of(settings))
                return Result[AndroidSettings, string.String].failure(error = message)
        permission_index += 1

    match table_string(table, "signing"):
        Option.some as declared:
            match normalize_android_signing(declared.value):
                Option.some as canonical:
                    settings.signing = canonical.value
                Option.none:
                    var message = string.String.from_str("unknown android.signing ")
                    message.append(declared.value)
                    message.append("; expected debug|release")
                    release_android_settings(ref_of(settings))
                    return Result[AndroidSettings, string.String].failure(error = message)
        Option.none:
            pass

    match table_string(table, "keystore"):
        Option.some as declared:
            if declared.value.len == 0:
                var message = string.String.from_str("android.keystore must not be empty")
                release_android_settings(ref_of(settings))
                return Result[AndroidSettings, string.String].failure(error = message)
            settings.keystore = Option[string.String].some(value = resolve_under(root, declared.value))
        Option.none:
            pass

    match table_string(table, "key_alias"):
        Option.some as declared:
            if declared.value.len == 0:
                var message = string.String.from_str("android.key_alias must not be empty")
                release_android_settings(ref_of(settings))
                return Result[AndroidSettings, string.String].failure(error = message)
            settings.key_alias = Option[string.String].some(value = string.String.from_str(declared.value))
        Option.none:
            pass

    match table_string(table, "keystore_password_env"):
        Option.some as declared:
            if declared.value.len == 0:
                var message = string.String.from_str("android.keystore_password_env must not be empty")
                release_android_settings(ref_of(settings))
                return Result[AndroidSettings, string.String].failure(error = message)
            settings.keystore_password_env = Option[string.String].some(value = string.String.from_str(declared.value))
        Option.none:
            pass

    match table_string(table, "key_password_env"):
        Option.some as declared:
            if declared.value.len == 0:
                var message = string.String.from_str("android.key_password_env must not be empty")
                release_android_settings(ref_of(settings))
                return Result[AndroidSettings, string.String].failure(error = message)
            settings.key_password_env = Option[string.String].some(value = string.String.from_str(declared.value))
        Option.none:
            pass

    var integer_error = string.String.create()
    match table_integer(table, "min_sdk"):
        Option.some as value:
            if value.value < 21 or value.value > 2147483647:
                integer_error.append("android.min_sdk must be between 21 and 2147483647")
            else:
                settings.min_sdk = int<-value.value
        Option.none:
            pass
    if integer_error.len > 0:
        var message = string.String.from_str(integer_error.as_str())
        integer_error.release()
        release_android_settings(ref_of(settings))
        return Result[AndroidSettings, string.String].failure(error = message)
    integer_error.release()

    var target_error = string.String.create()
    match table_integer(table, "target_sdk"):
        Option.some as value:
            if value.value < settings.min_sdk or value.value > 2147483647:
                target_error.append("android.target_sdk must be at least android.min_sdk and at most 2147483647")
            else:
                settings.target_sdk = int<-value.value
        Option.none:
            if table != null and table_integer(table, "min_sdk").is_some() and settings.min_sdk > settings.target_sdk:
                settings.target_sdk = settings.min_sdk
    if target_error.len > 0:
        var message = string.String.from_str(target_error.as_str())
        target_error.release()
        release_android_settings(ref_of(settings))
        return Result[AndroidSettings, string.String].failure(error = message)
    target_error.release()

    var version_error = string.String.create()
    match table_integer(table, "version_code"):
        Option.some as value:
            if value.value < 1 or value.value > 2147483647:
                version_error.append("android.version_code must be between 1 and 2147483647")
            else:
                settings.version_code = int<-value.value
        Option.none:
            pass
    if version_error.len > 0:
        var message = string.String.from_str(version_error.as_str())
        version_error.release()
        release_android_settings(ref_of(settings))
        return Result[AndroidSettings, string.String].failure(error = message)
    version_error.release()

    if settings.signing == "release":
        if settings.keystore.is_none():
            var message = string.String.from_str("android.keystore is required when android.signing = \"release\"")
            release_android_settings(ref_of(settings))
            return Result[AndroidSettings, string.String].failure(error = message)
        if settings.key_alias.is_none():
            var message = string.String.from_str("android.key_alias is required when android.signing = \"release\"")
            release_android_settings(ref_of(settings))
            return Result[AndroidSettings, string.String].failure(error = message)
        if settings.keystore_password_env.is_none():
            settings.keystore_password_env = Option[string.String].some(
                value = string.String.from_str("ANDROID_KEYSTORE_PASSWORD")
            )
        if settings.key_password_env.is_none():
            match settings.keystore_password_env:
                Option.some as env_name:
                    settings.key_password_env = Option[string.String].some(
                        value = string.String.from_str(env_name.value.as_str())
                    )
                Option.none:
                    pass

    return Result[AndroidSettings, string.String].success(value = settings)


## Release an owned optional string held by a failed package-build parse.
function release_optional_string(opt: ref[Option[string.String]]) -> void:
    match read(opt):
        Option.some as owned:
            owned.value.release()
        Option.none:
            pass


## Resolve the optional output/assets/template/linker script/sources and build
## the PackageBuild.  The name/source-root/source-path values transfer to the
## result on success; the caller releases them on failure.
function finish_package_build(
    root: str,
    manifest: str,
    build_table: ptr[toml.Table]?,
    android_table: ptr[toml.Table]?,
    name: string.String,
    kind: PackageKind,
    source_root_abs: string.String,
    source_path: Option[string.String],
    profile: str,
    platform: str,
) -> Result[Option[PackageBuild], string.String]:
    var android_settings: AndroidSettings
    match parse_android_settings(android_table, root):
        Result.success as parsed_android:
            android_settings = parsed_android.value
        Result.failure as android_failure:
            return Result[Option[PackageBuild], string.String].failure(error = android_failure.error)
    var output_path: Option[string.String] = Option[string.String].none
    match table_string(build_table, "output"):
        Option.some as declared_output:
            output_path = Option[string.String].some(value = resolve_under(root, declared_output.value))
        Option.none:
            pass

    var assets = vec.Vec[string.String].create()
    match collect_assets(build_table, root, ref_of(assets)):
        Result.failure as asset_failure:
            let asset_error = asset_failure.error
            release_optional_string(ref_of(output_path))
            release_asset_paths(ref_of(assets))
            release_android_settings(ref_of(android_settings))
            return Result[Option[PackageBuild], string.String].failure(error = asset_error)
        Result.success:
            pass

    var sources = vec.Vec[string.String].create()
    match collect_sources(build_table, root, ref_of(sources)):
        Result.failure as source_failure:
            let source_error = source_failure.error
            release_optional_string(ref_of(output_path))
            release_asset_paths(ref_of(assets))
            release_asset_paths(ref_of(sources))
            release_android_settings(ref_of(android_settings))
            return Result[Option[PackageBuild], string.String].failure(error = source_error)
        Result.success:
            pass

    var compiler_flags = vec.Vec[string.String].create()
    match collect_compiler_flags_list(build_table, ref_of(compiler_flags)):
        Result.failure as flags_failure:
            let flags_error = flags_failure.error
            release_optional_string(ref_of(output_path))
            release_asset_paths(ref_of(assets))
            release_asset_paths(ref_of(sources))
            release_android_settings(ref_of(android_settings))
            return Result[Option[PackageBuild], string.String].failure(error = flags_error)
        Result.success:
            pass

    var html_template: Option[string.String] = Option[string.String].none
    match table_string(build_table, "html_template"):
        Option.some as declared_template:
            var template_abs = resolve_under(root, declared_template.value)
            if not fs.is_file(template_abs.as_str()):
                var message = string.String.from_str("build.html_template not found: ")
                message.append(declared_template.value)
                message.append(" (resolved to ")
                message.append(template_abs.as_str())
                message.append(")")
                template_abs.release()
                release_optional_string(ref_of(output_path))
                release_asset_paths(ref_of(assets))
                release_asset_paths(ref_of(sources))
                release_asset_paths(ref_of(compiler_flags))
                release_android_settings(ref_of(android_settings))
                return Result[Option[PackageBuild], string.String].failure(error = message)
            html_template = Option[string.String].some(value = template_abs)
        Option.none:
            pass

    var linker_script: Option[string.String] = Option[string.String].none
    match table_string(build_table, "linker_script"):
        Option.some as declared_script:
            var script_abs = resolve_under(root, declared_script.value)
            if not fs.is_file(script_abs.as_str()):
                var message = string.String.from_str("build.linker_script not found: ")
                message.append(declared_script.value)
                message.append(" (resolved to ")
                message.append(script_abs.as_str())
                message.append(")")
                script_abs.release()
                release_optional_string(ref_of(output_path))
                release_optional_string(ref_of(html_template))
                release_asset_paths(ref_of(assets))
                release_asset_paths(ref_of(sources))
                release_asset_paths(ref_of(compiler_flags))
                release_android_settings(ref_of(android_settings))
                return Result[Option[PackageBuild], string.String].failure(error = message)
            linker_script = Option[string.String].some(value = script_abs)
        Option.none:
            pass

    var freestanding = false
    match table_bool(build_table, "freestanding"):
        Option.some as declared_freestanding:
            freestanding = declared_freestanding.value
        Option.none:
            pass

    var target: Option[string.String] = Option[string.String].none
    match table_string(build_table, "target"):
        Option.some as declared_target:
            if not target_mod.is_known(declared_target.value):
                var message = string.String.from_str("unknown build.target ")
                message.append(declared_target.value)
                message.append("; supported: ")
                message.append(target_mod.supported_text())
                release_optional_string(ref_of(output_path))
                release_optional_string(ref_of(html_template))
                release_asset_paths(ref_of(assets))
                release_asset_paths(ref_of(sources))
                release_asset_paths(ref_of(compiler_flags))
                release_optional_string(ref_of(linker_script))
                release_android_settings(ref_of(android_settings))
                return Result[Option[PackageBuild], string.String].failure(error = message)
            target = Option[string.String].some(value = string.String.from_str(declared_target.value))
        Option.none:
            pass

    return Result[Option[PackageBuild], string.String].success(value = Option[PackageBuild].some(value = PackageBuild(
        root_dir = string.String.from_str(root),
        manifest_path = string.String.from_str(manifest),
        name = name,
        kind = kind,
        source_root = source_root_abs,
        source_path = source_path,
        profile = profile,
        platform = platform,
        output_path = output_path,
        assets = assets,
        html_template = html_template,
        freestanding = freestanding,
        target = target,
        linker_script = linker_script,
        sources = sources,
        compiler_flags = compiler_flags,
        android_package = android_settings.package_name,
        android_label = android_settings.label,
        android_min_sdk = android_settings.min_sdk,
        android_target_sdk = android_settings.target_sdk,
        android_version_code = android_settings.version_code,
        android_version_name = android_settings.version_name,
        android_abis = android_settings.abis,
        android_format = android_settings.format,
        android_orientation = android_settings.orientation,
        android_activity = android_settings.activity,
        android_permissions = android_settings.permissions,
        android_signing = android_settings.signing,
        android_keystore = android_settings.keystore,
        android_key_alias = android_settings.key_alias,
        android_keystore_password_env = android_settings.keystore_password_env,
        android_key_password_env = android_settings.key_password_env,
    )))


function collect_compiler_flags_list(
    build_table: ptr[toml.Table]?,
    flag_list: ref[vec.Vec[string.String]],
) -> Result[bool, string.String]:
    let flag_array = table_array(build_table, "compiler_flags")
    if flag_array != null:
        let values = unsafe: read(flag_array)
        var i: ptr_uint = 0
        while i < values.len():
            match values.get_string(i):
                Option.some as raw:
                    flag_list.push(string.String.from_str(raw.value))
                Option.none:
                    var message = string.String.from_str("build.compiler_flags entries must be strings")
                    release_asset_paths(flag_list)
                    return Result[bool, string.String].failure(error = message)
            i += 1
    else:
        match table_string(build_table, "compiler_flags"):
            Option.some as raw:
                flag_list.push(string.String.from_str(raw.value))
            Option.none:
                pass
    return Result[bool, string.String].success(value = true)


function collect_sources(
    build_table: ptr[toml.Table]?,
    root: str,
    sources: ref[vec.Vec[string.String]],
) -> Result[bool, string.String]:
    var raws = vec.Vec[str].create()
    defer: raws.release()

    let source_array = table_array(build_table, "sources")
    if source_array != null:
        let values = unsafe: read(source_array)
        var i: ptr_uint = 0
        while i < values.len():
            match values.get_string(i):
                Option.some as raw:
                    raws.push(raw.value)
                Option.none:
                    pass
            i += 1
    else:
        match table_string(build_table, "sources"):
            Option.some as raw:
                raws.push(raw.value)
            Option.none:
                pass

    var i: ptr_uint = 0
    while i < raws.len():
        let raw_ptr = raws.get(i) else:
            break
        let raw = unsafe: read(raw_ptr)
        var resolved = resolve_under(root, raw)
        if not fs.is_file(resolved.as_str()):
            var message = string.String.from_str("build.sources not found: ")
            message.append(raw)
            message.append(" (resolved to ")
            message.append(resolved.as_str())
            message.append(")")
            resolved.release()
            release_asset_paths(sources)
            return Result[bool, string.String].failure(error = message)
        sources.push(resolved)
        i += 1
    return Result[bool, string.String].success(value = true)


function collect_assets(
    build_table: ptr[toml.Table]?,
    root: str,
    assets: ref[vec.Vec[string.String]],
) -> Result[bool, string.String]:
    var raws = vec.Vec[str].create()
    defer: raws.release()

    let asset_array = table_array(build_table, "assets")
    if asset_array != null:
        let values = unsafe: read(asset_array)
        var i: ptr_uint = 0
        while i < values.len():
            match values.get_string(i):
                Option.some as raw:
                    raws.push(raw.value)
                Option.none:
                    pass
            i += 1
    else:
        match table_string(build_table, "assets"):
            Option.some as raw:
                raws.push(raw.value)
            Option.none:
                pass

    var i: ptr_uint = 0
    while i < raws.len():
        let raw_ptr = raws.get(i) else:
            break
        let raw = unsafe: read(raw_ptr)
        var resolved = resolve_under(root, raw)
        if not fs.exists(resolved.as_str()):
            var message = string.String.from_str("build.assets not found: ")
            message.append(raw)
            message.append(" (resolved to ")
            message.append(resolved.as_str())
            message.append(")")
            resolved.release()
            release_asset_paths(assets)
            return Result[bool, string.String].failure(error = message)
        assets.push(resolved)
        i += 1

    # Duplicate basenames would collide when staged beside the binary.
    var duplicates = vec.Vec[string.String].create()
    var ai: ptr_uint = 0
    while ai < assets.len():
        let left_ptr = assets.get(ai) else:
            break
        let left = unsafe: read(left_ptr).as_str()
        var aj: ptr_uint = ai + 1
        while aj < assets.len():
            let right_ptr = assets.get(aj) else:
                break
            let right = unsafe: read(right_ptr).as_str()
            if path_ops.basename(left).equal(path_ops.basename(right)):
                push_unique_name(ref_of(duplicates), path_ops.basename(left))
            aj += 1
        ai += 1
    if duplicates.len() > 0:
        sort_strings(ref_of(duplicates))
        var message = string.String.from_str("build.assets entries must have unique basenames: ")
        var di: ptr_uint = 0
        while di < duplicates.len():
            if di > 0:
                message.append(", ")
            let dup = duplicates.get(di) else:
                break
            message.append(unsafe: read(dup).as_str())
            di += 1
        release_strings(ref_of(duplicates))
        release_asset_paths(assets)
        return Result[bool, string.String].failure(error = message)
    release_strings(ref_of(duplicates))
    return Result[bool, string.String].success(value = true)


function push_unique_name(names: ref[vec.Vec[string.String]], name: str) -> void:
    var i: ptr_uint = 0
    while i < names.len():
        let existing = names.get(i) else:
            break
        if unsafe: read(existing).as_str().equal(name):
            return
        i += 1
    names.push(string.String.from_str(name))


function sort_strings(values: ref[vec.Vec[string.String]]) -> void:
    # Small lists: insertion sort on the owned strings.
    var i: ptr_uint = 1
    while i < values.len():
        let current = values.get(i) else:
            break
        var j = i
        while j > 0:
            let previous = values.get(j - 1) else:
                break
            if unsafe: read(previous).as_str().compare(unsafe: read(current).as_str()) <= 0:
                break
            unsafe:
                let tmp = read(previous)
                read(previous) = read(current)
                read(current) = tmp
            j -= 1
        i += 1


function release_strings(values: ref[vec.Vec[string.String]]) -> void:
    var i: ptr_uint = 0
    while i < values.len():
        let value = values.get(i) else:
            break
        unsafe:
            read(value).release()
        i += 1
    values.release()


function release_asset_paths(values: ref[vec.Vec[string.String]]) -> void:
    release_strings(values)


function normalize_package_profile(value: str) -> Option[str]:
    if value == "" or value == "debug" or value == "dev":
        return Option[str].some(value = "debug")
    if value == "release" or value == "rel":
        return Option[str].some(value = "release")
    return Option[str].none


function normalize_package_platform(value: str) -> Option[str]:
    if value == "" or value == "linux":
        return Option[str].some(value = "linux")
    if value == "windows" or value == "win" or value == "win32":
        return Option[str].some(value = "windows")
    if value == "wasm" or value == "web" or value == "html5" or value == "browser":
        return Option[str].some(value = "wasm")
    if value == "android" or value == "apk":
        return Option[str].some(value = "android")
    return Option[str].none


function path_within(path: str, root: str) -> bool:
    if path.equal(root):
        return true
    if path.len <= root.len:
        return false
    if not path.slice(0, root.len).equal(root):
        return false
    return path.byte_at(root.len) == '/'
