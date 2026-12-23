## Project/target resolution shared by the query, context, impact and verify
## commands.  Reuses the compiler's own package manifest, module-root, platform,
## lockfile and dependency-graph rules so every new command inspects the same
## program `mtc build`/`mtc check` would compile.

import std.encoding as encoding
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.loader.module_loader as loader
import mtc.loader.package_manifest as package_manifest
import mtc.loader.path_resolver as resolver
import mtc.main as main

public struct Target:
    ## Original operand for diagnostics (not part of canonical JSON).
    raw_input: string.String
    ## Absolute directory paths are relative to; never emitted as JSON paths.
    path_root: string.String
    package_root: string.String
    source_root: Option[string.String]
    package_name: Option[string.String]
    ## Static literals: "application", "library", "none".
    package_kind: str
    has_package: bool
    entry_abs: Option[string.String]
    entry_rel: string.String
    root_module: string.String
    platform: resolver.Platform
    target_label: string.String
    android_abi: string.String
    profile_default: string.String
    ## Resolved package build inputs (absolute paths) from the manifest.
    build_output: Option[string.String]
    build_assets: vec.Vec[string.String]
    build_sources: vec.Vec[string.String]
    build_template: Option[string.String]
    build_linker_script: Option[string.String]
    build_compiler_flags: vec.Vec[string.String]
    ## Ordered module roots for snapshot loading and child commands.
    roots: vec.Vec[string.String]
    root_views: vec.Vec[str]


extending Target:
    public editable function release() -> void:
        this.raw_input.release()
        this.path_root.release()
        this.package_root.release()
        match this.source_root:
            Option.some as source_root:
                source_root.value.release()
            Option.none:
                pass
        match this.package_name:
            Option.some as package_name:
                package_name.value.release()
            Option.none:
                pass
        match this.entry_abs:
            Option.some as entry_abs:
                entry_abs.value.release()
            Option.none:
                pass
        this.entry_rel.release()
        this.root_module.release()
        this.target_label.release()
        this.android_abi.release()
        this.profile_default.release()
        match this.build_output:
            Option.some as output:
                output.value.release()
            Option.none:
                pass
        release_owned_strings(ref_of(this.build_assets))
        release_owned_strings(ref_of(this.build_sources))
        match this.build_template:
            Option.some as template:
                template.value.release()
            Option.none:
                pass
        match this.build_linker_script:
            Option.some as link_script:
                link_script.value.release()
            Option.none:
                pass
        release_owned_strings(ref_of(this.build_compiler_flags))
        var index: ptr_uint = 0
        while index < this.roots.len():
            let item = this.roots.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.roots.release()
        this.root_views.release()

    public function roots_span() -> span[str]:
        return this.root_views.as_span()

    public function has_entry() -> bool:
        return this.entry_abs.is_some()


function release_owned_strings(items: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


public function target_label_for(platform: resolver.Platform, android_abi: str) -> string.String:
    if platform == resolver.Platform.android:
        var text = string.String.from_str("android-")
        if android_abi.len > 0:
            text.append(android_abi)
        if text.as_str().equal("android-"):
            text.append("arm64-v8a")
        return text
    if platform == resolver.Platform.windows:
        return string.String.from_str("windows-x86_64")
    if platform == resolver.Platform.wasm:
        return string.String.from_str("wasm32")
    return string.String.from_str("linux-x86_64")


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


function file_priority(path: str, platform: resolver.Platform) -> int:
    match resolver.platform_suffix_for_path(path):
        Option.some as suffix:
            if suffix.value == platform:
                return 3
            return 1
        Option.none:
            return 2


## Find the primary source file of a library package (no build.entry): prefer
## `<source_root>/<package_name>.mt` (or its platform variant), else the
## lexicographically first eligible module under the source root.
function find_library_primary(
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


function output_sanitize(text: str, root: str) -> string.String:
    var result = string.String.create()
    if root.len == 0:
        result.append(text)
        return result
    var root_slash = string.String.create()
    defer: root_slash.release()
    root_slash.append(root)
    root_slash.push_byte(47)
    var index: ptr_uint = 0
    while index < text.len:
        if text.starts_with_at(index, root_slash.as_str()):
            index += root_slash.len
            continue
        if text.starts_with_at(index, root):
            result.push_byte(46)
            index += root.len
            continue
        let first = text.byte_at(index)
        let width = encoding.utf8_codepoint_length(first)
        if width == 0 or index + width > text.len:
            result.push_byte(first)
            index += 1
            continue
        var offset: ptr_uint = 0
        while offset < width:
            result.push_byte(text.byte_at(index + offset))
            offset += 1
        index += width
    return result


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


function append_unique_root(
    roots: ref[vec.Vec[string.String]],
    candidate_in: string.String,
) -> void:
    var candidate = candidate_in
    let text = candidate.as_str()
    var index: ptr_uint = 0
    while index < roots.len():
        let item = roots.get(index) else:
            break
        if unsafe: read(item).as_str().equal(text):
            candidate.release()
            return
        index += 1
    roots.push(candidate)


## Resolve the CLI target into a Target with package metadata and ordered
## module roots.  `include_paths` are the raw `-I` values collected by the
## command parser.
public function resolve_target(
    operand: Option[str],
    include_paths: span[str],
    platform_in: resolver.Platform,
    platform_explicit: bool,
    locked: bool,
    frozen: bool,
) -> Result[Target, string.String]:
    var raw_input = string.String.create()
    defer: raw_input.release()
    match operand:
        Option.some as given:
            raw_input.append(given.value)
        Option.none:
            if fs.is_file("package.toml"):
                raw_input.append(".")
            else:
                return Result[Target, string.String].failure(
                    error = string.String.from_str(
                        "missing project path: pass PATH_OR_PACKAGE or run from a package root",
                    ),
                )
    var abs_input = loader.absolute_path(raw_input.as_str())
    defer: abs_input.release()
    let input_path = abs_input.as_str()

    var platform = platform_in
    var android_abi = string.String.create()
    defer: android_abi.release()
    var profile_default = string.String.from_str("debug")
    defer: profile_default.release()
    var package_opt = Option[package_manifest.PackageBuild].none
    defer:
        match package_opt:
            Option.some as package_value:
                var package = package_value.value
                package.release()
            Option.none:
                pass
    match package_manifest.load_package_manifest_for(input_path):
        Result.failure as failure:
            var manifest_error = failure.error
            let manifest_anchor = path_ops.dirname(input_path)
            let clean_error = output_sanitize(manifest_error.as_str(), manifest_anchor)
            manifest_error.release()
            return Result[Target, string.String].failure(error = clean_error)
        Result.success as loaded:
            match loaded.value:
                Option.some as package_value:
                    package_opt = Option[package_manifest.PackageBuild].some(value = package_value.value)
                Option.none:
                    pass

    var path_root_owner = string.String.create()
    defer: path_root_owner.release()
    var package_root_owner = string.String.create()
    defer: package_root_owner.release()
    var source_root_opt: Option[string.String] = Option[string.String].none
    defer:
        match source_root_opt:
            Option.some as source_value:
                source_value.value.release()
            Option.none:
                pass
    var package_name_opt: Option[string.String] = Option[string.String].none
    defer:
        match package_name_opt:
            Option.some as name_value:
                name_value.value.release()
            Option.none:
                pass
    var entry_abs_opt: Option[string.String] = Option[string.String].none
    defer:
        match entry_abs_opt:
            Option.some as entry_value:
                entry_value.value.release()
            Option.none:
                pass
    var package_kind: str = "none"
    var has_package = false

    match package_opt:
        Option.some as package_ref:
            let package = package_ref.value
            has_package = true
            if package.kind == package_manifest.PackageKind.library:
                package_kind = "library"
            else:
                package_kind = "application"
            path_root_owner.append(package.root_dir.as_str())
            package_root_owner.append(package.root_dir.as_str())
            source_root_opt = Option[string.String].some(value = string.String.from_str(package.source_root.as_str()))
            package_name_opt = Option[string.String].some(value = string.String.from_str(package.name.as_str()))
            profile_default.release()
            profile_default = string.String.from_str(package.profile)
            if not platform_explicit:
                match main.parse_platform_name(package.platform):
                    Option.some as parsed:
                        platform = parsed.value
                    Option.none:
                        var message = string.String.from_str("unsupported package platform: ")
                        message.append(package.platform)
                        return Result[Target, string.String].failure(error = message)
            if platform == resolver.Platform.android:
                var ai: ptr_uint = 0
                while ai < package.android_abis.len():
                    let abi_item = package.android_abis.get(ai) else:
                        break
                    if ai > 0:
                        android_abi.push_byte('+')
                    android_abi.append(unsafe: read(abi_item).as_str())
                    ai += 1
            match package.source_path:
                Option.some as declared_entry:
                    entry_abs_opt = Option[string.String].some(value = string.String.from_str(declared_entry.value.as_str()))
                Option.none:
                    if package.kind == package_manifest.PackageKind.library:
                        match find_library_primary(package.source_root.as_str(), package.name.as_str(), platform):
                            Option.some as found:
                                entry_abs_opt = Option[string.String].some(value = found.value)
                            Option.none:
                                pass
        Option.none:
            if fs.is_directory(input_path):
                var message = string.String.from_str("no package.toml found in directory: ")
                message.append(raw_input.as_str())
                return Result[Target, string.String].failure(error = message)
            path_root_owner.append(path_ops.dirname(input_path))
            package_root_owner.append(path_ops.dirname(input_path))
            entry_abs_opt = Option[string.String].some(value = string.String.from_str(input_path))

    # Collect module roots with the same resolution machinery as build/check.
    var roots_views = vec.Vec[str].create()
    defer: roots_views.release()
    var roots_owned = vec.Vec[string.String].create()
    defer:
        var ri: ptr_uint = 0
        while ri < roots_owned.len():
            let rp = roots_owned.get(ri) else:
                break
            unsafe:
                read(rp).release()
            ri += 1
        roots_owned.release()

    var gap: ptr_uint = 0
    while gap < include_paths.len:
        let given = unsafe: read(include_paths.data + gap)
        let abs_given = loader.absolute_path(given)
        roots_owned.push(abs_given)
        gap += 1
    var restore: ptr_uint = 0
    while restore < roots_owned.len():
        let rp = roots_owned.get(restore) else:
            break
        roots_views.push(unsafe: read(rp).as_str())
        restore += 1

    let root_anchor = if has_package: package_root_owner.as_str() else: path_root_owner.as_str()
    main.add_module_roots(root_anchor, ref_of(roots_views), ref_of(roots_owned))
    let resolution_anchor = if has_package: package_root_owner.as_str() else: input_path
    match main.apply_package_resolution_read_only_result(
        resolution_anchor, locked, frozen, ref_of(roots_views), ref_of(roots_owned)
    ):
        Result.failure as failure:
            var resolution_error = failure.error
            let anchor_for_error = if has_package: package_root_owner.as_str() else: path_root_owner.as_str()
            let clean_error = output_sanitize(resolution_error.as_str(), anchor_for_error)
            resolution_error.release()
            return Result[Target, string.String].failure(error = clean_error)
        Result.success:
            pass

    # Final ordered root list: package source root, package root (so tests and
    # scripts resolve with their authored module names), the resolved roots,
    # and the compiler-provided roots.
    var final_roots = vec.Vec[string.String].create()
    match source_root_opt:
        Option.some as source_root:
            append_unique_root(ref_of(final_roots), string.String.from_str(source_root.value.as_str()))
        Option.none:
            pass
    if has_package:
        append_unique_root(ref_of(final_roots), string.String.from_str(package_root_owner.as_str()))
    var existing_i: ptr_uint = 0
    while existing_i < roots_views.len():
        append_unique_root(
            ref_of(final_roots),
            string.String.from_str(unsafe: read(roots_views.data + existing_i)),
        )
        existing_i += 1
    var final_views = vec.Vec[str].create()
    var fvi: ptr_uint = 0
    while fvi < final_roots.len():
        let item = final_roots.get(fvi) else:
            break
        final_views.push(unsafe: read(item).as_str())
        fvi += 1

    var entry_rel = string.String.create()
    var root_module = string.String.create()
    var target_label = target_label_for(platform, android_abi.as_str())
    match entry_abs_opt:
        Option.some as entry_abs:
            match path_ops.relative_path(entry_abs.value.as_str(), path_root_owner.as_str()):
                Option.some as rel:
                    entry_rel.release()
                    entry_rel = rel.value
                Option.none:
                    entry_rel.append(path_ops.basename(entry_abs.value.as_str()))
            let inferred = resolver.infer_module_name(entry_abs.value.as_str(), final_views.as_span())
            root_module.release()
            root_module = inferred
        Option.none:
            match package_name_opt:
                Option.some as pname:
                    root_module.append(pname.value.as_str())
                Option.none:
                    pass

    var copied_source_root: Option[string.String] = Option[string.String].none
    match source_root_opt:
        Option.some as source_root:
            copied_source_root = Option[string.String].some(value = string.String.from_str(source_root.value.as_str()))
        Option.none:
            pass
    var copied_package_name: Option[string.String] = Option[string.String].none
    match package_name_opt:
        Option.some as package_name:
            copied_package_name = Option[string.String].some(value = string.String.from_str(package_name.value.as_str()))
        Option.none:
            pass
    var copied_entry: Option[string.String] = Option[string.String].none
    match entry_abs_opt:
        Option.some as entry_abs:
            copied_entry = Option[string.String].some(value = string.String.from_str(entry_abs.value.as_str()))
        Option.none:
            pass
    var copied_build_output: Option[string.String] = Option[string.String].none
    var copied_build_assets = vec.Vec[string.String].create()
    var copied_build_sources = vec.Vec[string.String].create()
    var copied_build_template: Option[string.String] = Option[string.String].none
    var copied_build_linker: Option[string.String] = Option[string.String].none
    var copied_build_flags = vec.Vec[string.String].create()
    match package_opt:
        Option.some as package_ref:
            let package = package_ref.value
            match package.output_path:
                Option.some as output:
                    copied_build_output = Option[string.String].some(
                        value = string.String.from_str(output.value.as_str())
                    )
                Option.none:
                    pass
            var ai: ptr_uint = 0
            while ai < package.assets.len():
                let item = package.assets.get(ai) else:
                    break
                copied_build_assets.push(string.String.from_str(unsafe: read(item).as_str()))
                ai += 1
            var si: ptr_uint = 0
            while si < package.sources.len():
                let item = package.sources.get(si) else:
                    break
                copied_build_sources.push(string.String.from_str(unsafe: read(item).as_str()))
                si += 1
            match package.html_template:
                Option.some as template:
                    copied_build_template = Option[string.String].some(
                        value = string.String.from_str(template.value.as_str())
                    )
                Option.none:
                    pass
            match package.linker_script:
                Option.some as link_script:
                    copied_build_linker = Option[string.String].some(
                        value = string.String.from_str(link_script.value.as_str())
                    )
                Option.none:
                    pass
            var fi: ptr_uint = 0
            while fi < package.compiler_flags.len():
                let item = package.compiler_flags.get(fi) else:
                    break
                copied_build_flags.push(string.String.from_str(unsafe: read(item).as_str()))
                fi += 1
        Option.none:
            pass
    return Result[Target, string.String].success(value = Target(
        raw_input = string.String.from_str(raw_input.as_str()),
        path_root = string.String.from_str(path_root_owner.as_str()),
        package_root = string.String.from_str(package_root_owner.as_str()),
        source_root = copied_source_root,
        package_name = copied_package_name,
        package_kind = package_kind,
        has_package = has_package,
        entry_abs = copied_entry,
        entry_rel = entry_rel,
        root_module = root_module,
        platform = platform,
        target_label = target_label,
        android_abi = string.String.from_str(android_abi.as_str()),
        profile_default = string.String.from_str(profile_default.as_str()),
        build_output = copied_build_output,
        build_assets = copied_build_assets,
        build_sources = copied_build_sources,
        build_template = copied_build_template,
        build_linker_script = copied_build_linker,
        build_compiler_flags = copied_build_flags,
        roots = final_roots,
        root_views = final_views,
    ))


## Owned copy of a resolved target for request-lifetime freshness rescans.
public function copy_target(source: ref[Target]) -> Target:
    var copied_source_root: Option[string.String] = Option[string.String].none
    match source.source_root:
        Option.some as value:
            copied_source_root = Option[string.String].some(value = string.String.from_str(value.value.as_str()))
        Option.none:
            pass
    var copied_package_name: Option[string.String] = Option[string.String].none
    match source.package_name:
        Option.some as value:
            copied_package_name = Option[string.String].some(value = string.String.from_str(value.value.as_str()))
        Option.none:
            pass
    var copied_entry: Option[string.String] = Option[string.String].none
    match source.entry_abs:
        Option.some as value:
            copied_entry = Option[string.String].some(value = string.String.from_str(value.value.as_str()))
        Option.none:
            pass
    var copied_roots = vec.Vec[string.String].create()
    var ri: ptr_uint = 0
    while ri < source.roots.len():
        let item = source.roots.get(ri) else:
            break
        copied_roots.push(string.String.from_str(unsafe: read(item).as_str()))
        ri += 1
    var copied_views = vec.Vec[str].create()
    var vi: ptr_uint = 0
    while vi < copied_roots.len():
        let item = copied_roots.get(vi) else:
            break
        copied_views.push(unsafe: read(item).as_str())
        vi += 1
    var copied_output: Option[string.String] = Option[string.String].none
    match source.build_output:
        Option.some as output:
            copied_output = Option[string.String].some(
                value = string.String.from_str(output.value.as_str())
            )
        Option.none:
            pass
    var copied_assets = vec.Vec[string.String].create()
    var ai: ptr_uint = 0
    while ai < source.build_assets.len():
        let item = source.build_assets.get(ai) else:
            break
        copied_assets.push(string.String.from_str(unsafe: read(item).as_str()))
        ai += 1
    var copied_sources = vec.Vec[string.String].create()
    var si: ptr_uint = 0
    while si < source.build_sources.len():
        let item = source.build_sources.get(si) else:
            break
        copied_sources.push(string.String.from_str(unsafe: read(item).as_str()))
        si += 1
    var copied_flags = vec.Vec[string.String].create()
    var fi: ptr_uint = 0
    while fi < source.build_compiler_flags.len():
        let item = source.build_compiler_flags.get(fi) else:
            break
        copied_flags.push(string.String.from_str(unsafe: read(item).as_str()))
        fi += 1
    var copied_template: Option[string.String] = Option[string.String].none
    match source.build_template:
        Option.some as template:
            copied_template = Option[string.String].some(value = string.String.from_str(template.value.as_str()))
        Option.none:
            pass
    var copied_linker: Option[string.String] = Option[string.String].none
    match source.build_linker_script:
        Option.some as link_script:
            copied_linker = Option[string.String].some(value = string.String.from_str(link_script.value.as_str()))
        Option.none:
            pass
    return Target(
        raw_input = string.String.from_str(source.raw_input.as_str()),
        path_root = string.String.from_str(source.path_root.as_str()),
        package_root = string.String.from_str(source.package_root.as_str()),
        source_root = copied_source_root,
        package_name = copied_package_name,
        package_kind = source.package_kind,
        has_package = source.has_package,
        entry_abs = copied_entry,
        entry_rel = string.String.from_str(source.entry_rel.as_str()),
        root_module = string.String.from_str(source.root_module.as_str()),
        platform = source.platform,
        target_label = string.String.from_str(source.target_label.as_str()),
        android_abi = string.String.from_str(source.android_abi.as_str()),
        profile_default = string.String.from_str(source.profile_default.as_str()),
        build_output = copied_output,
        build_assets = copied_assets,
        build_sources = copied_sources,
        build_template = copied_template,
        build_linker_script = copied_linker,
        build_compiler_flags = copied_flags,
        roots = copied_roots,
        root_views = copied_views,
    )
