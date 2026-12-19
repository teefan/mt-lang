## Workspace symbol index — scans all .mt files under the workspace roots,
## extracts every top-level declaration, and stores them for fast lookup.
## Replaces the per-query on-demand file scan in workspace_symbols.mt and
## also enables empty-query "list all symbols" requests.

import std.fmt
import std.fs as fs_mod
import std.mem.heap as heap
import std.path as path_ops
import std.str
import std.string as string_mod
import std.vec as vec
import std.log as log

import mtc.loader.package_manifest as package_manifest
import mtc.loader.path_resolver as resolver
import mtc.lsp.package_resolution as package_resolution
import mtc.parser.ast as ast
import mtc.parser.parser as parser
import mtc.parser.state as pstate

public struct Entry:
    name: string_mod.String
    kind: int
    path: string_mod.String
    line: ptr_uint
    column: ptr_uint

## One indexed file's imports, resolved to the files they name: the host scopes
## cross-file references to a declaration's import dependents
## (`reverse_import_dependents_for`), which needs this graph.
public struct FileImports:
    path: string_mod.String
    imports: vec.Vec[string_mod.String]

public struct Index:
    entries: vec.Vec[Entry]
    files: vec.Vec[FileImports]


## Scan all .mt files under `walk_roots` and build a fresh index.  `module_roots`
## is the (wider) set used to resolve each file's imports — the host's
## `index_workspace` walks the workspace root while imports still resolve
## through every module root.
public function build_index(
    walk_roots: ref[vec.Vec[string_mod.String]],
    module_roots: ref[vec.Vec[string_mod.String]],
) -> Index:
    return build_index_with_mode(walk_roots, module_roots, "")


public function build_index_with_mode(
    walk_roots: ref[vec.Vec[string_mod.String]],
    module_roots: ref[vec.Vec[string_mod.String]],
    dependency_mode: str,
) -> Index:
    var index = Index(entries = vec.Vec[Entry].create(), files = vec.Vec[FileImports].create())
    var package_cache = package_resolution.create_cache()
    defer: package_resolution.release_cache(ref_of(package_cache))

    var ri: ptr_uint = 0
    while ri < walk_roots.len():
        let root_ptr = walk_roots.get(ri) else:
            break
        unsafe:
            collect_directory(
                read(root_ptr).as_str(),
                ref_of(index),
                module_roots,
                dependency_mode,
                ref_of(package_cache),
            )
        ri += 1

    return index


## The indexed files that import `decl_path` — the host's cross-file reference
## candidate set.
public function dependents_of(index: ref[Index], decl_path: str) -> vec.Vec[string_mod.String]:
    var dependents = vec.Vec[string_mod.String].create()
    var fi: ptr_uint = 0
    while fi < index.files.len():
        let fp = index.files.get(fi) else:
            break
        let file = unsafe: read(fp)
        if file.path.as_str().equal(decl_path):
            fi += 1
            continue
        var ii: ptr_uint = 0
        var matched = false
        while ii < file.imports.len():
            let ip = file.imports.get(ii) else:
                break
            if unsafe: read(ip).as_str().equal(decl_path):
                matched = true
                break
            ii += 1
        if matched:
            dependents.push(string_mod.String.from_str(file.path.as_str()))
        fi += 1
    return dependents


## Query the index for symbols whose name contains `query` (case-insensitive
## substring).  Truncates at `max_results`.  An empty query returns all
## symbols in file order.
public function query_index(index: ref[Index], query: str, max_results: ptr_uint) -> vec.Vec[ptr_uint]:
    var results = vec.Vec[ptr_uint].create()
    let empty_query = query.len == 0

    var ei: ptr_uint = 0
    while ei < index.entries.len() and results.len() < max_results:
        let ep = index.entries.get(ei) else:
            break
        let entry = unsafe: read(ep)
        if empty_query or contains_case_insensitive(entry.name.as_str(), query):
            results.push(ei)
        ei += 1

    return results


## Read a single entry by index from the index.  Fatal on out-of-bounds.
public function read_entry(index: ref[Index], idx_val: ptr_uint) -> ptr[Entry]:
    let ep = index.entries.get(idx_val) else:
        fatal(c"workspace_index.read_entry index out of bounds")
    return ep


public function release_index(index: ref[Index]) -> void:
    var ei: ptr_uint = 0
    while ei < index.entries.len():
        let ep = index.entries.get(ei) else:
            break
        unsafe:
            read(ep).name.release()
            read(ep).path.release()
        ei += 1
    index.entries.release()
    var fi: ptr_uint = 0
    while fi < index.files.len():
        let fp = index.files.get(fi) else:
            break
        unsafe:
            var file = read(fp)
            file.path.release()
            release_file_imports(ref_of(file.imports))
        fi += 1
    index.files.release()


function release_file_imports(imports: ref[vec.Vec[string_mod.String]]) -> void:
    var i: ptr_uint = 0
    while i < imports.len():
        let entry = imports.get(i) else:
            break
        unsafe:
            read(entry).release()
        i += 1
    imports.release()


function collect_directory(
    dir: str,
    index: ref[Index],
    roots: ref[vec.Vec[string_mod.String]],
    dependency_mode: str,
    package_cache: ref[package_resolution.PackageRootsCache],
) -> void:
    match fs_mod.list_entries(dir):
        Result.failure as failure_payload:
            var err = failure_payload.error
            err.release()
            return
        Result.success as payload:
            var entries = payload.value
            defer: entries.release()

            var i: ptr_uint = 0
            while i < entries.len():
                match entries.get(i):
                    Option.none:
                        break
                    Option.some as entry_payload:
                        let name = entry_payload.value
                        if not skip_entry(name):
                            var child = path_ops.join(dir, name)
                            if fs_mod.is_directory(child.as_str()):
                                collect_directory(
                                    child.as_str(),
                                    index,
                                    roots,
                                    dependency_mode,
                                    package_cache,
                                )
                                child.release()
                            else if name.ends_with(".mt"):
                                collect_file_symbols_cached(
                                    child.as_str(),
                                    index,
                                    roots,
                                    dependency_mode,
                                    package_cache,
                                )
                                child.release()
                            else:
                                child.release()
                i += 1


## Drop every entry (symbols and import record) belonging to `path`, so an
## edited file can be re-indexed in place instead of re-walking the whole tree.
public function remove_file(index: ref[Index], path: str) -> void:
    var kept = vec.Vec[Entry].create()
    var ei: ptr_uint = 0
    while ei < index.entries.len():
        let ep = index.entries.get(ei) else:
            break
        ei += 1
        var entry = unsafe: read(ep)
        if entry.path.as_str().equal(path):
            entry.name.release()
            entry.path.release()
            continue
        kept.push(entry)
    index.entries.release()
    index.entries = kept

    var kept_files = vec.Vec[FileImports].create()
    var fi: ptr_uint = 0
    while fi < index.files.len():
        let fp = index.files.get(fi) else:
            break
        fi += 1
        var file = unsafe: read(fp)
        if file.path.as_str().equal(path):
            file.path.release()
            release_file_imports(ref_of(file.imports))
            continue
        kept_files.push(file)
    index.files.release()
    index.files = kept_files


function collect_file_symbols_cached(
    path: str,
    index: ref[Index],
    roots: ref[vec.Vec[string_mod.String]],
    dependency_mode: str,
    package_cache: ref[package_resolution.PackageRootsCache],
) -> void:
    collect_file_symbols_with_source_cached(
        path,
        index,
        roots,
        dependency_mode,
        package_cache,
        "",
    )


## Index one file, optionally from an in-memory buffer (`source_override`) rather
## than disk — an editor's unsaved text is what its symbols and imports are.
public function collect_file_symbols_with_source(
    path: str,
    index: ref[Index],
    roots: ref[vec.Vec[string_mod.String]],
    source_override: str,
) -> void:
    var package_cache = package_resolution.create_cache()
    defer: package_resolution.release_cache(ref_of(package_cache))
    collect_file_symbols_with_source_cached(
        path,
        index,
        roots,
        "",
        ref_of(package_cache),
        source_override,
    )


public function collect_file_symbols_with_source_with_mode(
    path: str,
    index: ref[Index],
    roots: ref[vec.Vec[string_mod.String]],
    dependency_mode: str,
    source_override: str,
) -> void:
    var package_cache = package_resolution.create_cache()
    defer: package_resolution.release_cache(ref_of(package_cache))
    collect_file_symbols_with_source_cached(
        path,
        index,
        roots,
        dependency_mode,
        ref_of(package_cache),
        source_override,
    )


function collect_file_symbols_with_source_cached(
    path: str,
    index: ref[Index],
    roots: ref[vec.Vec[string_mod.String]],
    dependency_mode: str,
    package_cache: ref[package_resolution.PackageRootsCache],
    source_override: str,
) -> void:
    match fs_mod.canonicalize(path):
        Result.success as canonical:
            var source = if source_override.len > 0: string_mod.String.from_str(source_override) else: read_file(canonical.value.as_str())
            defer: source.release()
            var parse_diags = vec.Vec[pstate.ParseDiagnostic].create()
            # The parse diagnostics' buffer is allocated inside the parse region,
            # so `region.release_all()` frees it and the Vec must NOT be
            # released.  Doing so double-frees: `heap.end_region` has already
            # unlinked the region, so `heap.release_bytes`'s live-region guard no
            # longer recognises the pointer and hands a region-owned block to
            # `free()`.  Only a file that actually produced a diagnostic has a
            # non-null buffer, which is why this aborted on parse-error files
            # alone.  Same handoff as `workspace.mt`'s parse cache.
            # The collected entries own their strings, so their allocations must
            # not land in the parse region; parse in the region, then collect
            # with the region inactive.  The region owns the AST and the parse
            # diagnostics until both are no longer needed.
            var region = heap.create_region()
            let previous = heap.begin_region(ptr_of(region))
            let ast_file = parser.parse_source(source.as_str(), ref_of(parse_diags))
            heap.end_region(previous)
            collect_file_symbols_from_ast_cached(
                canonical.value.as_str(),
                index,
                roots,
                dependency_mode,
                package_cache,
                ast_file,
            )
            region.release_all()
            canonical.value.release()
        Result.failure as failure_payload:
            var err = failure_payload.error
            err.release()


## Index one already-parsed file — the dirty re-index path hands in the loader's
## cached raw tree, so an edited file is not parsed a second time.
public function collect_file_symbols_from_ast(
    canonical_path: str,
    index: ref[Index],
    roots: ref[vec.Vec[string_mod.String]],
    ast_file: ast.SourceFile,
) -> void:
    var package_cache = package_resolution.create_cache()
    defer: package_resolution.release_cache(ref_of(package_cache))
    collect_file_symbols_from_ast_cached(
        canonical_path,
        index,
        roots,
        "",
        ref_of(package_cache),
        ast_file,
    )


public function collect_file_symbols_from_ast_with_mode(
    canonical_path: str,
    index: ref[Index],
    roots: ref[vec.Vec[string_mod.String]],
    dependency_mode: str,
    ast_file: ast.SourceFile,
) -> void:
    var package_cache = package_resolution.create_cache()
    defer: package_resolution.release_cache(ref_of(package_cache))
    collect_file_symbols_from_ast_cached(
        canonical_path,
        index,
        roots,
        dependency_mode,
        ref_of(package_cache),
        ast_file,
    )


function collect_file_symbols_from_ast_cached(
    canonical_path: str,
    index: ref[Index],
    roots: ref[vec.Vec[string_mod.String]],
    dependency_mode: str,
    package_cache: ref[package_resolution.PackageRootsCache],
    ast_file: ast.SourceFile,
) -> void:
    # A file inside a nested package must resolve its own modules and declared
    # package dependencies by bare name even when the workspace root is a
    # monorepo root.
    var extra_roots = vec.Vec[string_mod.String].create()
    defer:
        var extra_index: ptr_uint = 0
        while extra_index < extra_roots.len():
            let extra_ptr = extra_roots.get(extra_index) else:
                break
            unsafe: read(extra_ptr).release()
            extra_index += 1
        extra_roots.release()
    match package_manifest.package_source_root_for_path(canonical_path):
        Option.some as source_root:
            extra_roots.push(source_root.value)
        Option.none:
            pass
    match package_resolution.entry_for_path(
        package_cache,
        canonical_path,
        dependency_mode,
    ):
        Option.some as entry_holder:
            let entry = unsafe: read(entry_holder.value)
            var dep_index: ptr_uint = 0
            while dep_index < entry.roots.len():
                let dep_root = entry.roots.get(dep_index) else:
                    break
                dep_index += 1
                extra_roots.push(
                    string_mod.String.from_str(unsafe: read(dep_root).as_str())
                )
        Option.none:
            pass
    var extra_views = vec.Vec[str].create()
    defer: extra_views.release()
    var view_index: ptr_uint = 0
    while view_index < extra_roots.len():
        let extra_root = extra_roots.get(view_index) else:
            break
        view_index += 1
        extra_views.push(unsafe: read(extra_root).as_str())
    index.files.push(FileImports(
        path = string_mod.String.from_str(canonical_path),
        imports = collect_resolved_imports(ast_file, roots, extra_views.as_span()),
    ))

    var di: ptr_uint = 0
    while di < ast_file.declarations.len:
        var decl: ast.Decl
        unsafe:
            decl = read(ast_file.declarations.data + di)
        let sym_kind = decl_symbol_kind(decl)
        if sym_kind >= 0:
            let info = decl_name_and_line(decl)
            if info.name.len > 0:
                index.entries.push(Entry(
                    name = string_mod.String.from_str(info.name),
                    kind = sym_kind,
                    path = string_mod.String.from_str(canonical_path),
                    line = info.line,
                    column = info.column,
                ))
        match decl:
            ast.Decl.decl_extending_block as ext:
                var mi: ptr_uint = 0
                while mi < ext.methods.len:
                    var mfn: ast.Method
                    unsafe:
                        mfn = read(ext.methods.data + mi)
                    if mfn.name.len > 0:
                        index.entries.push(Entry(
                            name = string_mod.String.from_str(mfn.name),
                            kind = 12,
                            path = string_mod.String.from_str(canonical_path),
                            line = mfn.line,
                            column = mfn.column,
                        ))
                    mi += 1
            _:
                pass
        di += 1


## Resolve each import of `ast_file` to the file it names, so the reference
## walk can find a declaration's dependents without re-parsing every file.
## `extra_roots` holds the file's enclosing package source root and dependency
## package source roots.
function collect_resolved_imports(
    ast_file: ast.SourceFile,
    roots: ref[vec.Vec[string_mod.String]],
    extra_roots: span[str],
) -> vec.Vec[string_mod.String]:
    var resolved_paths = vec.Vec[string_mod.String].create()
    var root_views = vec.Vec[str].create()
    defer: root_views.release()
    var ri: ptr_uint = 0
    while ri < roots.len():
        let root_ptr = roots.get(ri) else:
            break
        root_views.push(unsafe: read(root_ptr).as_str())
        ri += 1
    var ei: ptr_uint = 0
    while ei < extra_roots.len:
        let extra_root = unsafe: read(extra_roots.data + ei)
        if extra_root.len > 0:
            root_views.push(extra_root)
        ei += 1
    let roots_span = root_views.as_span()
    var i: ptr_uint = 0
    while i < ast_file.imports.len:
        var import_module = string_mod.String.create()
        unsafe:
            match read(ast_file.imports.data + i):
                ast.Decl.decl_import as im:
                    append_dotted_parts(ref_of(import_module), im.path)
                _:
                    pass
        if import_module.len() > 0:
            match resolver.resolve_module_path(import_module.as_str(), roots_span, resolver.Platform.linux):
                Result.success as resolved_ok:
                    resolved_paths.push(resolved_ok.value)
                Result.failure as failure_payload:
                    var err = failure_payload.error
                    err.release()
        import_module.release()
        i += 1
    return resolved_paths


## Append a qualified name as its dotted module path (`std.vec`).
function append_dotted_parts(target: ref[string_mod.String], name: ast.QualifiedName) -> void:
    var i: ptr_uint = 0
    while i < name.parts.len:
        if i > 0:
            target.append(".")
        unsafe:
            target.append(read(name.parts.data + i))
        i += 1


function read_file(path: str) -> string_mod.String:
    match fs_mod.read_text(path):
        Result.success as payload:
            return payload.value
        Result.failure as failure_payload:
            var err = failure_payload.error
            err.release()
            return string_mod.String.create()


function decl_symbol_kind(d: ast.Decl) -> int:
    match d:
        ast.Decl.decl_function:
            return 12
        ast.Decl.decl_struct:
            return 23
        ast.Decl.decl_union:
            return 23
        ast.Decl.decl_enum:
            return 10
        ast.Decl.decl_flags:
            return 10
        ast.Decl.decl_variant:
            return 23
        ast.Decl.decl_interface:
            return 11
        ast.Decl.decl_type_alias:
            return 5
        ast.Decl.decl_opaque:
            return 23
        ast.Decl.decl_const:
            return 14
        ast.Decl.decl_var:
            return 13
        _:
            return -1


struct DeclInfo:
    name: str
    line: ptr_uint
    column: ptr_uint


function decl_name_and_line(d: ast.Decl) -> DeclInfo:
    match d:
        ast.Decl.decl_function as fun:
            return DeclInfo(name = fun.name, line = fun.line, column = fun.column)
        ast.Decl.decl_struct as s:
            return DeclInfo(name = s.name, line = s.line, column = s.column)
        ast.Decl.decl_union as u:
            return DeclInfo(name = u.name, line = u.line, column = u.column)
        ast.Decl.decl_enum as e:
            return DeclInfo(name = e.name, line = e.line, column = e.column)
        ast.Decl.decl_flags as fl:
            return DeclInfo(name = fl.name, line = fl.line, column = fl.column)
        ast.Decl.decl_variant as vr:
            return DeclInfo(name = vr.name, line = vr.line, column = vr.column)
        ast.Decl.decl_interface as ifc:
            return DeclInfo(name = ifc.name, line = ifc.line, column = ifc.column)
        ast.Decl.decl_type_alias as ta:
            return DeclInfo(name = ta.name, line = ta.line, column = ta.column)
        ast.Decl.decl_opaque as op:
            return DeclInfo(name = op.name, line = op.line, column = op.column)
        ast.Decl.decl_const as c:
            return DeclInfo(name = c.name, line = c.line, column = c.column)
        ast.Decl.decl_var as v:
            return DeclInfo(name = v.name, line = v.line, column = v.column)
        _:
            return DeclInfo(name = "", line = 0, column = 0)


function skip_entry(name: str) -> bool:
    return name.starts_with(".") or name.equal("build") or name.equal("tmp") or
        name.equal("third_party") or name.equal("node_modules") or name.equal("coverage") or
        name.equal("target")


function contains_case_insensitive(text: str, needle: str) -> bool:
    if needle.len == 0:
        return true
    if needle.len > text.len:
        return false
    let limit = text.len - needle.len
    var n: ptr_uint = 0
    while n <= limit:
        var matched = true
        var mi: ptr_uint = 0
        while mi < needle.len:
            if ascii_fold(text.byte_at(n + mi)) != ascii_fold(needle.byte_at(mi)):
                matched = false
                break
            mi += 1
        if matched:
            return true
        n += 1
    return false


function ascii_fold(value: ubyte) -> ubyte:
    if value >= 'A' and value <= 'Z':
        return value + ('a' - 'A')
    return value
