## Include scanning and emission — `fatal`/`offsetof` usage scans, raw-module
## `#include` collection, and the C runtime header helpers.  Extracted from
## lowering/lowering.mt.

import std.vec as vec
import std.map as map_mod
import std.fs as fs
import std.path as path_ops
import std.string as string
import std.str

import mtc.ir as ir
import mtc.parser.ast as ast
import mtc.semantic.analyzer as analyzer
import mtc.loader.interface as interface_mod
import mtc.loader.path_resolver as resolver
import mtc.loader.module_loader as loader

import mtc.lowering.lowering as lowering
import mtc.strings

## Which built-in the include scan looks for (host scans.rb).
const SCAN_OFFSETOF: int = 1


## True when an expression is an `offsetof` expression.  Generated `mt_fatal`
## helpers now determine their own `<stdio.h>`/`<stdlib.h>` needs in the C
## backend, so scanning for `fatal` calls here only pulled hosted headers into
## every program (including via the seeded prelude modules).
function expr_matches_scan(ep: ptr[ast.Expr], mode: int) -> bool:
    unsafe:
        match read(ep):
            ast.Expr.expr_offsetof:
                if mode == SCAN_OFFSETOF:
                    return true
            _:
                pass
    return false


function expr_args_use_scan(args: span[ast.Argument], mode: int) -> bool:
    var i: ptr_uint = 0
    while i < args.len:
        let a = unsafe: read(args.data + i)
        if expr_uses_scan(a.arg_value, mode):
            return true
        i += 1
    return false


function match_arms_use_scan(arms: span[ast.MatchArm], mode: int) -> bool:
    var i: ptr_uint = 0
    while i < arms.len:
        let a = unsafe: read(arms.data + i)
        if expr_uses_scan(a.pattern, mode):
            return true
        if stmt_uses_scan(a.body, mode):
            return true
        i += 1
    return false


function match_expr_arms_use_scan(arms: span[ast.MatchExprArm], mode: int) -> bool:
    var i: ptr_uint = 0
    while i < arms.len:
        let a = unsafe: read(arms.data + i)
        if expr_uses_scan(a.pattern, mode):
            return true
        if expr_uses_scan(a.value, mode):
            return true
        i += 1
    return false


function if_branches_use_scan(branches: span[ast.IfBranch], mode: int) -> bool:
    var i: ptr_uint = 0
    while i < branches.len:
        let b = unsafe: read(branches.data + i)
        if expr_uses_scan(b.condition, mode):
            return true
        if stmt_uses_scan(b.body, mode):
            return true
        i += 1
    return false


function expr_list_uses_scan(items: span[ast.Expr], mode: int) -> bool:
    var i: ptr_uint = 0
    while i < items.len:
        if expr_uses_scan(unsafe: items.data + i, mode):
            return true
        i += 1
    return false


## Walk an expression tree for `fatal`/`offsetof` (host
## `expression_uses_pattern?`).
function expr_uses_scan(ep: ptr[ast.Expr]?, mode: int) -> bool:
    if ep == null:
        return false
    let p = ep
    if expr_matches_scan(p, mode):
        return true
    unsafe:
        match read(p):
            ast.Expr.expr_await as x:
                return expr_uses_scan(x.expression, mode)
            ast.Expr.expr_call as x:
                return expr_uses_scan(x.callee, mode) or expr_args_use_scan(x.args, mode)
            ast.Expr.expr_binary_op as x:
                return expr_uses_scan(x.left, mode) or expr_uses_scan(x.right, mode)
            ast.Expr.expr_range as x:
                return expr_uses_scan(x.start_expr, mode) or expr_uses_scan(x.end_expr, mode)
            ast.Expr.expr_if as x:
                return expr_uses_scan(
                    x.condition,
                    mode,
                ) or expr_uses_scan(x.then_expr, mode) or expr_uses_scan(x.else_expr, mode)
            ast.Expr.expr_match as x:
                return expr_uses_scan(x.scrutinee, mode) or match_expr_arms_use_scan(x.arms, mode)
            ast.Expr.expr_unsafe as x:
                return expr_uses_scan(x.expression, mode)
            ast.Expr.expr_prefix_cast as x:
                return expr_uses_scan(x.expression, mode)
            ast.Expr.expr_unary_op as x:
                return expr_uses_scan(x.operand, mode)
            ast.Expr.expr_member_access as x:
                return expr_uses_scan(x.receiver, mode)
            ast.Expr.expr_index_access as x:
                return expr_uses_scan(x.receiver, mode) or expr_uses_scan(x.index, mode)
            ast.Expr.expr_specialization as x:
                return expr_uses_scan(x.callee, mode)
            _:
                pass
    return false


## Walk a statement tree for `fatal`/`offsetof` (host
## `statement_uses_expression_pattern?`; unhandled kinds are false there too).
function stmt_uses_scan(sp: ptr[ast.Stmt]?, mode: int) -> bool:
    if sp == null:
        return false
    let p = sp
    unsafe:
        match read(p):
            ast.Stmt.stmt_local as x:
                return expr_uses_scan(x.value, mode)
            ast.Stmt.stmt_assignment as x:
                return expr_uses_scan(x.target, mode) or expr_uses_scan(x.value, mode)
            ast.Stmt.stmt_if as x:
                return if_branches_use_scan(x.branches, mode) or stmt_uses_scan(x.else_body, mode)
            ast.Stmt.stmt_match as x:
                return expr_uses_scan(x.scrutinee, mode) or match_arms_use_scan(x.arms, mode)
            ast.Stmt.stmt_static_assert as x:
                return expr_uses_scan(x.condition, mode) or expr_uses_scan(x.message, mode)
            ast.Stmt.stmt_for as x:
                return expr_list_uses_scan(x.iterables, mode) or stmt_uses_scan(x.body, mode)
            ast.Stmt.stmt_unsafe as x:
                return stmt_uses_scan(x.body, mode)
            ast.Stmt.stmt_while as x:
                return expr_uses_scan(x.condition, mode) or stmt_uses_scan(x.body, mode)
            ast.Stmt.stmt_ret as x:
                return expr_uses_scan(x.value, mode)
            ast.Stmt.stmt_expression as x:
                return expr_uses_scan(x.expression, mode)
            ast.Stmt.stmt_defer as x:
                return stmt_uses_scan(x.body, mode) or expr_uses_scan(x.expression, mode)
            ast.Stmt.stmt_block as x:
                var bi: ptr_uint = 0
                while bi < x.statements.len:
                    if stmt_uses_scan(unsafe: x.statements.data + bi, mode):
                        return true
                    bi += 1
            _:
                pass
    return false


## True when any non-raw module's functions or extending methods use the
## scanned construct (host `program_uses_fatal?` / `program_uses_offsetof?`).
function program_uses_scan(program: loader.Program, mode: int) -> bool:
    var ai: ptr_uint = 0
    while ai < program.analyses.len():
        let a_ptr = program.analyses.get(ai) else:
            break
        let analysis = unsafe: read(a_ptr)
        if not lowering.is_raw_module(analysis.module_kind):
            var di: ptr_uint = 0
            while di < analysis.source_file.declarations.len:
                var decl: ast.Decl
                unsafe:
                    decl = read(analysis.source_file.declarations.data + di)
                match decl:
                    ast.Decl.decl_function as f:
                        if stmt_uses_scan(f.body, mode):
                            return true
                    ast.Decl.decl_extending_block as e:
                        var mi: ptr_uint = 0
                        while mi < e.methods.len:
                            let m = unsafe: read(e.methods.data + mi)
                            if stmt_uses_scan(m.body, mode):
                                return true
                            mi += 1
                    _:
                        pass
                di += 1
        ai += 1
    return false


## Collect the full include set: the base C runtime headers plus every `include`
## directive from raw (`external`) module analyses (e.g. `std.c.fs` →
## `fs_support.h`).  Mirrors Ruby's `collect_includes` so external ABI struct
## types declared in those headers are in scope.  Deduplicated, base headers first.
public function collect_includes(program: loader.Program) -> span[ir.Include]:
    var includes = vec.Vec[ir.Include].create()
    var seen = map_mod.Map[str, bool].create()
    includes.push(ir.Include(header = "<stdbool.h>"))
    includes.push(ir.Include(header = "<stdint.h>"))
    # <stddef.h> is a C freestanding header (GCC/Clang provide it even with
    # -ffreestanding -nostdlib) and supplies size_t, ptrdiff_t, NULL, and
    # offsetof used by generated helpers.
    includes.push(ir.Include(header = "<stddef.h>"))
    seen.set("<stdbool.h>", true)
    seen.set("<stdint.h>", true)
    seen.set("<stddef.h>", true)

    # External-binding headers follow the host's analysis-cache insertion
    # order: its loader checks each module's imports on demand (in declaration
    # order) and inserts a module's analysis only after its imports are cached
    # — a DFS post-order from the root.  Raw modules are leaves, so their
    # directives are appended when they are popped.  `program.analyses` is the
    # canonical dependency-first order and cannot supply this.
    var by_name = map_mod.Map[str, analyzer.Analysis].create()
    var ai: ptr_uint = 0
    while ai < program.analyses.len():
        let a_ptr = program.analyses.get(ai) else:
            break
        let a = unsafe: read(a_ptr)
        if not by_name.contains(a.module_name):
            by_name.set(a.module_name, a)
        ai += 1

    var include_visited = map_mod.Map[str, bool].create()
    if program.analyses.len() > 0:
        let a_ptr = program.analyses.get(program.root_index) else:
            fatal(c"collect_includes: root analysis missing")
        let root_name = unsafe: read(a_ptr).module_name
        if program.cycle_module_names.len() > 0:
            # The host checks cycle members (and their acyclic dependencies)
            # before the root's remaining closure, so their raw-module
            # directives are inserted first.  Reproduce that insertion order:
            # each cycle member's dependency closure (cycle edges skipped, as
            # the host's forward bindings do), then the root's closure.
            var cycle_set = map_mod.Map[str, bool].create()
            var ci: ptr_uint = 0
            while ci < program.cycle_module_names.len():
                let name_ptr = program.cycle_module_names.get(ci) else:
                    break
                cycle_set.set(unsafe: read(name_ptr), true)
                ci += 1
            ci = 0
            while ci < program.cycle_module_names.len():
                let name_ptr = program.cycle_module_names.get(ci) else:
                    break
                emit_ordered_raw_includes(
                    ref_of(by_name),
                    ref_of(cycle_set),
                    ref_of(include_visited),
                    ref_of(includes),
                    ref_of(seen),
                    unsafe: read(name_ptr),
                )
                ci += 1
            emit_ordered_raw_includes(
                ref_of(by_name),
                ref_of(cycle_set),
                ref_of(include_visited),
                ref_of(includes),
                ref_of(seen),
                root_name,
            )
        else:
            emit_raw_module_includes(
                ref_of(by_name),
                ref_of(include_visited),
                ref_of(includes),
                ref_of(seen),
                root_name,
            )

    return includes.as_span()


## Append raw-binding include directives in the host's cache order: recurse
## into a module's imports in declaration order first, then emit the module's
## own directives when it is a raw module (DFS post-order).
function emit_raw_module_includes(
    by_name: ref[map_mod.Map[str, analyzer.Analysis]],
    visited: ref[map_mod.Map[str, bool]],
    includes: ref[vec.Vec[ir.Include]],
    seen: ref[map_mod.Map[str, bool]],
    name: str,
) -> void:
    if visited.contains(name):
        return
    visited.set(name, true)
    let ap = by_name.get(name) else:
        return
    let analysis = unsafe: read(ap)
    var i: ptr_uint = 0
    while i < analysis.source_file.imports.len:
        var import_decl: ast.Decl
        unsafe:
            import_decl = read(analysis.source_file.imports.data + i)
        match import_decl:
            ast.Decl.decl_import as imported:
                emit_raw_module_includes(by_name, visited, includes, seen, analyzer.qname_to_str(imported.path))
            _:
                pass
        i += 1
    emit_raw_directives(analysis, includes, seen)


## The cycle-aware variant of `emit_raw_module_includes`: cycle members are
## skipped on the recursive walk (the host's forward bindings), and each cycle
## member's own closure is walked separately before the root's.  `visited` is
## the analysis insertion order, not just a dedup set.
function emit_ordered_raw_includes(
    by_name: ref[map_mod.Map[str, analyzer.Analysis]],
    cycle_set: ref[map_mod.Map[str, bool]],
    visited: ref[map_mod.Map[str, bool]],
    includes: ref[vec.Vec[ir.Include]],
    seen: ref[map_mod.Map[str, bool]],
    name: str,
) -> void:
    if visited.contains(name):
        return
    visited.set(name, true)
    let ap = by_name.get(name) else:
        return
    let analysis = unsafe: read(ap)
    var i: ptr_uint = 0
    while i < analysis.source_file.imports.len:
        var import_decl: ast.Decl
        unsafe:
            import_decl = read(analysis.source_file.imports.data + i)
        match import_decl:
            ast.Decl.decl_import as imported:
                let dep = analyzer.qname_to_str(imported.path)
                if not cycle_set.contains(dep):
                    emit_ordered_raw_includes(by_name, cycle_set, visited, includes, seen, dep)
            _:
                pass
        i += 1
    emit_raw_directives(analysis, includes, seen)


function emit_raw_directives(
    analysis: analyzer.Analysis,
    includes: ref[vec.Vec[ir.Include]],
    seen: ref[map_mod.Map[str, bool]],
) -> void:
    if lowering.is_raw_module(analysis.module_kind):
        var di: ptr_uint = 0
        while di < analysis.directives.len:
            var directive: ast.Decl
            unsafe:
                directive = read(analysis.directives.data + di)
            match directive:
                ast.Decl.decl_include as inc:
                    let header = normalized_include_header(inc.value)
                    if not seen.contains(header):
                        seen.set(header, true)
                        includes.push(ir.Include(header = header))
                _:
                    pass
            di += 1


## In-place ascending insertion sort of a `str` vector by byte order.
function sort_str_vec(items: ref[vec.Vec[str]]) -> void:
    var i: ptr_uint = 1
    while i < items.len():
        var j = i
        while j > 0:
            let a_ptr = items.get(j - 1) else:
                break
            let b_ptr = items.get(j) else:
                break
            var a: str
            var b: str
            unsafe:
                a = read(a_ptr)
                b = read(b_ptr)
            if str_less_than(a, b):
                break
            items.swap(j - 1, j)
            j -= 1
        i += 1


## True when `left` sorts strictly before `right` in byte order.
public function str_less_than(left: str, right: str) -> bool:
    var index: ptr_uint = 0
    let shared = if left.len < right.len: left.len else: right.len
    while index < shared:
        let lb = left.byte_at(index)
        let rb = right.byte_at(index)
        if lb < rb:
            return true
        if lb > rb:
            return false
        index += 1
    return left.len < right.len


## Wrap an include header: standard C runtime headers use `<angle>` brackets,
## everything else uses `"quotes"` (mirrors Ruby's normalized_include_header).
function normalized_include_header(header_name: str) -> str:
    if standard_c_runtime_header(header_name):
        return strings.join_three("<", header_name, ">")
    return strings.join_three("\"", header_name, "\"")


function standard_c_runtime_header(header_name: str) -> bool:
    return (
        header_name == "stdbool.h" or header_name == "stdint.h"
        or header_name == "stdlib.h" or header_name == "string.h"
        or header_name == "stddef.h" or header_name == "stdio.h"
        or header_name == "time.h"
    )


## Resolve one quoted header against a candidate include directory.
function header_in_dir(dir: str, header_name: str) -> Option[string.String]:
    var candidate = path_ops.join(dir, header_name)
    if fs.is_file(candidate.as_str()):
        return Option[string.String].some(value = candidate)
    candidate.release()
    return Option[string.String].none


function header_exists_in_system_dir(dir: str, header_name: str) -> bool:
    match header_in_dir(dir, header_name):
        Option.some as found:
            found.value.release()
            return true
        Option.none:
            return false


## True when an unresolved quoted header is provided by the platform's standard
## system/toolchain include directories rather than the project tree.
public function system_header_in_include_paths(
    header_name: str,
    platform: resolver.Platform,
) -> bool:
    match platform:
        resolver.Platform.linux:
            if header_exists_in_system_dir("/usr/local/include", header_name):
                return true
            if header_exists_in_system_dir("/usr/include", header_name):
                return true
            if header_exists_in_system_dir("/usr/include/x86_64-linux-gnu", header_name):
                return true
            if header_exists_in_system_dir("/usr/include/aarch64-linux-gnu", header_name):
                return true
        resolver.Platform.windows:
            if header_exists_in_system_dir("/usr/x86_64-w64-mingw32/include", header_name):
                return true
            if header_exists_in_system_dir("/usr/i686-w64-mingw32/include", header_name):
                return true
        resolver.Platform.wasm:
            if header_exists_in_system_dir("/usr/share/wasi-sysroot/include", header_name):
                return true
            if header_exists_in_system_dir("/usr/lib/wasi-sysroot/include", header_name):
                return true
        resolver.Platform.android:
            pass
    return false


## Locate a quoted C header using the module source directories, module roots,
## compiler_flag include paths and binding include directories, mirroring the C
## compiler's search surface closely enough to fingerprint the file it will use.
public function find_header_path(
    header_name: str,
    program: loader.Program,
    roots: span[str],
    extra_include_dirs: span[str],
) -> Option[string.String]:
    var mi: ptr_uint = 0
    while mi < program.modules.len():
        let mp = program.modules.get(mi) else:
            break
        let loaded = unsafe: read(mp)
        let dir = path_ops.dirname(loaded.path.as_str())
        match header_in_dir(dir, header_name):
            Option.some as found:
                return Option[string.String].some(value = found.value)
            Option.none:
                pass
        mi += 1

    var ri: ptr_uint = 0
    while ri < roots.len:
        let root = unsafe: read(roots.data + ri)
        var std_c = path_ops.join(root, "std/c")
        match header_in_dir(std_c.as_str(), header_name):
            Option.some as found:
                std_c.release()
                return Option[string.String].some(value = found.value)
            Option.none:
                pass
        std_c.release()
        match header_in_dir(root, header_name):
            Option.some as found:
                return Option[string.String].some(value = found.value)
            Option.none:
                pass
        ri += 1

    var ai: ptr_uint = 0
    while ai < program.analyses.len():
        let ap = program.analyses.get(ai) else:
            break
        let analysis = unsafe: read(ap)
        var di: ptr_uint = 0
        while di < analysis.directives.len:
            var directive: ast.Decl
            unsafe:
                directive = read(analysis.directives.data + di)
            match directive:
                ast.Decl.decl_compiler_flag as cf:
                    if cf.value.starts_with("-I") and cf.value.len > 2:
                        let dir = cf.value.slice(2, cf.value.len - 2)
                        match header_in_dir(dir, header_name):
                            Option.some as found:
                                return Option[string.String].some(value = found.value)
                            Option.none:
                                pass
                        var root_i: ptr_uint = 0
                        while root_i < roots.len:
                            let root = unsafe: read(roots.data + root_i)
                            var joined = path_ops.join(root, dir)
                            match header_in_dir(joined.as_str(), header_name):
                                Option.some as found:
                                    joined.release()
                                    return Option[string.String].some(value = found.value)
                                Option.none:
                                    pass
                            joined.release()
                            root_i += 1
                _:
                    pass
            di += 1
        ai += 1

    var ei: ptr_uint = 0
    while ei < extra_include_dirs.len:
        let dir = unsafe: read(extra_include_dirs.data + ei)
        match header_in_dir(dir, header_name):
            Option.some as found:
                return Option[string.String].some(value = found.value)
            Option.none:
                pass
        var root_i: ptr_uint = 0
        while root_i < roots.len:
            let root = unsafe: read(roots.data + root_i)
            var joined = path_ops.join(root, dir)
            match header_in_dir(joined.as_str(), header_name):
                Option.some as found:
                    joined.release()
                    return Option[string.String].some(value = found.value)
                Option.none:
                    pass
            joined.release()
            root_i += 1
        ei += 1

    if fs.is_file(header_name):
        return Option[string.String].some(value = string.String.from_str(header_name))
    return Option[string.String].none


## Owned quoted header names declared by all raw modules in `program`.  Used
## by query build-input resolution; callers release every returned string.
public function collect_quoted_header_names(program: loader.Program) -> vec.Vec[string.String]:
    var result = vec.Vec[string.String].create()
    var seen = map_mod.Map[str, bool].create()
    var ai: ptr_uint = 0
    while ai < program.analyses.len():
        let a_ptr = program.analyses.get(ai) else:
            break
        let a = unsafe: read(a_ptr)
        if lowering.is_raw_module(a.module_kind):
            var di: ptr_uint = 0
            while di < a.directives.len:
                var directive: ast.Decl
                unsafe:
                    directive = read(a.directives.data + di)
                match directive:
                    ast.Decl.decl_include as inc:
                        if not standard_c_runtime_header(inc.value) and not seen.contains(inc.value):
                            seen.set(inc.value, true)
                            result.push(string.String.from_str(inc.value))
                    _:
                        pass
                di += 1
        ai += 1
    return result


public function path_is_under_root(root: str, path: str) -> bool:
    match path_ops.relative_path(path, root):
        Option.some as rel:
            var value = rel.value
            defer: value.release()
            let text = value.as_str()
            return text.len > 0 and not text.equal("..") and not text.starts_with("../")
        Option.none:
            return false


## True when `header_name` is a quoted include directive of a raw compiler
## standard-library module.  Such an unresolved header is an external
## toolchain/system header, not an untracked project build input.
public function quoted_header_from_std_module(
    program: loader.Program,
    header_name: str,
) -> bool:
    var roots = resolver.compiler_root_candidates()
    defer:
        var index: ptr_uint = 0
        while index < roots.len():
            let item = roots.get(index) else:
                break
            unsafe:
                read(item).release()
            index += 1
        roots.release()
    var ai: ptr_uint = 0
    while ai < program.analyses.len():
        let ap = program.analyses.get(ai) else:
            break
        let analysis = unsafe: read(ap)
        ai += 1
        if not lowering.is_raw_module(analysis.module_kind):
            continue
        var under_std = false
        var ri: ptr_uint = 0
        while ri < roots.len():
            let root_ptr = roots.get(ri) else:
                break
            let root = unsafe: read(root_ptr).as_str()
            ri += 1
            var std_dir = path_ops.join(root, "std")
            if path_is_under_root(std_dir.as_str(), analysis.source_path):
                under_std = true
            std_dir.release()
            if under_std:
                break
        if not under_std:
            continue
        var di: ptr_uint = 0
        while di < analysis.directives.len:
            var directive: ast.Decl
            unsafe:
                directive = read(analysis.directives.data + di)
            match directive:
                ast.Decl.decl_include as inc:
                    if inc.value.equal(header_name):
                        return true
                _:
                    pass
            di += 1
    return false


## Content fingerprint of every quoted local header included by the program.
## Cache keys include this text so editing a local `.h` invalidates compiled
## binaries and cached objects instead of reusing output built against old C
## declarations.
public function header_fingerprint(
    program: loader.Program,
    roots: span[str],
    extra_include_dirs: span[str],
) -> string.String:
    var result = string.String.create()
    let includes = collect_includes(program)
    var i: ptr_uint = 0
    while i < includes.len:
        let header = unsafe: read(includes.data + i).header
        if header.len >= 2 and header.byte_at(0) == 34 and header.byte_at(header.len - 1) == 34:
            let header_name = header.slice(1, header.len - 2)
            result.append("header:")
            result.append(header_name)
            result.push_byte('=')
            match find_header_path(header_name, program, roots, extra_include_dirs):
                Option.some as found:
                    match fs.read_text(found.value.as_str()):
                        Result.success as text_payload:
                            var text = text_payload.value
                            var digest = interface_mod.hash_text(text.as_str())
                            result.append(digest.as_str())
                            digest.release()
                            text.release()
                        Result.failure as read_failure:
                            var error = read_failure.error
                            error.release()
                            result.append("unreadable")
                    found.value.release()
                Option.none:
                    result.append("missing")
            result.push_byte('\n')
        i += 1
    return result
