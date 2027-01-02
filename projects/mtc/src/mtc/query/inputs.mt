## Resolved build-input coverage for one selected target snapshot.
##
## The selected package's manifest-declared sources, assets (including
## directory membership), template/linker files, local headers, dependency
## manifests and local dependency source roots are hashed as raw bytes so
## binary assets never need to be decoded as UTF-8.  `mtc impact` and
## `mtc verify` use one `BuildInputSet` to classify changed files and to
## detect edits while a snapshot is in use.

import std.crypto as crypto
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.loader.module_loader as loader
import mtc.lowering.include_scan as include_scan
import mtc.query.project as project_mod

public struct InputSeed:
    path_abs: string.String
    category: str

public struct InputRule:
    path_rel: string.String
    category: str

public struct BuildInput:
    path_rel: string.String
    content_hash: string.String

public struct BuildInputSet:
    entries: vec.Vec[BuildInput]
    rules: vec.Vec[InputRule]
    directories: vec.Vec[InputRule]
    complete: bool
    error: string.String


extending BuildInputSet:
    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.entries.len():
            let item = this.entries.get(index) else:
                break
            unsafe:
                read(item).path_rel.release()
                read(item).content_hash.release()
            index += 1
        this.entries.release()
        release_rules(ref_of(this.rules))
        release_rules(ref_of(this.directories))
        this.error.release()


function release_rules(items: ref[vec.Vec[InputRule]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).path_rel.release()
        index += 1
    items.release()


function release_owned_strings(items: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    items.release()


function record_error(set: ref[BuildInputSet], message: string.String) -> void:
    var owned = message
    if set.complete:
        set.complete = false
        set.error.release()
        set.error = owned
        return
    owned.release()


function relative_to_target(target_root: str, absolute: str) -> string.String:
    match path_ops.relative_path(absolute, target_root):
        Option.some as rel:
            if rel.value.as_str().len == 0:
                rel.value.release()
                return string.String.from_str(".")
            return rel.value
        Option.none:
            return string.String.from_str(absolute)


function rule_exists(items: ref[vec.Vec[InputRule]], path_rel: str, category: str) -> bool:
    var index: ptr_uint = 0
    while index < items.len():
        let item = items.get(index) else:
            break
        let rule = unsafe: read(item)
        if rule.path_rel.as_str().equal(path_rel) and rule.category == category:
            return true
        index += 1
    return false


function add_rule(
    set: ref[BuildInputSet],
    path_rel: str,
    category: str,
    as_directory: bool,
) -> void:
    if as_directory:
        if rule_exists(ref_of(set.directories), path_rel, category):
            return
        set.directories.push(InputRule(
            path_rel = string.String.from_str(path_rel), category = category,
        ))
        return
    if rule_exists(ref_of(set.rules), path_rel, category):
        return
    set.rules.push(InputRule(
        path_rel = string.String.from_str(path_rel), category = category,
    ))


function entry_exists(set: ref[BuildInputSet], path_rel: str) -> bool:
    var index: ptr_uint = 0
    while index < set.entries.len():
        let item = set.entries.get(index) else:
            break
        if unsafe: read(item).path_rel.as_str().equal(path_rel):
            return true
        index += 1
    return false


function hash_file(path: str) -> Result[string.String, string.String]:
    var hasher = crypto.Sha256.create()
    if not hasher.is_valid():
        return Result[string.String, string.String].failure(
            error = string.String.from_str("cannot initialize SHA-256"),
        )
    var file = fs.open(path) else as open_error:
        hasher.release()
        var message = string.String.from_str(open_error.message.as_str())
        open_error.message.release()
        return Result[string.String, string.String].failure(error = message)
    defer: file.release()
    var buffer = zero[array[ubyte, 16384]]
    while true:
        var view = unsafe: span[ubyte](data = ptr_of(buffer[0]), len = 16384)
        match file.read_into(view):
            Result.failure as read_failure:
                hasher.release()
                var message = string.String.from_str(read_failure.error.message.as_str())
                read_failure.error.message.release()
                return Result[string.String, string.String].failure(error = message)
            Result.success as read_payload:
                let count = read_payload.value
                if count == 0:
                    break
                let chunk = unsafe: span[ubyte](data = ptr_of(buffer[0]), len = count)
                if not hasher.update(chunk):
                    return Result[string.String, string.String].failure(
                        error = string.String.from_str("cannot hash build input data"),
                    )
    match file.close():
        Result.failure as close_failure:
            hasher.release()
            var message = string.String.from_str(close_failure.error.message.as_str())
            close_failure.error.message.release()
            return Result[string.String, string.String].failure(error = message)
        Result.success:
            pass
    let digest = hasher.finalize_str()
    if digest.len() == 0:
        return Result[string.String, string.String].failure(
            error = string.String.from_str("cannot finalize build input digest"),
        )
    return Result[string.String, string.String].success(value = digest)


function add_file_absolute(
    set: ref[BuildInputSet],
    target_root: str,
    absolute: str,
    category: str,
) -> void:
    var rel = relative_to_target(target_root, absolute)
    add_rule(ref_of(set), rel.as_str(), category, false)
    if entry_exists(ref_of(set), rel.as_str()):
        rel.release()
        return
    match hash_file(absolute):
        Result.success as hash_payload:
            set.entries.push(BuildInput(path_rel = rel, content_hash = hash_payload.value))
        Result.failure as hash_failure:
            var message = string.String.from_str("cannot read build input ")
            message.append(rel.as_str())
            message.append(": ")
            message.append(hash_failure.error.as_str())
            hash_failure.error.release()
            rel.release()
            record_error(set, message)


function add_declared_path(
    set: ref[BuildInputSet],
    target_root: str,
    absolute: str,
    category: str,
) -> void:
    var rel = relative_to_target(target_root, absolute)
    match fs.metadata(absolute):
        Result.failure as metadata_failure:
            var message = string.String.from_str("cannot inspect build input ")
            message.append(rel.as_str())
            message.append(": ")
            message.append(metadata_failure.error.message.as_str())
            metadata_failure.error.message.release()
            rel.release()
            record_error(set, message)
            return
        Result.success as metadata_payload:
            let metadata = metadata_payload.value
            if metadata.is_file():
                add_rule(ref_of(set), rel.as_str(), category, false)
                if not entry_exists(ref_of(set), rel.as_str()):
                    match hash_file(absolute):
                        Result.success as hash_payload:
                            set.entries.push(BuildInput(
                                path_rel = string.String.from_str(rel.as_str()),
                                content_hash = hash_payload.value,
                            ))
                        Result.failure as hash_failure:
                            var message = string.String.from_str("cannot read build input ")
                            message.append(rel.as_str())
                            message.append(": ")
                            message.append(hash_failure.error.as_str())
                            hash_failure.error.release()
                            record_error(set, message)
                rel.release()
                return
            if metadata.is_directory():
                add_rule(ref_of(set), rel.as_str(), category, true)
                match fs.list_files_recursive(absolute):
                    Result.failure as list_failure:
                        var message = string.String.from_str("cannot list build input directory ")
                        message.append(rel.as_str())
                        message.append(": ")
                        message.append(list_failure.error.message.as_str())
                        list_failure.error.message.release()
                        rel.release()
                        record_error(set, message)
                        return
                    Result.success as entries_payload:
                        var listed = entries_payload.value
                        var index: ptr_uint = 0
                        while index < listed.len():
                            let path = listed.get(index) else:
                                break
                            add_file_absolute(ref_of(set), target_root, path, category)
                            index += 1
                        listed.release()
                rel.release()
                return
            var message = string.String.from_str("build input is not a regular file or directory: ")
            message.append(rel.as_str())
            rel.release()
            record_error(set, message)


function path_join_if_relative(root: str, value: str) -> string.String:
    if path_ops.is_absolute(value):
        return string.String.from_str(value)
    return path_ops.join(root, value)


function collect_compiler_include_dirs(
    target: ref[project_mod.Target],
    set: ref[BuildInputSet],
) -> (vec.Vec[string.String], vec.Vec[str]):
    var owned = vec.Vec[string.String].create()
    var views = vec.Vec[str].create()
    var index: ptr_uint = 0
    while index < target.build_compiler_flags.len():
        let flag_ptr = target.build_compiler_flags.get(index) else:
            break
        let flag = unsafe: read(flag_ptr).as_str()
        index += 1
        if flag.starts_with("-I") and flag.len > 2:
            owned.push(path_join_if_relative(
                target.path_root.as_str(), flag.slice(2, flag.len - 2),
            ))
        else if flag.equal("-I") and index < target.build_compiler_flags.len():
            let next_ptr = target.build_compiler_flags.get(index) else:
                break
            let next_value = unsafe: read(next_ptr).as_str()
            index += 1
            owned.push(path_join_if_relative(target.path_root.as_str(), next_value))
        else if (
            (flag.starts_with("-iquote") and flag.len > 7)
            or (flag.starts_with("-isystem") and flag.len > 8)
            or (flag.starts_with("-idirafter") and flag.len > 10)
        ):
            var cut: ptr_uint = 2
            if flag.starts_with("-iquote"):
                cut = 7
            else if flag.starts_with("-isystem"):
                cut = 8
            else:
                cut = 10
            owned.push(path_join_if_relative(
                target.path_root.as_str(), flag.slice(cut, flag.len - cut),
            ))
        else if (
            (flag.equal("-iquote") or flag.equal("-isystem") or flag.equal("-idirafter"))
            and index < target.build_compiler_flags.len()
        ):
            let next_ptr = target.build_compiler_flags.get(index) else:
                break
            let next_value = unsafe: read(next_ptr).as_str()
            index += 1
            owned.push(path_join_if_relative(target.path_root.as_str(), next_value))
        else if flag.equal("-include") and index < target.build_compiler_flags.len():
            let next_ptr = target.build_compiler_flags.get(index) else:
                break
            let next_value = unsafe: read(next_ptr).as_str()
            index += 1
            var include_path = path_join_if_relative(target.path_root.as_str(), next_value)
            add_declared_path(ref_of(set), target.path_root.as_str(), include_path.as_str(), "native-source")
            var include_parent = path_ops.dirname(include_path.as_str())
            if include_parent.len > 0:
                owned.push(string.String.from_str(include_parent))
            include_path.release()
    var view_index: ptr_uint = 0
    while view_index < owned.len():
        let item = owned.get(view_index) else:
            break
        views.push(unsafe: read(item).as_str())
        view_index += 1
    return (owned, views)


function nearest_package_manifest(start: str) -> Option[string.String]:
    if start.len == 0:
        return Option[string.String].none
    var current = string.String.create()
    if fs.is_directory(start):
        current = string.String.from_str(start)
    else:
        current = string.String.from_str(path_ops.dirname(start))
    while true:
        var candidate = path_ops.join(current.as_str(), "package.toml")
        if fs.is_file(candidate.as_str()):
            current.release()
            return Option[string.String].some(value = candidate)
        candidate.release()
        let parent = path_ops.dirname(current.as_str())
        if parent.equal(current.as_str()):
            current.release()
            return Option[string.String].none
        var next = string.String.from_str(parent)
        current.release()
        current = next


function is_generated_output_dir(component: str) -> bool:
    return (
        component.equal("build") or component.equal("dist")
        or component.equal("out") or component.equal("tmp")
        or component.equal("target") or component.equal("node_modules")
    )


function is_native_artifact_suffix(path: str) -> bool:
    return (
        path.ends_with(".o") or path.ends_with(".obj")
        or path.ends_with(".a") or path.ends_with(".lib")
        or path.ends_with(".so") or path.ends_with(".dylib")
        or path.ends_with(".dll") or path.ends_with(".exe")
        or path.ends_with(".wasm") or path.ends_with(".class")
        or path.ends_with(".pyc") or path.ends_with(".pdb")
        or path.ends_with(".mtdbg.json") or path.ends_with(".idsig")
    )


function native_scan_ignored(rel_scan: str, rel_package: str) -> bool:
    if rel_scan.equal("README.md") or rel_scan.equal("README"):
        return true
    if rel_scan.ends_with(".mt") or is_native_artifact_suffix(rel_scan):
        return true
    if (
        rel_scan.equal("package.toml") or rel_scan.ends_with("/package.toml")
        or rel_scan.equal("package.lock") or rel_scan.ends_with("/package.lock")
    ):
        return true
    if rel_package.equal("README.md") or rel_package.equal("README"):
        return true
    var start: ptr_uint = 0
    var index: ptr_uint = 0
    var depth: ptr_uint = 0
    while index <= rel_scan.len:
        if index == rel_scan.len or rel_scan.byte_at(index) == 47:
            let component = rel_scan.slice(start, index - start)
            if component.equal(".git"):
                return true
            if depth == 0 and is_generated_output_dir(component):
                return true
            depth += 1
            start = index + 1
        index += 1
    return false


function has_compiler_sidecar(path: str) -> bool:
    match fs.metadata(path):
        Result.success as metadata_payload:
            if (metadata_payload.value.mode & 73) == 0:
                return false
        Result.failure:
            return false
    var debug_sidecar = string.String.from_str(path)
    defer: debug_sidecar.release()
    debug_sidecar.append(".mtdbg.json")
    if fs.is_file(debug_sidecar.as_str()):
        return true
    var idsig_sidecar = string.String.from_str(path)
    defer: idsig_sidecar.release()
    idsig_sidecar.append(".idsig")
    return fs.is_file(idsig_sidecar.as_str())


function same_absolute_path(left: str, right: str) -> bool:
    if left.equal(right):
        return true
    match path_ops.relative_path(left, right):
        Option.some as relative:
            var owned = relative.value
            defer: owned.release()
            return owned.as_str().equal(".")
        Option.none:
            return false


function path_is_covered(set: ref[BuildInputSet], path_rel: str) -> bool:
    var index: ptr_uint = 0
    while index < set.rules.len():
        let item = set.rules.get(index) else:
            break
        if unsafe: read(item).path_rel.as_str().equal(path_rel):
            return true
        index += 1
    index = 0
    while index < set.directories.len():
        let item = set.directories.get(index) else:
            break
        let dir_rel = unsafe: read(item).path_rel.as_str()
        if dir_rel.equal("."):
            return true
        if path_rel.len > dir_rel.len and path_rel.byte_at(dir_rel.len) == 47:
            if path_rel.starts_with(dir_rel):
                return true
        index += 1
    return false


function add_native_tree(
    set: ref[BuildInputSet],
    target: ref[project_mod.Target],
    scan_root: str,
) -> void:
    if scan_root.len == 0 or not fs.is_directory(scan_root):
        return
    match fs.list_files_recursive(scan_root):
        Result.failure as list_failure:
            var root_rel = relative_to_target(target.path_root.as_str(), scan_root)
            var message = string.String.from_str("cannot list native input root ")
            message.append(root_rel.as_str())
            message.append(": ")
            message.append(list_failure.error.message.as_str())
            list_failure.error.message.release()
            root_rel.release()
            record_error(ref_of(set), message)
        Result.success as entries_payload:
            var listed = entries_payload.value
            var index: ptr_uint = 0
            while index < listed.len():
                let path = listed.get(index) else:
                    break
                index += 1
                var rel_package = relative_to_target(target.path_root.as_str(), path)
                var rel_scan = relative_to_target(scan_root, path)
                var declared_output_match = false
                match target.build_output:
                    Option.some as output:
                        declared_output_match = same_absolute_path(path, output.value.as_str())
                    Option.none:
                        pass
                let skip = (
                    native_scan_ignored(rel_scan.as_str(), rel_package.as_str())
                    or declared_output_match
                    or has_compiler_sidecar(path)
                    or path_is_covered(ref_of(set), rel_package.as_str())
                )
                if not skip:
                    add_file_absolute(
                        ref_of(set), target.path_root.as_str(), path, "native-source",
                    )
                rel_package.release()
                rel_scan.release()
            listed.release()


function add_declared_native_inputs(
    set: ref[BuildInputSet],
    target: ref[project_mod.Target],
    include_dirs: span[str],
) -> void:
    if target.build_sources.len() == 0:
        return
    if target.has_package:
        add_native_tree(ref_of(set), ref_of(target), target.package_root.as_str())
    var index: ptr_uint = 0
    while index < include_dirs.len:
        let dir = unsafe: read(include_dirs.data + index)
        index += 1
        add_native_tree(ref_of(set), ref_of(target), dir)


function add_dependency_inputs(
    set: ref[BuildInputSet],
    target: ref[project_mod.Target],
) -> void:
    var root_manifest = path_ops.join(target.package_root.as_str(), "package.toml")
    defer: root_manifest.release()
    var index: ptr_uint = 0
    while index < target.roots.len():
        let root_ptr = target.roots.get(index) else:
            break
        let root = unsafe: read(root_ptr).as_str()
        index += 1
        match nearest_package_manifest(root):
            Option.some as manifest_opt:
                var manifest = manifest_opt.value
                let is_root_manifest = manifest.as_str().equal(root_manifest.as_str())
                if not is_root_manifest:
                    add_file_absolute(
                        ref_of(set), target.path_root.as_str(), manifest.as_str(), "manifest",
                    )
                    let manifest_dir = path_ops.dirname(manifest.as_str())
                    if target.build_sources.len() > 0 and fs.is_directory(manifest_dir):
                        add_native_tree(ref_of(set), ref_of(target), manifest_dir)
                    var lock_path = path_ops.join(manifest_dir, "package.lock")
                    if fs.is_file(lock_path.as_str()):
                        add_file_absolute(
                            ref_of(set), target.path_root.as_str(), lock_path.as_str(), "lockfile",
                        )
                    lock_path.release()
                    if fs.is_directory(root):
                        match fs.list_files_recursive(root):
                            Result.success as entries_payload:
                                var listed = entries_payload.value
                                var fi: ptr_uint = 0
                                while fi < listed.len():
                                    let path = listed.get(fi) else:
                                        break
                                    if path.ends_with(".mt"):
                                        add_file_absolute(
                                            ref_of(set), target.path_root.as_str(), path, "source",
                                        )
                                    fi += 1
                                listed.release()
                            Result.failure as list_failure:
                                var message = string.String.from_str("cannot list dependency input ")
                                message.append(root)
                                message.append(": ")
                                message.append(list_failure.error.message.as_str())
                                list_failure.error.message.release()
                                record_error(ref_of(set), message)
                manifest.release()
            Option.none:
                pass


function path_under_compiler_std(target: ref[project_mod.Target], path: str) -> bool:
    var index: ptr_uint = 0
    while index < target.roots.len():
        let root_ptr = target.roots.get(index) else:
            break
        index += 1
        var std_dir = path_ops.join(unsafe: read(root_ptr).as_str(), "std")
        let matched = include_scan.path_is_under_root(std_dir.as_str(), path)
        std_dir.release()
        if matched:
            return true
    return false


function add_local_headers(
    set: ref[BuildInputSet],
    target: ref[project_mod.Target],
    program: loader.Program,
    extra_include_dirs: span[str],
) -> void:
    var headers = include_scan.collect_quoted_header_names(program)
    defer: release_owned_strings(ref_of(headers))
    var index: ptr_uint = 0
    while index < headers.len():
        let header_ptr = headers.get(index) else:
            break
        let header_name = unsafe: read(header_ptr).as_str()
        index += 1
        match include_scan.find_header_path(
            header_name, program, target.roots_span(), extra_include_dirs,
        ):
            Option.some as found_opt:
                var found = found_opt.value
                if not path_ops.is_absolute(found.as_str()):
                    var joined = path_ops.join(target.path_root.as_str(), found.as_str())
                    found.release()
                    found = joined
                if not path_under_compiler_std(target, found.as_str()):
                    add_file_absolute(
                        ref_of(set), target.path_root.as_str(), found.as_str(), "native-source",
                    )
                found.release()
            Option.none:
                if (
                    not include_scan.quoted_header_from_std_module(program, header_name)
                    and not include_scan.system_header_in_include_paths(
                        header_name, target.platform,
                    )
                ):
                    var message = string.String.from_str("local header not found: ")
                    message.append(header_name)
                    record_error(ref_of(set), message)


function add_seed_inputs(
    set: ref[BuildInputSet],
    target_root: str,
    seeds: ref[vec.Vec[InputSeed]],
) -> void:
    var index: ptr_uint = 0
    while index < seeds.len():
        let seed_ptr = seeds.get(index) else:
            break
        let seed = unsafe: read(seed_ptr)
        var rel = relative_to_target(target_root, seed.path_abs.as_str())
        add_rule(ref_of(set), rel.as_str(), seed.category, false)
        rel.release()
        index += 1


function compare_entries(left: ptr[BuildInput], right: ptr[BuildInput]) -> int:
    return unsafe: read(left).path_rel.as_str().compare(unsafe: read(right).path_rel.as_str())


function compare_rules(left: ptr[InputRule], right: ptr[InputRule]) -> int:
    let by_path = unsafe: read(left).path_rel.as_str().compare(unsafe: read(right).path_rel.as_str())
    if by_path != 0:
        return by_path
    return unsafe: read(left).category.compare(unsafe: read(right).category)


public function resolve_build_inputs(
    target: ref[project_mod.Target],
    program: loader.Program,
    seeds: ref[vec.Vec[InputSeed]],
) -> BuildInputSet:
    var set = BuildInputSet(
        entries = vec.Vec[BuildInput].create(),
        rules = vec.Vec[InputRule].create(),
        directories = vec.Vec[InputRule].create(),
        complete = true,
        error = string.String.create(),
    )
    add_seed_inputs(ref_of(set), target.path_root.as_str(), seeds)
    if target.has_package:
        var manifest_path = path_ops.join(target.package_root.as_str(), "package.toml")
        add_file_absolute(
            ref_of(set), target.path_root.as_str(), manifest_path.as_str(), "manifest",
        )
        manifest_path.release()
        var lock_path = path_ops.join(target.package_root.as_str(), "package.lock")
        if fs.is_file(lock_path.as_str()):
            add_file_absolute(
                ref_of(set), target.path_root.as_str(), lock_path.as_str(), "lockfile",
            )
        lock_path.release()
    var assets_index: ptr_uint = 0
    while assets_index < target.build_assets.len():
        let item = target.build_assets.get(assets_index) else:
            break
        add_declared_path(
            ref_of(set), target.path_root.as_str(),
            unsafe: read(item).as_str(), "asset",
        )
        assets_index += 1
    var sources_index: ptr_uint = 0
    while sources_index < target.build_sources.len():
        let item = target.build_sources.get(sources_index) else:
            break
        add_file_absolute(
            ref_of(set), target.path_root.as_str(),
            unsafe: read(item).as_str(), "native-source",
        )
        sources_index += 1
    match target.build_template:
        Option.some as template:
            add_file_absolute(
                ref_of(set), target.path_root.as_str(), template.value.as_str(), "asset",
            )
        Option.none:
            pass
    match target.build_linker_script:
        Option.some as link_script:
            add_file_absolute(
                ref_of(set), target.path_root.as_str(), link_script.value.as_str(), "native-source",
            )
        Option.none:
            pass
    var (owned_include_dirs, include_dir_views) = collect_compiler_include_dirs(ref_of(target), ref_of(set))
    defer:
        release_owned_strings(ref_of(owned_include_dirs))
        include_dir_views.release()
    add_local_headers(ref_of(set), ref_of(target), program, include_dir_views.as_span())
    add_declared_native_inputs(ref_of(set), ref_of(target), include_dir_views.as_span())
    add_dependency_inputs(ref_of(set), ref_of(target))
    set.entries.sort_by(compare_entries)
    set.rules.sort_by(compare_rules)
    set.directories.sort_by(compare_rules)
    return set


function append_category(output: ref[vec.Vec[string.String]], category: str) -> void:
    var index: ptr_uint = 0
    while index < output.len():
        let item = output.get(index) else:
            break
        if unsafe: read(item).as_str().equal(category):
            return
        index += 1
    output.push(string.String.from_str(category))


## Append every category proven for `path_rel` by the resolved input rules.
## Returns true when the path is a known build input (exact or directory member).
public function classify_path(
    set: ref[BuildInputSet],
    path_rel: str,
    output: ref[vec.Vec[string.String]],
) -> bool:
    var matched = false
    var index: ptr_uint = 0
    while index < set.rules.len():
        let rule_ptr = set.rules.get(index) else:
            break
        let rule = unsafe: read(rule_ptr)
        if rule.path_rel.as_str().equal(path_rel):
            append_category(ref_of(output), rule.category)
            matched = true
        index += 1
    index = 0
    while index < set.directories.len():
        let rule_ptr = set.directories.get(index) else:
            break
        let rule = unsafe: read(rule_ptr)
        let dir_rel = rule.path_rel.as_str()
        var contained = dir_rel.equal(".")
        if not contained and path_rel.len > dir_rel.len and path_rel.byte_at(dir_rel.len) == 47:
            contained = path_rel.starts_with(dir_rel)
        if contained:
            append_category(ref_of(output), rule.category)
            matched = true
        index += 1
    return matched


## True when a fresh resolution covers the same inputs with the same hashes.
public function same_coverage(
    left: ref[BuildInputSet],
    right: ref[BuildInputSet],
) -> bool:
    if left.complete != right.complete:
        return false
    if not left.complete:
        return left.error.as_str().equal(right.error.as_str())
    if left.entries.len() != right.entries.len():
        return false
    var index: ptr_uint = 0
    while index < left.entries.len():
        let left_ptr = left.entries.get(index) else:
            break
        let right_ptr = right.entries.get(index) else:
            return false
        let left_entry = unsafe: read(left_ptr)
        let right_entry = unsafe: read(right_ptr)
        if not left_entry.path_rel.as_str().equal(right_entry.path_rel.as_str()):
            return false
        if not left_entry.content_hash.as_str().equal(right_entry.content_hash.as_str()):
            return false
        index += 1
    return true
