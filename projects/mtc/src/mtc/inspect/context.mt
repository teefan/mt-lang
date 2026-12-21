## Shared inspection state: loaded modules, diagnostics, and import helpers.

import std.path as path_ops
import std.str as str
import std.string as string
import std.vec as vec

import mtc.loader.module_loader as loader
import mtc.parser.ast as ast

public struct Diagnostic:
    path: string.String
    line: ptr_uint
    column: ptr_uint
    code: string.String
    message: string.String


extending Diagnostic:
    public editable function release() -> void:
        this.path.release()
        this.code.release()
        this.message.release()

## One loaded module annotated with its stable output path and whether it came
## from the compiler-provided standard library/prelude.
public struct ModuleEntry:
    name: str
    loaded: ptr[loader.LoadedModule]
    path_rel: string.String
    is_external: bool

public struct Context:
    modules: vec.Vec[ModuleEntry]
    path_root: string.String
    diagnostics: vec.Vec[Diagnostic]
    failed: bool
    compiler_roots: vec.Vec[string.String]


public function create_context(
    path_root: string.String,
    compiler_roots: vec.Vec[string.String],
) -> Context:
    return Context(
        modules = vec.Vec[ModuleEntry].create(),
        path_root = path_root,
        diagnostics = vec.Vec[Diagnostic].create(),
        failed = false,
        compiler_roots = compiler_roots,
    )


public function release_context(ctx: ref[Context]) -> void:
    var index: ptr_uint = 0
    while index < ctx.modules.len():
        let item = ctx.modules.get(index) else:
            break
        unsafe:
            read(item).path_rel.release()
        index += 1
    ctx.modules.release()
    index = 0
    while index < ctx.diagnostics.len():
        let item = ctx.diagnostics.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    ctx.diagnostics.release()
    ctx.path_root.release()
    index = 0
    while index < ctx.compiler_roots.len():
        let item = ctx.compiler_roots.get(index) else:
            break
        unsafe:
            read(item).release()
        index += 1
    ctx.compiler_roots.release()


## Move diagnostics into an owned vector, leaving `ctx` empty so its normal
## release path does not double-free them.
public function take_diagnostics(ctx: ref[Context]) -> vec.Vec[Diagnostic]:
    let owned = ctx.diagnostics
    ctx.diagnostics = vec.Vec[Diagnostic].create()
    return owned


## Add one diagnostic.  Does not mutate `ctx.failed`; callers decide whether the
## diagnostic is fatal.
public function report(
    ctx: ref[Context],
    path: str,
    line: ptr_uint,
    column: ptr_uint,
    code: str,
    message: str,
) -> void:
    ctx.diagnostics.push(Diagnostic(
        path = string.String.from_str(path),
        line = line,
        column = column,
        code = string.String.from_str(code),
        message = string.String.from_str(message),
    ))


## Add a fatal inspection diagnostic.
public function fail(
    ctx: ref[Context],
    path: str,
    line: ptr_uint,
    column: ptr_uint,
    code: str,
    message: str,
) -> void:
    report(ctx, path, line, column, code, message)
    ctx.failed = true


## Look up a loaded module by its dotted module name.
public function find_module(ctx: ref[Context], name: str) -> ptr[ModuleEntry]?:
    var index: ptr_uint = 0
    while index < ctx.modules.len():
        let item = ctx.modules.get(index) else:
            break
        if unsafe: read(item).name.equal(name):
            return item
        index += 1
    return null


public function module_is_external(ctx: ref[Context], name: str) -> bool:
    let entry = find_module(ctx, name) else:
        return false
    return unsafe: read(entry).is_external


## The local alias an import binds (`import a.b` binds `b`, or the explicit
## `as` name).
public function import_alias(imp: ast.Decl) -> str:
    match imp:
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


## Resolve an import alias in `file` to its dotted target module name.
public function import_target(file: ast.SourceFile, alias: str) -> Option[string.String]:
    var index: ptr_uint = 0
    while index < file.imports.len:
        var decl: ast.Decl
        unsafe:
            decl = read(file.imports.data + index)
        match decl:
            ast.Decl.decl_import as imported:
                if import_alias(decl).equal(alias):
                    return Option[string.String].some(value = merge_qname(imported.path))
            _:
                pass
        index += 1
    return Option[string.String].none()


## Join a qualified name's parts with `.`.
public function merge_qname(name: ast.QualifiedName) -> string.String:
    return merge_parts(name.parts)


## Join arbitrary name parts with `.`.
public function merge_parts(parts: span[str]) -> string.String:
    var result = string.String.create()
    var index: ptr_uint = 0
    while index < parts.len:
        if index > 0:
            result.push_byte(46)
        result.append(unsafe: read(parts.data + index))
        index += 1
    return result


## Module path relative to `root` with POSIX separators; falls back to the
## passed path when the root cannot apply.
public function relative_path_text(module_path: str, root: str) -> string.String:
    match path_ops.relative_path(module_path, root):
        Option.some as relative:
            return relative.value
        Option.none:
            return string.String.from_str(module_path)


## True when `path` is inside `directory` (both normalized absolute paths).
public function path_under_directory(path: str, directory: str) -> bool:
    match path_ops.relative_path(path, directory):
        Option.some as relative:
            let text = relative.value.as_str()
            var owned = relative.value
            defer: owned.release()
            if text.len == 0:
                return true
            if text.equal("..") or text.starts_with("../"):
                return false
            return true
        Option.none:
            return false
