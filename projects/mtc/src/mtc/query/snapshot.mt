## Request-scoped read-only analysis snapshot shared by query, context, impact
## and verify.  Owns one checked `loader.Program` and the project file set that
## was read with the same package/manifest/platform/root rules as `mtc check`.

import std.fs as fs
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.loader.module_loader as loader
import mtc.loader.path_resolver as resolver
import mtc.parser.ast as ast
import mtc.query.inputs as inputs_mod
import mtc.query.project as project_mod
import mtc.semantic.analyzer as analyzer
import mtc.strings as strings

public struct ProjectFile:
    path_rel: string.String
    path_abs: string.String
    module_name: string.String
    content_hash: uint
    is_expect_error: bool


extending ProjectFile:
    public editable function release() -> void:
        this.path_rel.release()
        this.path_abs.release()
        this.module_name.release()

public struct ModuleInfo:
    ## Borrowed from the loader's analysis; valid while the Snapshot lives.
    name: str
    path_rel: string.String
    path_abs: string.String
    ## Borrowed source text (for offsets, excerpts, docs, ranges).
    source: str
    source_file: ast.SourceFile
    analysis: ptr[analyzer.Analysis]
    is_external: bool
    content_hash: uint


extending ModuleInfo:
    public editable function release() -> void:
        this.path_rel.release()
        this.path_abs.release()

public struct Snapshot:
    program: loader.Program
    modules: vec.Vec[ModuleInfo]
    project_files: vec.Vec[ProjectFile]
    path_root: string.String
    package_name: Option[string.String]
    package_kind: str
    has_package: bool
    entry_rel: string.String
    root_module: string.String
    target_label: string.String
    source_root_rel: Option[string.String]
    dependency_modules: vec.Vec[string.String]
    platform: resolver.Platform
    error_count: ptr_uint
    manifest_hash: uint
    lock_hash: uint
    build_inputs: inputs_mod.BuildInputSet
    source_target: project_mod.Target


extending Snapshot:
    public editable function release() -> void:
        var index: ptr_uint = 0
        while index < this.modules.len():
            let item = this.modules.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.modules.release()
        index = 0
        while index < this.project_files.len():
            let item = this.project_files.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.project_files.release()
        this.path_root.release()
        match this.package_name:
            Option.some as package_name:
                package_name.value.release()
            Option.none:
                pass
        this.entry_rel.release()
        this.root_module.release()
        this.target_label.release()
        match this.source_root_rel:
            Option.some as source_rel:
                source_rel.value.release()
            Option.none:
                pass
        var di: ptr_uint = 0
        while di < this.dependency_modules.len():
            let item = this.dependency_modules.get(di) else:
                break
            unsafe:
                read(item).release()
            di += 1
        this.dependency_modules.release()
        this.build_inputs.release()
        this.source_target.release()
        this.program.release()

    public function has_errors() -> bool:
        return this.error_count > 0

    public function module_count() -> ptr_uint:
        return this.modules.len()

    public function module_at(index: ptr_uint) -> ptr[ModuleInfo]?:
        return this.modules.get(index)

    public function find_module(name: str) -> ptr[ModuleInfo]?:
        var index: ptr_uint = 0
        while index < this.modules.len():
            let item = this.modules.get(index) else:
                break
            if unsafe: read(item).name.equal(name):
                return item
            index += 1
        return null

    public function project_file_count() -> ptr_uint:
        return this.project_files.len()

    public function project_file_at(index: ptr_uint) -> ptr[ProjectFile]?:
        return this.project_files.get(index)

    ## True when the rescan of the target still selects the same project files
    ## with the same content hashes (detects edits, additions and deletions).
    public editable function is_fresh() -> bool:
        var (rescanned, priorities) = scan_project(ref_of(this.source_target))
        priorities.release()
        defer:
            var cleanup: ptr_uint = 0
            while cleanup < rescanned.len():
                let item = rescanned.get(cleanup) else:
                    break
                unsafe:
                    read(item).release()
                cleanup += 1
            rescanned.release()
        if rescanned.len() != this.project_files.len():
            return false
        var index: ptr_uint = 0
        while index < this.project_files.len():
            let existing_ptr = this.project_files.get(index) else:
                break
            let fresh_ptr = rescanned.get(index) else:
                return false
            let existing = unsafe: read(existing_ptr)
            let fresh = unsafe: read(fresh_ptr)
            if not existing.path_rel.as_str().equal(fresh.path_rel.as_str()):
                return false
            if existing.is_expect_error != fresh.is_expect_error:
                return false
            if existing.content_hash != fresh.content_hash:
                return false
            index += 1
        var mi: ptr_uint = 0
        while mi < this.modules.len():
            let mod_ptr = this.modules.get(mi) else:
                break
            let mod = unsafe: read(mod_ptr)
            mi += 1
            if mod.is_external:
                continue
            match fs.read_text(mod.path_abs.as_str()):
                Result.success as payload:
                    var text = payload.value
                    defer: text.release()
                    if strings.fnv1a_hash(text.as_str()) != mod.content_hash:
                        return false
                Result.failure:
                    return false
        if this.source_target.has_package:
            var manifest_path = path_ops.join(this.source_target.package_root.as_str(), "package.toml")
            defer: manifest_path.release()
            match fs.read_text(manifest_path.as_str()):
                Result.success as payload:
                    var text = payload.value
                    defer: text.release()
                    if strings.fnv1a_hash(text.as_str()) != this.manifest_hash:
                        return false
                Result.failure:
                    return false
            var lock_path = path_ops.join(this.source_target.package_root.as_str(), "package.lock")
            defer: lock_path.release()
            var current_lock_hash: uint = 0
            if fs.is_file(lock_path.as_str()):
                match fs.read_text(lock_path.as_str()):
                    Result.success as payload:
                        var text = payload.value
                        defer: text.release()
                        current_lock_hash = strings.fnv1a_hash(text.as_str())
                    Result.failure:
                        return false
            if current_lock_hash != this.lock_hash:
                return false
        var seeds = seed_build_inputs(ref_of(this.project_files), ref_of(this.modules))
        defer: release_seed_inputs(ref_of(seeds))
        var fresh_inputs = inputs_mod.resolve_build_inputs(
            ref_of(this.source_target), this.program, ref_of(seeds),
        )
        defer: fresh_inputs.release()
        return inputs_mod.same_coverage(ref_of(this.build_inputs), ref_of(fresh_inputs))


function platform_eligible(path: str, platform: resolver.Platform) -> bool:
    match resolver.platform_suffix_for_path(path):
        Option.some as suffix:
            if suffix.value == platform:
                return true
            if platform == resolver.Platform.android and suffix.value == resolver.Platform.linux:
                return true
            return false
        Option.none:
            return true


function platform_priority(path: str, platform: resolver.Platform) -> int:
    match resolver.platform_suffix_for_path(path):
        Option.some as suffix:
            if suffix.value == platform:
                return 3
            return 1
        Option.none:
            return 2


function path_ignored(rel: str) -> bool:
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


function has_nested_package(root: str, rel: str) -> bool:
    var start: ptr_uint = 0
    var i: ptr_uint = 0
    while i < rel.len:
        if rel.byte_at(i) == 47:
            var prefix = path_ops.join(root, rel.slice(0, i))
            defer: prefix.release()
            var manifest = path_ops.join(prefix.as_str(), "package.toml")
            defer: manifest.release()
            if fs.is_file(manifest.as_str()):
                return true
            start = i + 1
        i += 1
    return false


function text_has_expect_error(text: str) -> bool:
    var start: ptr_uint = 0
    var i: ptr_uint = 0
    while i <= text.len:
        if i == text.len or text.byte_at(i) == 10:
            let line = text.slice(start, i - start).trim_ascii_whitespace()
            if line.starts_with("# expect-error:"):
                return true
            start = i + 1
        i += 1
    return false


function relative_path_owned(path: str, root: str) -> string.String:
    match path_ops.relative_path(path, root):
        Option.some as rel:
            return rel.value
        Option.none:
            return string.String.from_str(path)


function module_is_external(name: str, abs_path: str) -> bool:
    if name.equal("std.option") or name.equal("std.result") or name.equal("std.fmt"):
        return true
    var compiler_roots = resolver.compiler_root_candidates()
    defer:
        var cleanup_index: ptr_uint = 0
        while cleanup_index < compiler_roots.len():
            let item = compiler_roots.get(cleanup_index) else:
                break
            unsafe:
                read(item).release()
            cleanup_index += 1
        compiler_roots.release()
    var index: ptr_uint = 0
    while index < compiler_roots.len():
        let root_item = compiler_roots.get(index) else:
            break
        var std_dir = path_ops.join(unsafe: read(root_item).as_str(), "std")
        defer: std_dir.release()
        match path_ops.relative_path(abs_path, std_dir.as_str()):
            Option.some as rel:
                var owned = rel.value
                defer: owned.release()
                let text = owned.as_str()
                if text.len > 0 and not text.equal("..") and not text.starts_with("../"):
                    return true
            Option.none:
                pass
        index += 1
    return false


function read_project_file(
    path: str,
    rel_owner_in: string.String,
    target: ref[project_mod.Target],
) -> Option[ProjectFile]:
    var rel_owner = rel_owner_in
    var content_hash: uint = 0
    var expect_error = false
    var generated = false
    match fs.read_text(path):
        Result.success as payload:
            var text = payload.value
            defer: text.release()
            if text.as_str().starts_with("# generated by mtc"):
                generated = true
            else:
                content_hash = strings.fnv1a_hash(text.as_str())
                expect_error = text_has_expect_error(text.as_str())
        Result.failure:
            rel_owner.release()
            return Option[ProjectFile].none
    if generated:
        rel_owner.release()
        return Option[ProjectFile].none
    var module_name = resolver.infer_module_name(path, target.roots_span())
    return Option[ProjectFile].some(value = ProjectFile(
        path_rel = rel_owner,
        path_abs = string.String.from_str(path),
        module_name = module_name,
        content_hash = content_hash,
        is_expect_error = expect_error,
    ))


function compare_project_files(left: ptr[ProjectFile], right: ptr[ProjectFile]) -> int:
    let by_path = unsafe: read(left).path_rel.as_str().compare(unsafe: read(right).path_rel.as_str())
    if by_path != 0:
        return by_path
    return unsafe: read(left).module_name.as_str().compare(unsafe: read(right).module_name.as_str())


function scan_project(target: ref[project_mod.Target]) -> (vec.Vec[ProjectFile], vec.Vec[int]):
    var selected = vec.Vec[ProjectFile].create()
    var priorities = vec.Vec[int].create()
    if not target.has_package:
        match target.entry_abs:
            Option.some as entry_opt:
                let entry = entry_opt.value.as_str()
                if not fs.is_file(entry):
                    return (selected, priorities)
                var rel = relative_path_owned(entry, target.path_root.as_str())
                match read_project_file(entry, rel, target):
                    Option.some as file_opt:
                        selected.push(file_opt.value)
                        priorities.push(2)
                    Option.none:
                        pass
            Option.none:
                pass
        return (selected, priorities)

    match fs.list_files_recursive(target.package_root.as_str()):
        Result.failure:
            return (selected, priorities)
        Result.success as payload:
            var entries = payload.value
            defer: entries.release()
            var index: ptr_uint = 0
            while index < entries.len():
                let path = entries.get(index) else:
                    break
                index += 1
                if not path.ends_with(".mt"):
                    continue
                var rel = relative_path_owned(path, target.path_root.as_str())
                if path_ignored(rel.as_str()) or has_nested_package(target.package_root.as_str(), rel.as_str()):
                    rel.release()
                    continue
                let base = path_ops.basename(path)
                if base.starts_with("__mt_test_runner_") or base.equal("__mt_snapshot_root.mt"):
                    rel.release()
                    continue
                if not platform_eligible(path, target.platform):
                    rel.release()
                    continue
                var candidate_opt = read_project_file(path, rel, target)
                match candidate_opt:
                    Option.some as candidate:
                        let priority = platform_priority(path, target.platform)
                        var existing_index: Option[ptr_uint] = Option[ptr_uint].none
                        var scanned: ptr_uint = 0
                        while scanned < selected.len():
                            let existing_ptr = selected.get(scanned) else:
                                break
                            let existing = unsafe: read(existing_ptr)
                            if (
                                existing.module_name.as_str().equal(candidate.value.module_name.as_str())
                                and existing.is_expect_error == candidate.value.is_expect_error
                            ):
                                existing_index = Option[ptr_uint].some(value = scanned)
                                break
                            scanned += 1
                        match existing_index:
                            Option.some as at_opt:
                                let at = at_opt.value
                                let existing_ptr = selected.get(at) else:
                                    var owned_candidate = candidate.value
                                    owned_candidate.release()
                                    continue
                                let existing_priority_ptr = priorities.get(at) else:
                                    var owned_candidate = candidate.value
                                    owned_candidate.release()
                                    continue
                                let existing_priority = unsafe: read(existing_priority_ptr)
                                var replace = false
                                if priority > existing_priority:
                                    replace = true
                                else if priority == existing_priority:
                                    let existing = unsafe: read(existing_ptr)
                                    if candidate.value.path_rel.as_str().compare(existing.path_rel.as_str()) < 0:
                                        replace = true
                                if replace:
                                    unsafe:
                                        read(existing_ptr).release()
                                        read(existing_ptr) = candidate.value
                                        read(existing_priority_ptr) = priority
                                else:
                                    var owned_candidate = candidate.value
                                    owned_candidate.release()
                            Option.none:
                                selected.push(candidate.value)
                                priorities.push(priority)
                    Option.none:
                        pass
            selected.sort_by(compare_project_files)
            return (selected, priorities)


function discover_project_files(target: ref[project_mod.Target]) -> vec.Vec[ProjectFile]:
    let (scanned_files, scanned_priorities) = scan_project(target)
    var priorities = scanned_priorities
    priorities.release()
    return scanned_files


function copy_optional_string(value: Option[string.String]) -> Option[string.String]:
    match value:
        Option.some as owned:
            return Option[string.String].some(value = string.String.from_str(owned.value.as_str()))
        Option.none:
            return Option[string.String].none


function compare_dependency_names(left: ptr[string.String], right: ptr[string.String]) -> int:
    return unsafe: read(left).as_str().compare(unsafe: read(right).as_str())


function seed_build_inputs(
    project_files: ref[vec.Vec[ProjectFile]],
    modules: ref[vec.Vec[ModuleInfo]],
) -> vec.Vec[inputs_mod.InputSeed]:
    var seeds = vec.Vec[inputs_mod.InputSeed].create()
    var index: ptr_uint = 0
    while index < project_files.len():
        let item = project_files.get(index) else:
            break
        let file = unsafe: read(item)
        seeds.push(inputs_mod.InputSeed(
            path_abs = string.String.from_str(file.path_abs.as_str()),
            category = "source",
        ))
        index += 1
    index = 0
    while index < modules.len():
        let item = modules.get(index) else:
            break
        let mod = unsafe: read(item)
        if mod.is_external:
            index += 1
            continue
        var duplicate = false
        var seed_index: ptr_uint = 0
        while seed_index < seeds.len():
            let existing = seeds.get(seed_index) else:
                break
            if unsafe: read(existing).path_abs.as_str().equal(mod.path_abs.as_str()):
                duplicate = true
                break
            seed_index += 1
        if not duplicate:
            seeds.push(inputs_mod.InputSeed(
                path_abs = string.String.from_str(mod.path_abs.as_str()),
                category = "source",
            ))
        index += 1
    return seeds


function release_seed_inputs(seeds: ref[vec.Vec[inputs_mod.InputSeed]]) -> void:
    var index: ptr_uint = 0
    while index < seeds.len():
        let item = seeds.get(index) else:
            break
        unsafe:
            read(item).path_abs.release()
        index += 1
    seeds.release()


## Load one request snapshot for `target`.  Every active project module is
## loaded through an in-memory import root so tests and sibling library modules
## outside the build entry graph are visible to query/context/impact/verify
## without writing to the project tree.
public function open_snapshot(target: ref[project_mod.Target]) -> Snapshot:
    var manifest_hash: uint = 0
    var lock_hash: uint = 0
    if target.has_package:
        var manifest_path = path_ops.join(target.package_root.as_str(), "package.toml")
        defer: manifest_path.release()
        match fs.read_text(manifest_path.as_str()):
            Result.success as payload:
                var text = payload.value
                defer: text.release()
                manifest_hash = strings.fnv1a_hash(text.as_str())
            Result.failure:
                pass
        var lock_path = path_ops.join(target.package_root.as_str(), "package.lock")
        defer: lock_path.release()
        if fs.is_file(lock_path.as_str()):
            match fs.read_text(lock_path.as_str()):
                Result.success as payload:
                    var text = payload.value
                    defer: text.release()
                    lock_hash = strings.fnv1a_hash(text.as_str())
                Result.failure:
                    pass

    var project_files = discover_project_files(target)
    defer:
        var cleanup_project: ptr_uint = 0
        while cleanup_project < project_files.len():
            let item = project_files.get(cleanup_project) else:
                break
            unsafe:
                read(item).release()
            cleanup_project += 1
        project_files.release()

    var root_source = string.String.create()
    defer: root_source.release()
    var imported_modules = vec.Vec[string.String].create()
    defer:
        var cleanup_import: ptr_uint = 0
        while cleanup_import < imported_modules.len():
            let item = imported_modules.get(cleanup_import) else:
                break
            unsafe:
                read(item).release()
            cleanup_import += 1
        imported_modules.release()
    var import_index: ptr_uint = 0
    var file_index: ptr_uint = 0
    while file_index < project_files.len():
        let item = project_files.get(file_index) else:
            break
        let file = unsafe: read(item)
        if not file.is_expect_error:
            var duplicate = false
            var di: ptr_uint = 0
            while di < imported_modules.len():
                let existing = imported_modules.get(di) else:
                    break
                if unsafe: read(existing).as_str().equal(file.module_name.as_str()):
                    duplicate = true
                    break
                di += 1
            if not duplicate:
                imported_modules.push(string.String.from_str(file.module_name.as_str()))
                root_source.append("import ")
                root_source.append(file.module_name.as_str())
                root_source.append(" as __mt_snapshot_")
                var number = string.String.create()
                defer: number.release()
                fmt_append_uint(ref_of(number), import_index)
                root_source.append(number.as_str())
                root_source.push_byte(10)
                import_index += 1
        file_index += 1
    if root_source.len() == 0:
        root_source.push_byte(10)

    var virtual_path = path_ops.join(target.path_root.as_str(), "__mt_snapshot_root.mt")
    defer: virtual_path.release()
    var program = loader.check_program_with_source(
        virtual_path.as_str(),
        target.roots_span(),
        target.platform,
        root_source.as_str(),
        false,
        null,
        null,
    )

    var modules = vec.Vec[ModuleInfo].create()
    var analyses_index: ptr_uint = 0
    while analyses_index < program.analyses.len():
        let analysis_ptr = program.analyses.get(analyses_index) else:
            break
        let analysis = unsafe: read(analysis_ptr)
        analyses_index += 1
        if analysis.source_path.equal(virtual_path.as_str()):
            continue
        var loaded_name = ""
        var loaded_path = ""
        var loaded_source = ""
        var found_loaded = false
        var loaded_index: ptr_uint = 0
        while loaded_index < program.modules.len():
            let loaded_ptr = program.modules.get(loaded_index) else:
                break
            let loaded = unsafe: read(loaded_ptr)
            if loaded.module_name.as_str().equal(analysis.module_name):
                loaded_name = loaded.module_name.as_str()
                loaded_path = loaded.path.as_str()
                loaded_source = loaded.source.as_str()
                found_loaded = true
                break
            loaded_index += 1
        if not found_loaded:
            continue
        var path_rel = relative_path_owned(loaded_path, target.path_root.as_str())
        modules.push(ModuleInfo(
            name = loaded_name,
            path_rel = path_rel,
            path_abs = string.String.from_str(loaded_path),
            source = loaded_source,
            source_file = analysis.source_file,
            analysis = analysis_ptr,
            is_external = module_is_external(loaded_name, loaded_path),
            content_hash = strings.fnv1a_hash(loaded_source),
        ))

    var error_count: ptr_uint = 0
    var diag_index: ptr_uint = 0
    while diag_index < program.diagnostics.len():
        let diag_ptr = program.diagnostics.get(diag_index) else:
            break
        if unsafe: read(diag_ptr).severity.equal("error"):
            error_count += 1
        diag_index += 1

    var file_copies = vec.Vec[ProjectFile].create()
    var copy_index: ptr_uint = 0
    while copy_index < project_files.len():
        let item = project_files.get(copy_index) else:
            break
        let file = unsafe: read(item)
        file_copies.push(ProjectFile(
            path_rel = string.String.from_str(file.path_rel.as_str()),
            path_abs = string.String.from_str(file.path_abs.as_str()),
            module_name = string.String.from_str(file.module_name.as_str()),
            content_hash = file.content_hash,
            is_expect_error = file.is_expect_error,
        ))
        copy_index += 1

    var source_root_rel: Option[string.String] = Option[string.String].none
    match target.source_root:
        Option.some as source_root:
            match path_ops.relative_path(source_root.value.as_str(), target.path_root.as_str()):
                Option.some as rel:
                    if not rel.value.as_str().starts_with("../") and not rel.value.as_str().equal(".."):
                        source_root_rel = Option[string.String].some(value = rel.value)
                    else:
                        rel.value.release()
                Option.none:
                    pass
        Option.none:
            pass

    var dependency_modules = vec.Vec[string.String].create()
    var mi: ptr_uint = 0
    while mi < modules.len():
        let mod_ptr = modules.get(mi) else:
            break
        let mod = unsafe: read(mod_ptr)
        mi += 1
        if mod.is_external or mod.name.len == 0:
            continue
        var in_project = false
        var pi: ptr_uint = 0
        while pi < file_copies.len():
            let pf_ptr = file_copies.get(pi) else:
                break
            let pf = unsafe: read(pf_ptr)
            if pf.path_rel.as_str().equal(mod.path_rel.as_str()):
                in_project = true
                break
            pi += 1
        if in_project:
            continue
        var exists = false
        var di: ptr_uint = 0
        while di < dependency_modules.len():
            let item = dependency_modules.get(di) else:
                break
            if unsafe: read(item).as_str().equal(mod.name):
                exists = true
                break
            di += 1
        if not exists:
            dependency_modules.push(string.String.from_str(mod.name))
    dependency_modules.sort_by(compare_dependency_names)
    var seeds = seed_build_inputs(ref_of(project_files), ref_of(modules))
    defer: release_seed_inputs(ref_of(seeds))
    var build_inputs = inputs_mod.resolve_build_inputs(ref_of(target), program, ref_of(seeds))

    return Snapshot(
        program = program,
        modules = modules,
        project_files = file_copies,
        path_root = string.String.from_str(target.path_root.as_str()),
        package_name = copy_optional_string(target.package_name),
        package_kind = target.package_kind,
        has_package = target.has_package,
        entry_rel = string.String.from_str(target.entry_rel.as_str()),
        root_module = string.String.from_str(target.root_module.as_str()),
        target_label = string.String.from_str(target.target_label.as_str()),
        source_root_rel = source_root_rel,
        dependency_modules = dependency_modules,
        platform = target.platform,
        error_count = error_count,
        manifest_hash = manifest_hash,
        lock_hash = lock_hash,
        build_inputs = build_inputs,
        source_target = project_mod.copy_target(target),
    )


## Small local decimal formatter (avoids depending on std.fmt for one number).
function fmt_append_uint(output: ref[string.String], value: ptr_uint) -> void:
    if value == 0:
        output.push_byte(48)
        return
    var digits = vec.Vec[ubyte].create()
    defer: digits.release()
    var remaining = value
    while remaining > 0:
        digits.push(ubyte<-(remaining % 10) + 48)
        remaining = remaining / 10
    var index = digits.len()
    while index > 0:
        index -= 1
        let item = digits.get(index) else:
            break
        output.push_byte(unsafe: read(item))
