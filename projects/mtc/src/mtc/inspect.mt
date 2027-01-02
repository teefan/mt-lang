## `mtc inspect` — semantic inspection contract `mtc.inspect.v1`.
##
## Inspection loads and checks the same program `mtc check`/`mtc build` would
## check, without lowering, linking, or executing user code.  It emits one
## deterministic JSON document on success and no usable document on failure.

import std.env as env
import std.fs as fs
import std.path as path_ops
import std.str as str
import std.string as string
import std.vec as vec

import mtc.cli_help as cli_help
import mtc.loader.module_loader as loader
import mtc.loader.path_resolver as resolver
import mtc.parser.ast as ast
import mtc.semantic.analyzer as analyzer
import mtc.inspect.context as inspect_ctx
import mtc.inspect.declarations as inspect_declarations
import mtc.inspect.json as inspect_json
import mtc.inspect.source as inspect_source

public const SCHEMA: str = "mtc.inspect.v1"

public struct Outcome:
    ok: bool
    json: string.String
    diagnostics: vec.Vec[inspect_ctx.Diagnostic]


extending Outcome:
    public editable function release() -> void:
        this.json.release()
        var index: ptr_uint = 0
        while index < this.diagnostics.len():
            let item = this.diagnostics.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        this.diagnostics.release()


struct ImportInfo:
    module_name: string.String
    alias: string.String
    is_external: bool
    line: ptr_uint
    column: ptr_uint


extending ImportInfo:
    public editable function release() -> void:
        this.module_name.release()
        this.alias.release()


## Target identity string recorded in the document (`linux-x86_64` etc.).
public function target_label(platform: resolver.Platform) -> str:
    match platform:
        resolver.Platform.windows:
            return "windows-x86_64"
        resolver.Platform.wasm:
            return "wasm32"
        resolver.Platform.android:
            return "android-arm64-v8a"
        _:
            return "linux-x86_64"


## Compiler commit identity: `MT_LANG_COMMIT` when the toolchain provides one,
## otherwise the literal `"unknown"`.  This is metadata about the invoking
## toolchain, never a source-tree path.
function compiler_commit_text() -> string.String:
    match env.get("MT_LANG_COMMIT"):
        Option.some as configured:
            let trimmed = configured.value.trim_ascii_whitespace()
            if trimmed.len > 0:
                return string.String.from_str(trimmed)
        Option.none:
            pass
    return string.String.from_str("unknown")


## Determine the stable path root: the nearest ancestor package directory, or
## the entry file's directory when the entry is not inside a package.
function determine_path_root(entry_abs: str) -> string.String:
    let package_dir = fs.find_ancestor_containing(entry_abs, "package.toml")
    match package_dir:
        Option.some as found:
            var owned = found.value
            defer: owned.release()
            return loader.absolute_path(owned.as_str())
        Option.none:
            var directory = string.String.from_str(path_ops.dirname(entry_abs))
            var result = loader.absolute_path(directory.as_str())
            directory.release()
            return result


function module_is_stdlib_path(path: str, compiler_roots: vec.Vec[string.String]) -> bool:
    var index: ptr_uint = 0
    while index < compiler_roots.len():
        let root_ptr = compiler_roots.get(index) else:
            break
        var std_dir = path_ops.join(unsafe: read(root_ptr).as_str(), "std")
        let inside = inspect_ctx.path_under_directory(path, std_dir.as_str())
        std_dir.release()
        if inside:
            return true
        index += 1
    return false


function module_is_external(loaded: loader.LoadedModule, compiler_roots: vec.Vec[string.String]) -> bool:
    let name = loaded.module_name.as_str()
    if name.equal("std.option") or name.equal("std.result") or name.equal("std.fmt"):
        return true
    var abs_path = loader.absolute_path(loaded.path.as_str())
    defer: abs_path.release()
    return module_is_stdlib_path(abs_path.as_str(), compiler_roots)


function build_module_entries_skipping(
    ctx: ref[inspect_ctx.Context],
    program: ref[loader.Program],
    skip_module: str,
) -> void:
    var index: ptr_uint = 0
    while index < program.modules.len():
        let module_ptr = program.modules.get(index) else:
            break
        let loaded = unsafe: read(module_ptr)
        if skip_module.len > 0 and loaded.module_name.as_str().equal(skip_module):
            index += 1
            continue
        var abs_path = loader.absolute_path(loaded.path.as_str())
        defer: abs_path.release()
        var relative = inspect_ctx.relative_path_text(abs_path.as_str(), ctx.path_root.as_str())
        let is_external = module_is_external(loaded, ctx.compiler_roots)
        ctx.modules.push(inspect_ctx.ModuleEntry(
            name = loaded.module_name.as_str(),
            loaded = module_ptr,
            path_rel = relative,
            is_external = is_external,
        ))
        index += 1


function build_module_entries(
    ctx: ref[inspect_ctx.Context],
    program: ref[loader.Program],
) -> void:
    build_module_entries_skipping(ctx, program, "")


function copy_program_errors(ctx: ref[inspect_ctx.Context], program: ref[loader.Program]) -> void:
    var index: ptr_uint = 0
    while index < program.diagnostics.len():
        let item = program.diagnostics.get(index) else:
            break
        let diagnostic = unsafe: read(item)
        if diagnostic.severity.equal("error"):
            var relative = inspect_ctx.relative_path_text(
                diagnostic.path.as_str(), ctx.path_root.as_str()
            )
            defer: relative.release()
            inspect_ctx.report(
                ctx, relative.as_str(), diagnostic.line, diagnostic.column,
                diagnostic.code, diagnostic.message.as_str(),
            )
        index += 1


function find_root_entry(ctx: ref[inspect_ctx.Context], root_name: str) -> ptr[inspect_ctx.ModuleEntry]?:
    let entry = inspect_ctx.find_module(ctx, root_name) else:
        return null
    return entry


function sorted_project_indices(ctx: ref[inspect_ctx.Context]) -> vec.Vec[ptr_uint]:
    var indices = vec.Vec[ptr_uint].create()
    var index: ptr_uint = 0
    while index < ctx.modules.len():
        let item = ctx.modules.get(index) else:
            break
        if not unsafe: read(item).is_external:
            indices.push(index)
        index += 1
    var i: ptr_uint = 1
    while i < indices.len():
        let current_ptr = indices.get(i) else:
            break
        let current_index = unsafe: read(current_ptr)
        var j = i
        while j > 0:
            let prev_ptr = indices.get(j - 1) else:
                break
            let prev_index = unsafe: read(prev_ptr)
            let current_entry = ctx.modules.get(current_index) else:
                break
            let prev_entry = ctx.modules.get(prev_index) else:
                break
            if unsafe: read(prev_entry).name.compare(unsafe: read(current_entry).name) <= 0:
                break
            let slot = indices.get(j) else:
                break
            unsafe:
                read(slot) = prev_index
            j -= 1
        let target = indices.get(j) else:
            break
        unsafe:
            read(target) = current_index
        i += 1
    return indices


function import_alias_for(decl: ast.Decl) -> str:
    match decl:
        ast.Decl.decl_import as imported:
            match imported.alias_name:
                Option.some as alias:
                    return alias.value
                Option.none:
                    if imported.path.parts.len == 0:
                        return ""
                    unsafe:
                        return read(imported.path.parts.data + (imported.path.parts.len - 1))
        _:
            return ""


function collect_imports(
    ctx: ref[inspect_ctx.Context],
    file: ast.SourceFile,
    imports: ref[vec.Vec[ImportInfo]],
) -> void:
    var index: ptr_uint = 0
    while index < file.imports.len:
        let decl = unsafe: read(file.imports.data + index)
        match decl:
            ast.Decl.decl_import as imported:
                var module_name = inspect_ctx.merge_qname(imported.path)
                let alias_text = import_alias_for(decl)
                var alias = string.String.from_str(alias_text)
                let is_external = inspect_ctx.module_is_external(ctx, module_name.as_str())
                imports.push(ImportInfo(
                    module_name = module_name,
                    alias = alias,
                    is_external = is_external,
                    line = imported.path.line,
                    column = imported.path.column,
                ))
            _:
                pass
        index += 1


function sort_imports(imports: ref[vec.Vec[ImportInfo]]) -> void:
    var i: ptr_uint = 1
    while i < imports.len():
        let current_ptr = imports.get(i) else:
            break
        let current = unsafe: read(current_ptr)
        var j = i
        while j > 0:
            let prev_ptr = imports.get(j - 1) else:
                break
            let prev = unsafe: read(prev_ptr)
            if compare_imports(prev, current) <= 0:
                break
            let slot = imports.get(j) else:
                break
            unsafe:
                read(slot) = prev
            j -= 1
        let target = imports.get(j) else:
            break
        unsafe:
            read(target) = current
        i += 1


function compare_imports(left: ImportInfo, right: ImportInfo) -> int:
    let by_module = left.module_name.as_str().compare(right.module_name.as_str())
    if by_module != 0:
        return by_module
    let by_alias = left.alias.as_str().compare(right.alias.as_str())
    if by_alias != 0:
        return by_alias
    if left.line < right.line:
        return -1
    if left.line > right.line:
        return 1
    return 0


function collect_external_names(
    ctx: ref[inspect_ctx.Context],
    project_indices: vec.Vec[ptr_uint],
    names: ref[vec.Vec[string.String]],
) -> void:
    var index: ptr_uint = 0
    while index < project_indices.len():
        let pindex = project_indices.get(index) else:
            break
        let entry = ctx.modules.get(unsafe: read(pindex)) else:
            break
        let loaded = unsafe: read(unsafe: read(entry).loaded)
        var file = loaded.source_file
        var i: ptr_uint = 0
        while i < file.imports.len:
            let decl = unsafe: read(file.imports.data + i)
            match decl:
                ast.Decl.decl_import as imported:
                    var module_name = inspect_ctx.merge_qname(imported.path)
                    defer: module_name.release()
                    if inspect_ctx.module_is_external(ctx, module_name.as_str()):
                        if not contains_owned_str(ref_of(names), module_name.as_str()):
                            names.push(string.String.from_str(module_name.as_str()))
                _:
                    pass
            i += 1
        index += 1
    sort_str_vec(ref_of(names))


function contains_owned_str(values: ref[vec.Vec[string.String]], needle: str) -> bool:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        if unsafe: read(item).as_str().equal(needle):
            return true
        index += 1
    return false


function sort_str_vec(values: ref[vec.Vec[string.String]]) -> void:
    var i: ptr_uint = 1
    while i < values.len():
        let current_ptr = values.get(i) else:
            break
        let current = unsafe: read(current_ptr)
        var j = i
        while j > 0:
            let prev_ptr = values.get(j - 1) else:
                break
            if unsafe: read(prev_ptr).as_str().compare(current.as_str()) <= 0:
                break
            let slot = values.get(j) else:
                break
            unsafe:
                read(slot) = unsafe: read(prev_ptr)
            j -= 1
        let target = values.get(j) else:
            break
        unsafe:
            read(target) = current
        i += 1


function release_owned_str_vec(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let item = values.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    values.release()


function write_imports(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    imports: vec.Vec[ImportInfo],
    view: ref[inspect_source.SourceView],
) -> void:
    output.push_byte(91)
    var index: ptr_uint = 0
    while index < imports.len():
        if index > 0:
            output.push_byte(44)
        let item = imports.get(index) else:
            break
        let info = unsafe: read(item)
        output.push_byte(123)
        var first = true
        inspect_json.key_string(output, ref_of(first), "module", info.module_name.as_str())
        inspect_json.key_string(output, ref_of(first), "alias", info.alias.as_str())
        inspect_json.key_bool(output, ref_of(first), "external", info.is_external)
        inspect_json.key(output, ref_of(first), "range")
        let start = inspect_source.position_offset(view, info.line, info.column)
        var end_line = info.line
        if info.line > 0 and info.line <= inspect_source.line_count(view):
            end_line = info.line
        let end = inspect_source.line_end_offset(view, end_line)
        inspect_source.write_range(output, view, start, end)
        output.push_byte(125)
        index += 1
    output.push_byte(93)


function release_imports(imports: ref[vec.Vec[ImportInfo]]) -> void:
    var index: ptr_uint = 0
    while index < imports.len():
        let item = imports.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    imports.release()


function write_module_json(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    entry: ptr[inspect_ctx.ModuleEntry],
) -> void:
    let loaded_entry = unsafe: read(entry)
    let loaded = unsafe: read(loaded_entry.loaded)
    var view = inspect_source.create_view(loaded.source.as_str())
    defer: inspect_source.release_view(ref_of(view))
    var imports = vec.Vec[ImportInfo].create()
    defer: release_imports(ref_of(imports))
    collect_imports(ctx, loaded.source_file, ref_of(imports))
    sort_imports(ref_of(imports))
    output.push_byte(123)
    var first = true
    inspect_json.key_string(output, ref_of(first), "name", loaded_entry.name)
    inspect_json.key_string(output, ref_of(first), "path", loaded_entry.path_rel.as_str())
    inspect_json.key(output, ref_of(first), "imports")
    write_imports(output, ctx, imports, ref_of(view))
    inspect_json.key(output, ref_of(first), "declarations")
    inspect_declarations.write_module_declarations(output, ctx, entry, ref_of(view))
    output.push_byte(125)


function write_header(
    output: ref[string.String],
    root_name: str,
    root_path: str,
    platform: resolver.Platform,
    android_abi: str,
    external_names: vec.Vec[string.String],
) -> void:
    output.append("{\"schema\":")
    inspect_json.value_string(output, SCHEMA)
    output.append(",\"compiler\":{\"version\":")
    inspect_json.value_string(output, cli_help.VERSION)
    output.append(",\"commit\":")
    var commit = compiler_commit_text()
    defer: commit.release()
    inspect_json.value_string(output, commit.as_str())
    output.append(",\"target\":")
    if platform == resolver.Platform.android and android_abi.len > 0:
        var target = string.String.from_str("android-")
        defer: target.release()
        target.append(android_abi)
        inspect_json.value_string(output, target.as_str())
    else:
        inspect_json.value_string(output, target_label(platform))
    output.append("},\"root_module\":")
    inspect_json.value_string(output, root_name)
    output.append(",\"root\":{\"module\":")
    inspect_json.value_string(output, root_name)
    output.append(",\"path\":")
    inspect_json.value_string(output, root_path)
    output.append("},\"external_modules\":[")
    var index: ptr_uint = 0
    while index < external_names.len():
        if index > 0:
            output.push_byte(44)
        let external_item = external_names.get(index) else:
            break
        inspect_json.value_string(output, unsafe: read(external_item).as_str())
        index += 1
    output.append("],\"modules\":[")


function write_document_with_root(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    program: ref[loader.Program],
    platform: resolver.Platform,
    android_abi: str,
    root_override: str,
    path_override: str,
) -> void:
    var root_name = program.root_module_name()
    if root_override.len > 0:
        root_name = root_override
    var root_path = path_override
    if root_path.len == 0:
        var root_entry = find_root_entry(ctx, root_name)
        if root_entry != null:
            root_path = unsafe: read(root_entry).path_rel.as_str()
    var project_indices = sorted_project_indices(ctx)
    defer: project_indices.release()
    var external_names = vec.Vec[string.String].create()
    defer: release_owned_str_vec(ref_of(external_names))
    collect_external_names(ctx, project_indices, ref_of(external_names))
    write_header(output, root_name, root_path, platform, android_abi, external_names)
    var index: ptr_uint = 0
    while index < project_indices.len():
        if index > 0:
            output.push_byte(44)
        let pindex_ptr = project_indices.get(index) else:
            break
        let entry = ctx.modules.get(unsafe: read(pindex_ptr)) else:
            break
        write_module_json(output, ctx, entry)
        index += 1
    output.append("]}")


function write_document(
    output: ref[string.String],
    ctx: ref[inspect_ctx.Context],
    program: ref[loader.Program],
    platform: resolver.Platform,
    android_abi: str,
) -> void:
    write_document_with_root(output, ctx, program, platform, android_abi, "", "")


## Inspect an already-loaded module graph with explicit root metadata.  Used
## for library packages without an umbrella entry, where the loaded graph
## covers the full active package module set while the document root remains
## the selected primary module.
public function inspect_loaded_program_with_abi(
    program: ref[loader.Program],
    path_root: str,
    root_name: str,
    root_path: str,
    skip_module: str,
    platform: resolver.Platform,
    android_abi: str,
) -> Outcome:
    var compiler_roots = resolver.compiler_root_candidates()
    var ctx = inspect_ctx.create_context(string.String.from_str(path_root), compiler_roots)
    defer: inspect_ctx.release_context(ref_of(ctx))
    build_module_entries_skipping(ref_of(ctx), ref_of(program), skip_module)
    if program.diagnostic_error_count() > 0:
        copy_program_errors(ref_of(ctx), ref_of(program))
        return Outcome(
            ok = false,
            json = string.String.create(),
            diagnostics = inspect_ctx.take_diagnostics(ref_of(ctx)),
        )
    var output = string.String.create()
    write_document_with_root(
        ref_of(output), ref_of(ctx), ref_of(program), platform, android_abi,
        root_name, root_path,
    )
    if ctx.failed:
        output.release()
        return Outcome(
            ok = false,
            json = string.String.create(),
            diagnostics = inspect_ctx.take_diagnostics(ref_of(ctx)),
        )
    return Outcome(
        ok = true,
        json = output,
        diagnostics = inspect_ctx.take_diagnostics(ref_of(ctx)),
    )


## Inspect the program rooted at `entry_path` with the given module roots,
## platform, and optional Android ABI target label (ignored for other
## platforms).  Never executes or links user code.
public function inspect_path_with_abi(
    entry_path: str,
    roots: span[str],
    platform: resolver.Platform,
    android_abi: str,
) -> Outcome:
    var abs_entry = loader.absolute_path(entry_path)
    defer: abs_entry.release()
    var path_root = determine_path_root(abs_entry.as_str())
    var compiler_roots = resolver.compiler_root_candidates()
    var ctx = inspect_ctx.create_context(path_root, compiler_roots)
    defer: inspect_ctx.release_context(ref_of(ctx))
    analyzer.set_strict_attribute_validation(false)
    var program = loader.check_program(entry_path, roots, platform)
    analyzer.set_strict_attribute_validation(true)
    defer: program.release()
    build_module_entries(ref_of(ctx), ref_of(program))
    if program.diagnostic_error_count() > 0:
        copy_program_errors(ref_of(ctx), ref_of(program))
        return Outcome(
            ok = false,
            json = string.String.create(),
            diagnostics = inspect_ctx.take_diagnostics(ref_of(ctx)),
        )
    var output = string.String.create()
    write_document(ref_of(output), ref_of(ctx), ref_of(program), platform, android_abi)
    if ctx.failed:
        output.release()
        return Outcome(
            ok = false,
            json = string.String.create(),
            diagnostics = inspect_ctx.take_diagnostics(ref_of(ctx)),
        )
    return Outcome(
        ok = true,
        json = output,
        diagnostics = inspect_ctx.take_diagnostics(ref_of(ctx)),
    )
