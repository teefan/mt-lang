## Serialized per-module interfaces (`.mti`).
##
## An interface captures the facts another module needs to check and lower
## against this module without re-reading its implementation:
##   - imports and the formatted declaration surface (with ordinary function
##     bodies replaced by `pass`, while generic, `const` and compile-time type
##     function bodies are retained verbatim),
##   - function/method/constant/variable ABI signatures,
##   - computed aggregate sizes, alignments, and field offsets (marked unknown
##     when a type depends on an unresolved type parameter or opaque value),
##   - direct dependency names and their interface digests.
##
## The on-disk text format is deliberately line-oriented and inspectable:
##
##   MTI 1
##   module=foo
##   path=/abs/foo.mt
##   source=<content hash>
##   digest=<interface digest>
##   kind=ordinary|raw
##   dep=bar <digest>
##   layout=...
##   abi=...
##   --source--
##   <canonical interface declarations>
##
## `digest` hashes the ABI/layout metadata plus the canonical interface source
## (not the module path, original source hash, or dependency lines), so internal
## implementation edits keep the digest stable while public signature, layout,
## constant, and generic/comptime body edits change it.

import std.fmt as fmt
import std.map as map_mod
import std.mem.heap as heap
import std.str
import std.string as string
import std.vec as vec

import mtc.parser.ast as ast
import mtc.parser.parser as parser
import mtc.parser.state as pstate
import mtc.lexer.token as token_mod
import mtc.semantic.analyzer as analyzer
import mtc.semantic.types as types
import mtc.pretty_printer.ast_formatter as ast_formatter
import mtc.c_naming as naming
import mtc.strings

const INTERFACE_MAGIC: str = "MTI 1"
const INTERFACE_SOURCE_MARK: str = "--source--"

## One direct dependency recorded in an interface.
public struct InterfaceDependency:
    module_name: string.String
    digest: string.String
    source_hash: string.String


extending InterfaceDependency:
    public editable function release() -> void:
        this.module_name.release()
        this.digest.release()
        this.source_hash.release()

## The parsed form of one `.mti` file.  `metadata` retains every non-header
## `abi=`/`layout=`/`field=` line for diagnostics/tests.
public struct ParsedInterface:
    compiler_identity: string.String
    platform: string.String
    module_name: string.String
    path: string.String
    source_hash: string.String
    digest: string.String
    is_raw: bool
    dependencies: vec.Vec[InterfaceDependency]
    metadata: string.String
    source: string.String


public function release_parsed_interface(iface: ref[ParsedInterface]) -> void:
    iface.compiler_identity.release()
    iface.platform.release()
    iface.module_name.release()
    iface.path.release()
    iface.source_hash.release()
    iface.digest.release()
    var i: ptr_uint = 0
    while i < iface.dependencies.len():
        let p = iface.dependencies.get(i) else:
            break
        unsafe: read(p).release()
        i += 1
    iface.dependencies.release()
    iface.metadata.release()
    iface.source.release()


public function hash_text(text: str) -> string.String:
    var h: ulong = 14695981039346656037
    let prime: ulong = 1099511628211
    var i: ptr_uint = 0
    while i < text.len:
        h = (h ^ ulong<-text.byte_at(i)) * prime
        i += 1
    var buf = string.String.create()
    var shift: int = 60
    while shift >= 0:
        let nibble = ubyte<-((h >> ulong<-shift) & 15)
        if nibble < 10:
            buf.push_byte('0' + nibble)
        else:
            buf.push_byte('a' + (nibble - 10))
        shift -= 4
    return buf


function encode_header_value(text: str) -> string.String:
    var buf = string.String.create()
    var i: ptr_uint = 0
    while i < text.len:
        let b = text.byte_at(i)
        if b == 37:
            buf.append("%25")
        else if b == 10:
            buf.append("%0A")
        else if b == 13:
            buf.append("%0D")
        else:
            buf.push_byte(b)
        i += 1
    return buf


function decode_header_value(text: str) -> string.String:
    var buf = string.String.create()
    var i: ptr_uint = 0
    while i < text.len:
        if text.byte_at(i) == 37 and i + 2 < text.len:
            let a = hex_nibble(text.byte_at(i + 1))
            let b = hex_nibble(text.byte_at(i + 2))
            match a:
                Option.some as av:
                    match b:
                        Option.some as bv:
                            buf.push_byte(ubyte<-(int<-av.value * 16 + int<-bv.value))
                            i += 3
                            continue
                        Option.none:
                            pass
                Option.none:
                    pass
        buf.push_byte(text.byte_at(i))
        i += 1
    return buf


function hex_nibble(b: ubyte) -> Option[ubyte]:
    if b >= '0' and b <= '9':
        return Option[ubyte].some(value = b - '0')
    if b >= 'a' and b <= 'f':
        return Option[ubyte].some(value = b - 'a' + 10)
    if b >= 'A' and b <= 'F':
        return Option[ubyte].some(value = b - 'A' + 10)
    return Option[ubyte].none


function append_meta_line(meta: ref[string.String], kind: str, body: str) -> void:
    meta.append(kind)
    meta.push_byte('=')
    var i: ptr_uint = 0
    while i < body.len:
        let b = body.byte_at(i)
        if b == 10 or b == 13:
            meta.push_byte(' ')
        else:
            meta.push_byte(b)
        i += 1
    meta.push_byte('\n')


function type_text(t: types.Type) -> str:
    return naming.type_to_s_qualified(t)


function render_sig_params(params: span[analyzer.ParamEntry]) -> string.String:
    var buf = string.String.create()
    var i: ptr_uint = 0
    while i < params.len:
        let p = unsafe: read(params.data + i)
        if i > 0:
            buf.append(", ")
        buf.append(p.name)
        buf.append(": ")
        buf.append(type_text(p.ty))
        i += 1
    return buf

## -- AST declaration interface projection -----------------------------------

function stub_pass(line: ptr_uint, column: ptr_uint) -> ptr[ast.Stmt]:
    let node = heap.must_alloc[ast.Stmt](1)
    unsafe:
        read(node) = ast.Stmt.stmt_pass(line = line, column = column)
    return node


function has_attribute_named(attrs: span[ast.AttributeApplication], name: str) -> bool:
    var i: ptr_uint = 0
    while i < attrs.len:
        let a = unsafe: read(attrs.data + i)
        if a.name.parts.len == 1:
            let n = unsafe: read(a.name.parts.data + 0)
            if n == name:
                return true
        i += 1
    return false


function type_ref_is_type_meta(t: ptr[ast.TypeRef]?) -> bool:
    let tref = t else:
        return false
    unsafe:
        if read(tref).name.parts.len == 1:
            return read(read(tref).name.parts.data + 0) == "type"
    return false


## A function body is part of the interface when a consumer can instantiate or
## evaluate it: generic functions, `const function` (comptime), compile-time
## `-> type` functions, and bodies carrying attributes whose lowering may be
## inspected (inline/comptime markers).  Ordinary runtime bodies become `pass`.
function function_body_in_interface(fun: ast.Decl) -> bool:
    match fun:
        ast.Decl.decl_function as f:
            if f.type_params.len > 0 or f.is_const:
                return true
            if type_ref_is_type_meta(f.return_type):
                return true
            if has_attribute_named(f.attributes, "inline") or has_attribute_named(f.attributes, "comptime"):
                return true
            return false
        _:
            return false


function method_body_in_interface(m: ast.Method) -> bool:
    if m.type_params.len > 0 or m.is_const:
        return true
    if type_ref_is_type_meta(m.return_type):
        return true
    if has_attribute_named(m.attributes, "inline") or has_attribute_named(m.attributes, "comptime"):
        return true
    return false


function interface_stub_or_body(body: ptr[ast.Stmt]?, keep: bool, line: ptr_uint, column: ptr_uint) -> ptr[ast.Stmt]:
    if keep and body != null:
        return body
    return stub_pass(line, column)


function filter_decls(decls: span[ast.Decl]) -> span[ast.Decl]:
    var buf = vec.Vec[ast.Decl].create()
    var i: ptr_uint = 0
    while i < decls.len:
        var d: ast.Decl
        unsafe:
            d = read(decls.data + i)
        match d:
            ast.Decl.decl_function as f:
                let body = interface_stub_or_body(f.body, function_body_in_interface(d), f.line, f.column)
                buf.push(ast.Decl.decl_function(
                    name = f.name, type_params = f.type_params, method_params = f.method_params,
                    return_type = f.return_type, body = body, visibility = f.visibility,
                    is_async = f.is_async, is_const = f.is_const, attributes = f.attributes,
                    line = f.line, column = f.column,
                ))
            ast.Decl.decl_extending_block as ex:
                var methods = vec.Vec[ast.Method].create()
                # Methods in a generic receiver block (`extending Option[T]:`)
                # are monomorphized at call sites in other modules, so their
                # bodies are part of the interface even without their own type
                # parameters or `const`.
                let generic_receiver = unsafe: read(ex.type_name).arguments.len > 0
                var mi: ptr_uint = 0
                while mi < ex.methods.len:
                    var m: ast.Method
                    unsafe:
                        m = read(ex.methods.data + mi)
                    let keep = generic_receiver or method_body_in_interface(m)
                    let mbody = interface_stub_or_body(m.body, keep, m.line, m.column)
                    methods.push(ast.Method(
                        name = m.name, type_params = m.type_params, method_params = m.method_params,
                        return_type = m.return_type, body = mbody, method_kind = m.method_kind,
                        visibility = m.visibility, is_async = m.is_async, is_const = m.is_const,
                        attributes = m.attributes, line = m.line, column = m.column,
                    ))
                    mi += 1
                if methods.len() > 0:
                    buf.push(ast.Decl.decl_extending_block(
                        type_name = ex.type_name, methods = methods.as_span(),
                        line = ex.line, column = ex.column,
                    ))
            ast.Decl.decl_struct as s:
                var nested = filter_decls(s.nested_types)
                buf.push(ast.Decl.decl_struct(
                    name = s.name, type_params = s.type_params, impl_list = s.impl_list,
                    c_name = s.c_name, struct_fields = s.struct_fields, struct_events = s.struct_events,
                    nested_types = nested, struct_attrs = s.struct_attrs, packed = s.packed,
                    alignment = s.alignment, visibility = s.visibility,
                    lifetime_params = s.lifetime_params, line = s.line, column = s.column,
                ))
            ast.Decl.decl_when as w:
                var branches = vec.Vec[ast.WhenDeclBranch].create()
                var bi: ptr_uint = 0
                while bi < w.branches.len:
                    var br = unsafe: read(w.branches.data + bi)
                    branches.push(ast.WhenDeclBranch(
                        pattern = br.pattern, binding_name = br.binding_name,
                        binding_line = br.binding_line, binding_column = br.binding_column,
                        body = filter_decls(br.body),
                    ))
                    bi += 1
                buf.push(ast.Decl.decl_when(
                    discriminant = w.discriminant, branches = branches.as_span(),
                    else_body = filter_decls(w.else_body), has_else = w.has_else,
                    line = w.line, column = w.column,
                ))
            _:
                buf.push(d)
        i += 1
    return buf.as_span()


## Build the canonical interface source for a module.  Imports remain so the
## interface can be loaded and checked as a normal module.
public function interface_source(file: ast.SourceFile) -> string.String:
    var scratch = heap.create_region()
    let previous = heap.begin_region(ptr_of(scratch))
    let filtered = filter_decls(file.declarations)
    let interface_file = ast.SourceFile(
        module_kind = file.module_kind,
        imports = file.imports,
        directives = file.directives,
        declarations = filtered,
        line = file.line,
    )
    let rendered = ast_formatter.format_interface_source_file(interface_file)
    heap.end_region(previous)
    var result = string.String.from_str(rendered.as_str())
    scratch.release_all()
    return result

## -- Layout metadata --------------------------------------------------------


struct AbiLayout:
    size: long
    align: long
    known: bool


function unknown_layout() -> AbiLayout:
    return AbiLayout(size = 0, align = 1, known = false)


function align_up(value: long, alignment: long) -> long:
    if alignment <= 1:
        return value
    let rem = value % alignment
    if rem == 0:
        return value
    return value + alignment - rem


function layout_pointer_like(base: types.Type) -> bool:
    match base:
        types.Type.ty_function:
            return true
        types.Type.ty_opaque:
            return true
        types.Type.ty_primitive as tp:
            return tp.name == "cstr"
        types.Type.ty_generic as g:
            let gp = unsafe: read(g.payload)
            return gp.name == "ptr" or gp.name == "const_ptr" or gp.name == "own" or gp.name == "ref"
        _:
            return false


function find_analysis(analyses: span[analyzer.Analysis], module_name: str, fallback: str) -> ptr[analyzer.Analysis]?:
    let wanted = if module_name.len > 0: module_name else: fallback
    var i: ptr_uint = 0
    while i < analyses.len:
        var ap: ptr[analyzer.Analysis]
        unsafe:
            ap = analyses.data + i
            if read(ap).module_name == wanted:
                return ap
        i += 1
    if wanted.len > 0:
        return null
    var j: ptr_uint = 0
    while j < analyses.len:
        var ap: ptr[analyzer.Analysis]
        unsafe:
            ap = analyses.data + j
            if read(ap).module_name == fallback:
                return ap
        j += 1
    return null


function find_struct_analysis(
    analyses: span[analyzer.Analysis],
    current_module: str,
    module_name: str,
    name: str,
) -> (ptr[analyzer.Analysis]?, span[analyzer.FieldEntry]):
    let ap = find_analysis(analyses, module_name, current_module)
    if ap == null:
        var none_ap: ptr[analyzer.Analysis]?= null
        return (none_ap, span[analyzer.FieldEntry]())
    let fields_ptr = unsafe: read(ap).structs.get(name)
    var found: ptr[analyzer.Analysis]?= ap
    if fields_ptr != null:
        return (found, unsafe: read(fields_ptr))
    return (found, span[analyzer.FieldEntry]())


function find_union_analysis(
    analyses: span[analyzer.Analysis],
    current_module: str,
    module_name: str,
    name: str,
) -> (ptr[analyzer.Analysis]?, span[analyzer.FieldEntry]):
    let ap = find_analysis(analyses, module_name, current_module)
    if ap == null:
        var none_ap: ptr[analyzer.Analysis]?= null
        return (none_ap, span[analyzer.FieldEntry]())
    let fields_ptr = unsafe: read(ap).unions.get(name)
    var found: ptr[analyzer.Analysis]?= ap
    if fields_ptr != null:
        return (found, unsafe: read(fields_ptr))
    return (found, span[analyzer.FieldEntry]())


struct StructMetaAbi:
    packed: bool
    alignment: long


function find_struct_meta(ap: ptr[analyzer.Analysis]?, name: str) -> StructMetaAbi:
    let a = ap else:
        return StructMetaAbi(packed = false, alignment = 0)
    var i: ptr_uint = 0
    let decls = unsafe: read(a).source_file.declarations
    while i < decls.len:
        match unsafe: read(decls.data + i):
            ast.Decl.decl_struct as s:
                if s.name == name:
                    return StructMetaAbi(packed = s.packed, alignment = long<-s.alignment)
            _:
                pass
        i += 1
    return StructMetaAbi(packed = false, alignment = 0)


function find_decl_named(ap: ptr[analyzer.Analysis]?, name: str) -> Option[ast.Decl]:
    let a = ap else:
        return Option[ast.Decl].none
    var i: ptr_uint = 0
    let decls = unsafe: read(a).source_file.declarations
    while i < decls.len:
        let d = unsafe: read(decls.data + i)
        match d:
            ast.Decl.decl_struct as s:
                if s.name == name:
                    return Option[ast.Decl].some(value = d)
            ast.Decl.decl_union as u:
                if u.name == name:
                    return Option[ast.Decl].some(value = d)
            ast.Decl.decl_enum as e:
                if e.name == name:
                    return Option[ast.Decl].some(value = d)
            ast.Decl.decl_flags as fl:
                if fl.name == name:
                    return Option[ast.Decl].some(value = d)
            ast.Decl.decl_variant as vr:
                if vr.name == name:
                    return Option[ast.Decl].some(value = d)
            ast.Decl.decl_opaque as op:
                if op.name == name:
                    return Option[ast.Decl].some(value = d)
            _:
                pass
        i += 1
    return Option[ast.Decl].none


function resolve_layout_type(
    t: types.Type,
    sub: ptr[map_mod.Map[str, types.Type]]?,
    depth: int,
) -> types.Type:
    if sub == null or depth > 32:
        return t
    match t:
        types.Type.ty_var as v:
            let concrete = unsafe: read(sub).get(v.name)
            if concrete != null:
                return unsafe: read(concrete)
            return t
        types.Type.ty_named as na:
            let np = unsafe: read(na.payload)
            if np.module_name.len == 0:
                let concrete = unsafe: read(sub).get(np.name)
                if concrete != null:
                    return unsafe: read(concrete)
            return t
        types.Type.ty_generic as g:
            let gp = unsafe: read(g.payload)
            if gp.args.len == 0:
                return t
            var resolved = vec.Vec[types.Type].create()
            var i: ptr_uint = 0
            while i < gp.args.len:
                let original = unsafe: read(gp.args.data + i)
                resolved.push(resolve_layout_type(original, sub, depth + 1))
                i += 1
            return types.generic_type(name = gp.name, args = resolved.as_span())
        types.Type.ty_imported as im:
            let ib = unsafe: read(im.payload)
            if ib.args.len == 0:
                return t
            var resolved = vec.Vec[types.Type].create()
            var i: ptr_uint = 0
            while i < ib.args.len:
                let original = unsafe: read(ib.args.data + i)
                resolved.push(resolve_layout_type(original, sub, depth + 1))
                i += 1
            return types.imported_type(
                module_name = ib.module_name,
                name = ib.name,
                args = resolved.as_span(),
            )
        types.Type.ty_nullable as nl:
            let base = unsafe: read(nl.base)
            let next = resolve_layout_type(base, sub, depth + 1)
            return types.Type.ty_nullable(base = types.alloc_type(next))
        types.Type.ty_null as nt:
            let target = nt.target
            if target == null:
                return t
            let base = unsafe: read(ptr[types.Type]<-target)
            let next = resolve_layout_type(base, sub, depth + 1)
            return types.Type.ty_null(target = types.alloc_type(next))
        types.Type.ty_tuple as tup:
            let tb = unsafe: read(tup.payload)
            if tb.elements.len == 0:
                return t
            var resolved = vec.Vec[types.Type].create()
            var i: ptr_uint = 0
            while i < tb.elements.len:
                let original = unsafe: read(tb.elements.data + i)
                resolved.push(resolve_layout_type(original, sub, depth + 1))
                i += 1
            return types.tuple_type(elements = resolved.as_span(), field_names = tb.field_names)
        _:
            return t


function type_params_for_layout_decl(owner: ptr[analyzer.Analysis]?, name: str) -> span[ast.TypeParam]:
    let ap = owner else:
        return span[ast.TypeParam]()
    var i: ptr_uint = 0
    let decls = unsafe: read(ap).source_file.declarations
    while i < decls.len:
        match unsafe: read(decls.data + i):
            ast.Decl.decl_struct as s:
                if s.name == name:
                    return s.type_params
            ast.Decl.decl_variant as vr:
                if vr.name == name:
                    return vr.type_params
            _:
                pass
        i += 1
    return span[ast.TypeParam]()


function substitution_for(
    owner: ptr[analyzer.Analysis]?,
    name: str,
    args: span[types.Type],
) -> Option[map_mod.Map[str, types.Type]]:
    if args.len == 0:
        return Option[map_mod.Map[str, types.Type]].none
    let params = type_params_for_layout_decl(owner, name)
    if params.len != args.len:
        return Option[map_mod.Map[str, types.Type]].none
    var sub = map_mod.Map[str, types.Type].create()
    var i: ptr_uint = 0
    while i < params.len:
        let param = unsafe: read(params.data + i)
        let arg = unsafe: read(args.data + i)
        sub.set(param.name, arg)
        i += 1
    return Option[map_mod.Map[str, types.Type]].some(value = sub)


function measure_fields(
    fields: span[analyzer.FieldEntry],
    packed: bool,
    explicit_align: long,
    analyses: span[analyzer.Analysis],
    current_module: str,
    depth: int,
    sub: ptr[map_mod.Map[str, types.Type]]?,
) -> AbiLayout:
    if depth > 32:
        return unknown_layout()
    var offset: long = 0
    var natural_align: long = 1
    var i: ptr_uint = 0
    while i < fields.len:
        var f: analyzer.FieldEntry
        unsafe:
            f = read(fields.data + i)
        let info = layout_of_type(f.ty, analyses, current_module, depth + 1, sub)
        if not info.known:
            return unknown_layout()
        let effective = if packed or info.align <= 0: 1 else: info.align
        if effective > natural_align:
            natural_align = effective
        if not packed:
            offset = align_up(offset, effective)
        offset += info.size
        i += 1
    var overall = if natural_align > explicit_align: natural_align else: explicit_align
    if overall < 1:
        overall = 1
    return AbiLayout(size = align_up(offset, overall), align = overall, known = true)


function primitive_layout(name: str) -> AbiLayout:
    if name == "bool" or name == "byte" or name == "ubyte" or name == "char":
        return AbiLayout(size = 1, align = 1, known = true)
    if name == "short" or name == "ushort":
        return AbiLayout(size = 2, align = 2, known = true)
    if name == "int" or name == "uint" or name == "float":
        return AbiLayout(size = 4, align = 4, known = true)
    if (
        name == "long"
        or name == "ulong"
        or name == "double"
        or name == "ptr_int"
        or name == "ptr_uint"
        or name == "cstr"
    ):
        return AbiLayout(size = 8, align = 8, known = true)
    if name == "void":
        return AbiLayout(size = 0, align = 1, known = true)
    return unknown_layout()


function variant_layout(
    ap: ptr[analyzer.Analysis]?,
    name: str,
    analyses: span[analyzer.Analysis],
    current_module: str,
    depth: int,
    sub: ptr[map_mod.Map[str, types.Type]]?,
) -> AbiLayout:
    let a = ap else:
        return unknown_layout()
    var i: ptr_uint = 0
    let decls = unsafe: read(a).source_file.declarations
    while i < decls.len:
        match unsafe: read(decls.data + i):
            ast.Decl.decl_variant as vr:
                if vr.name == name:
                    var union_size: long = 0
                    var union_align: long = 1
                    var ai: ptr_uint = 0
                    while ai < vr.variant_arms.len:
                        let arm = unsafe: read(vr.variant_arms.data + ai)
                        if arm.arm_fields.len > 0:
                            let fields_ptr = unsafe: read(a).arm_payload_field_types.get(
                                analyzer.payload_struct_key(vr.name, arm.name)
                            )
                            if fields_ptr == null:
                                return unknown_layout()
                            let pf = unsafe: read(fields_ptr)
                            var arm_size: long = 0
                            var arm_align: long = 1
                            var fi: ptr_uint = 0
                            while fi < pf.len:
                                let entry = unsafe: read(pf.data + fi)
                                let info = layout_of_type(
                                    entry.ty, analyses, current_module, depth + 1, sub
                                )
                                if not info.known:
                                    return unknown_layout()
                                if arm_align < info.align:
                                    arm_align = info.align
                                arm_size = align_up(arm_size, info.align) + info.size
                                fi += 1
                            arm_size = align_up(arm_size, arm_align)
                            if arm_size > union_size:
                                union_size = arm_size
                            if arm_align > union_align:
                                union_align = arm_align
                        ai += 1
                    if union_size > 0:
                        let data_offset = align_up(4, union_align)
                        let total_align = if union_align > 4: union_align else: 4
                        return AbiLayout(
                            size = align_up(data_offset + union_size, total_align),
                            align = total_align,
                            known = true,
                        )
                    return AbiLayout(size = 4, align = 4, known = true)
            _:
                pass
        i += 1
    return unknown_layout()


function find_variant_owner(
    analyses: span[analyzer.Analysis],
    name: str,
    arg_count: ptr_uint,
) -> ptr[analyzer.Analysis]?:
    var i: ptr_uint = 0
    while i < analyses.len:
        var ap: ptr[analyzer.Analysis]
        unsafe:
            ap = analyses.data + i
            let decls = read(ap).source_file.declarations
            var di: ptr_uint = 0
            while di < decls.len:
                match read(decls.data + di):
                    ast.Decl.decl_variant as vr:
                        if vr.name == name and vr.type_params.len == arg_count:
                            return ap
                    _:
                        pass
                di += 1
        i += 1
    return null


function layout_of_type(
    t: types.Type,
    analyses: span[analyzer.Analysis],
    current_module: str,
    depth: int,
    sub: ptr[map_mod.Map[str, types.Type]]?,
) -> AbiLayout:
    if depth > 32:
        return unknown_layout()
    let resolved = resolve_layout_type(t, sub, 0)
    match resolved:
        types.Type.ty_primitive as p:
            return primitive_layout(p.name)
        types.Type.ty_str:
            return AbiLayout(size = 16, align = 8, known = true)
        types.Type.ty_function as f:
            let fp = unsafe: read(f.payload)
            if fp.is_proc:
                # `{ env, invoke, release, retain }` = 4 pointer fields on 64-bit
                return AbiLayout(size = 32, align = 8, known = true)
            return AbiLayout(size = 8, align = 8, known = true)
        types.Type.ty_nullable as nl:
            let base = unsafe: read(nl.base)
            if layout_pointer_like(base):
                return AbiLayout(size = 8, align = 8, known = true)
            let inner = layout_of_type(base, analyses, current_module, depth + 1, null)
            if not inner.known:
                return unknown_layout()
            let value_offset = align_up(1, inner.align)
            let overall = if inner.align > 1: inner.align else: 1
            return AbiLayout(size = align_up(value_offset + inner.size, overall), align = overall, known = true)
        types.Type.ty_generic as g:
            let gp = unsafe: read(g.payload)
            if gp.name == "ptr" or gp.name == "const_ptr" or gp.name == "own" or gp.name == "ref":
                return AbiLayout(size = 8, align = 8, known = true)
            if (gp.name == "span" or gp.name == "const_span") and gp.args.len == 1:
                return AbiLayout(size = 16, align = 8, known = true)
            if gp.name == "array" and gp.args.len == 2:
                let elem = unsafe: read(gp.args.data + 0)
                let count_ty = unsafe: read(gp.args.data + 1)
                let elem_info = layout_of_type(elem, analyses, current_module, depth + 1, null)
                if not elem_info.known:
                    return unknown_layout()
                match count_ty:
                    types.Type.ty_literal_int as lit:
                        return AbiLayout(
                            size = elem_info.size * lit.value,
                            align = elem_info.align,
                            known = true,
                        )
                    _:
                        return unknown_layout()
            if gp.name == "str_buffer" and gp.args.len == 1:
                match unsafe: read(gp.args.data + 0):
                    types.Type.ty_literal_int as lit:
                        var offset = lit.value + 1
                        offset = align_up(offset, 8) + 8 + 1
                        return AbiLayout(size = align_up(offset, 8), align = 8, known = true)
                    _:
                        return unknown_layout()
            # Concrete prelude/generic variants (`Option[T]`, `Result[T, E]`).
            let owner = find_variant_owner(analyses, gp.name, gp.args.len)
            if owner != null:
                var sub_opt = substitution_for(owner, gp.name, gp.args)
                match sub_opt:
                    Option.some as sub_value:
                        var sub_map = sub_value.value
                        let info = variant_layout(
                            owner,
                            gp.name,
                            analyses,
                            current_module,
                            depth + 1,
                            ptr_of(sub_map),
                        )
                        sub_map.release()
                        return info
                    Option.none:
                        pass
            return unknown_layout()
        types.Type.ty_imported as im:
            let imp = unsafe: read(im.payload)
            return named_layout(imp.module_name, imp.name, imp.args, analyses, current_module, depth + 1)
        types.Type.ty_named as na:
            let np = unsafe: read(na.payload)
            return named_layout(np.module_name, np.name, span[types.Type](), analyses, current_module, depth + 1)
        types.Type.ty_opaque:
            # Opaque handles and C-backing pointers are pointer-sized.
            return AbiLayout(size = 8, align = 8, known = true)
        types.Type.ty_tuple as tup:
            let tp = unsafe: read(tup.payload)
            var offset: long = 0
            var align: long = 1
            var i: ptr_uint = 0
            while i < tp.elements.len:
                var elem_ty: types.Type
                unsafe:
                    elem_ty = read(tp.elements.data + i)
                let info = layout_of_type(elem_ty, analyses, current_module, depth + 1, null)
                if not info.known:
                    return unknown_layout()
                offset = align_up(offset, info.align) + info.size
                if info.align > align:
                    align = info.align
                i += 1
            return AbiLayout(size = align_up(offset, align), align = align, known = true)
        types.Type.ty_dyn:
            return AbiLayout(size = 16, align = 8, known = true)
        types.Type.ty_dyn_vtable:
            return AbiLayout(size = 8, align = 8, known = true)
        types.Type.ty_var as v:
            if sub != null:
                let concrete = unsafe: read(sub).get(v.name)
                if concrete != null:
                    return layout_of_type(unsafe: read(concrete), analyses, current_module, depth + 1, null)
            return unknown_layout()
        _:
            return unknown_layout()


function named_layout(
    module_name: str,
    name: str,
    args: span[types.Type],
    analyses: span[analyzer.Analysis],
    current_module: str,
    depth: int,
) -> AbiLayout:
    let owner = find_analysis(analyses, module_name, current_module)
    if args.len == 0:
        return named_layout_resolved(
            owner, module_name, name, analyses, current_module, depth, null
        )
    match substitution_for(owner, name, args):
        Option.some as sub_value:
            var sub_map = sub_value.value
            let result = named_layout_resolved(
                owner, module_name, name, analyses, current_module, depth, ptr_of(sub_map)
            )
            sub_map.release()
            return result
        Option.none:
            return unknown_layout()


function named_layout_resolved(
    owner: ptr[analyzer.Analysis]?,
    module_name: str,
    name: str,
    analyses: span[analyzer.Analysis],
    current_module: str,
    depth: int,
    sub_ptr: ptr[map_mod.Map[str, types.Type]]?,
) -> AbiLayout:
    var result = unknown_layout()
    let (ap, fields) = find_struct_analysis(analyses, current_module, module_name, name)
    if ap != null and fields.len > 0 or (ap != null and unsafe: read(ap).structs.contains(name)):
        let meta = find_struct_meta(ap, name)
        result = measure_fields(
            fields, meta.packed, meta.alignment, analyses, current_module, depth + 1, sub_ptr
        )
    else:
        let (up, ufields) = find_union_analysis(analyses, current_module, module_name, name)
        if up != null and unsafe: read(up).unions.contains(name):
            var size: long = 0
            var align: long = 1
            var known = true
            var i: ptr_uint = 0
            while i < ufields.len:
                var entry: analyzer.FieldEntry
                unsafe:
                    entry = read(ufields.data + i)
                let info = layout_of_type(entry.ty, analyses, current_module, depth + 1, sub_ptr)
                if not info.known:
                    known = false
                else:
                    if info.size > size:
                        size = info.size
                    if info.align > align:
                        align = info.align
                i += 1
            if known:
                result = AbiLayout(size = align_up(size, align), align = align, known = true)
        else:
            match find_decl_named(owner, name):
                Option.some as decl:
                    match decl.value:
                        ast.Decl.decl_enum as e:
                            result = enum_backing_layout(e.backing_type)
                        ast.Decl.decl_flags as fl:
                            result = enum_backing_layout(fl.backing_type)
                        ast.Decl.decl_variant:
                            result = variant_layout(
                                owner, name, analyses, current_module, depth + 1, sub_ptr
                            )
                        ast.Decl.decl_opaque:
                            result = AbiLayout(size = 8, align = 8, known = true)
                        _:
                            pass
                Option.none:
                    pass
    return result


function enum_backing_layout(backing: ptr[ast.TypeRef]?) -> AbiLayout:
    let t = backing else:
        return primitive_layout("int")
    unsafe:
        if read(t).name.parts.len == 1:
            let name = read(read(t).name.parts.data + 0)
            return primitive_layout(name)
    return primitive_layout("int")


function layout_line(kind: str, c_name: str, info: AbiLayout) -> string.String:
    var line = string.String.create()
    line.append(kind)
    line.append(" ")
    line.append(c_name)
    line.append(" size=")
    if info.known:
        append_long(ref_of(line), info.size)
    else:
        line.append("?")
    line.append(" align=")
    if info.known:
        append_long(ref_of(line), info.align)
    else:
        line.append("?")
    return line


function append_long(buf: ref[string.String], value: long) -> void:
    fmt.append_long(buf, value)


function field_line(c_name: str, field: str, offset: long, info: AbiLayout) -> string.String:
    var line = string.String.create()
    line.append(c_name)
    line.push_byte('.')
    line.append(field)
    line.append(" offset=")
    append_long(ref_of(line), offset)
    line.append(" size=")
    append_long(ref_of(line), info.size)
    line.append(" align=")
    append_long(ref_of(line), info.align)
    return line


## Append all ABI and layout records for one module in source declaration order.
function append_metadata(
    meta: ref[string.String],
    analysis: analyzer.Analysis,
    analyses: span[analyzer.Analysis],
    module_name: str,
) -> void:
    let decls = analysis.source_file.declarations
    var i: ptr_uint = 0
    while i < decls.len:
        var d: ast.Decl
        unsafe:
            d = read(decls.data + i)
        match d:
            ast.Decl.decl_function as f:
                let sig_ptr = analysis.functions.get(f.name)
                var line = string.String.create()
                line.append("function ")
                line.append(module_name)
                line.push_byte('.')
                line.append(f.name)
                line.append(" public=")
                line.append(if f.visibility: "1" else: "0")
                line.append(" generic=")
                line.append(if f.type_params.len > 0: "1" else: "0")
                line.append(" comptime=")
                line.append(if f.is_const: "1" else: "0")
                line.append(" async=")
                line.append(if f.is_async: "1" else: "0")
                if sig_ptr != null:
                    let sig = unsafe: read(sig_ptr)
                    line.append(" (")
                    var params = render_sig_params(sig.params)
                    line.append(params.as_str())
                    params.release()
                    line.append(") -> ")
                    line.append(type_text(sig.return_type))
                append_meta_line(meta, "abi", line.as_str())
                line.release()
            ast.Decl.decl_const as c:
                var line = string.String.create()
                line.append("const ")
                line.append(module_name)
                line.push_byte('.')
                line.append(c.name)
                line.append(" public=")
                line.append(if c.visibility: "1" else: "0")
                let type_ptr = analysis.value_types.get(c.name)
                if type_ptr != null:
                    line.append(" type=")
                    line.append(type_text(unsafe: read(type_ptr)))
                let value_expr = c.value
                if value_expr != null:
                    var rendered = ast_formatter.render_expression_text(
                        analysis.source_file, unsafe: read(value_expr)
                    )
                    line.append(" value=")
                    line.append(rendered.as_str())
                    rendered.release()
                append_meta_line(meta, "abi", line.as_str())
                line.release()
            ast.Decl.decl_var as v:
                var line = string.String.create()
                line.append("var ")
                line.append(module_name)
                line.push_byte('.')
                line.append(v.name)
                line.append(" public=")
                line.append(if v.visibility: "1" else: "0")
                let type_ptr = analysis.value_types.get(v.name)
                if type_ptr != null:
                    line.append(" type=")
                    line.append(type_text(unsafe: read(type_ptr)))
                append_meta_line(meta, "abi", line.as_str())
                line.release()
            ast.Decl.decl_struct as s:
                let c_name = naming.qualified_c_name(module_name, s.name)
                let fields_ptr = analysis.structs.get(s.name)
                var fields = span[analyzer.FieldEntry]()
                if fields_ptr != null:
                    fields = unsafe: read(fields_ptr)
                let info = measure_fields(
                    fields, s.packed, long<-s.alignment, analyses, module_name, 0, null
                )
                var line = layout_line("struct", c_name, info)
                var full = string.String.create()
                full.append(line.as_str())
                full.append(" packed=")
                full.append(if s.packed: "1" else: "0")
                full.append(" explicit_align=")
                append_long(ref_of(full), long<-s.alignment)
                full.append(" fields=")
                append_ptr_uint_local(ref_of(full), fields.len)
                meta.append("layout=")
                meta.append(full.as_str())
                meta.push_byte('\n')
                line.release()
                full.release()
                var offset: long = 0
                var fi: ptr_uint = 0
                while fi < fields.len:
                    let f = unsafe: read(fields.data + fi)
                    let finfo = layout_of_type(f.ty, analyses, module_name, 1, null)
                    let effective = if s.packed or finfo.align <= 0: 1 else: finfo.align
                    if not s.packed:
                        offset = align_up(offset, effective)
                    if finfo.known:
                        var fl = field_line(c_name, f.name, offset, finfo)
                        meta.append("field=")
                        meta.append(fl.as_str())
                        meta.push_byte('\n')
                        fl.release()
                    else:
                        var fl = string.String.create()
                        fl.append(c_name)
                        fl.push_byte('.')
                        fl.append(f.name)
                        fl.append(" offset=? size=? align=?")
                        meta.append("field=")
                        meta.append(fl.as_str())
                        meta.push_byte('\n')
                        fl.release()
                    offset += finfo.size
                    fi += 1
            ast.Decl.decl_union as u:
                let c_name = naming.qualified_c_name(module_name, u.name)
                let fields_ptr = analysis.unions.get(u.name)
                var fields = span[analyzer.FieldEntry]()
                if fields_ptr != null:
                    fields = unsafe: read(fields_ptr)
                var max_size: long = 0
                var max_align: long = 1
                var known = true
                var fi: ptr_uint = 0
                while fi < fields.len:
                    let f = unsafe: read(fields.data + fi)
                    let finfo = layout_of_type(f.ty, analyses, module_name, 1, null)
                    if not finfo.known:
                        known = false
                    else:
                        if finfo.size > max_size:
                            max_size = finfo.size
                        if finfo.align > max_align:
                            max_align = finfo.align
                        var fl = field_line(c_name, f.name, 0, finfo)
                        meta.append("field=")
                        meta.append(fl.as_str())
                        meta.push_byte('\n')
                        fl.release()
                    fi += 1
                let info = if known: AbiLayout(
                    size = align_up(max_size, max_align), align = max_align, known = true
                ) else: unknown_layout()
                var line = layout_line("union", c_name, info)
                meta.append("layout=")
                meta.append(line.as_str())
                meta.push_byte('\n')
                line.release()
            ast.Decl.decl_enum as e:
                append_enum_meta(meta, module_name, e.name, e.backing_type, e.enum_members)
            ast.Decl.decl_flags as fl:
                append_enum_meta(meta, module_name, fl.name, fl.backing_type, fl.flags_members)
            ast.Decl.decl_variant as vr:
                let c_name = naming.qualified_c_name(module_name, vr.name)
                let info = variant_layout(ptr_of(analysis), vr.name, analyses, module_name, 0, null)
                var line = layout_line("variant", c_name, info)
                meta.append("layout=")
                meta.append(line.as_str())
                meta.push_byte('\n')
                line.release()
                var ai: ptr_uint = 0
                while ai < vr.variant_arms.len:
                    let arm = unsafe: read(vr.variant_arms.data + ai)
                    var line2 = string.String.create()
                    line2.append(c_name)
                    line2.push_byte('.')
                    line2.append(arm.name)
                    line2.append(" fields=")
                    append_ptr_uint_local(ref_of(line2), arm.arm_fields.len)
                    meta.append("layout=")
                    meta.append(line2.as_str())
                    meta.push_byte('\n')
                    line2.release()
                    ai += 1
            ast.Decl.decl_type_alias as ta:
                let alias_ty_ptr = analysis.type_alias_types.get(ta.name)
                if alias_ty_ptr != null:
                    var alias_ty: types.Type
                    unsafe:
                        alias_ty = read(alias_ty_ptr)
                    var line = string.String.create()
                    line.append("alias ")
                    line.append(module_name)
                    line.push_byte('.')
                    line.append(ta.name)
                    line.append(" public=")
                    line.append(if ta.visibility: "1" else: "0")
                    line.append(" target=")
                    line.append(type_text(alias_ty))
                    append_meta_line(meta, "abi", line.as_str())
                    line.release()
            ast.Decl.decl_opaque as op:
                var line = string.String.create()
                line.append("opaque ")
                line.append(module_name)
                line.push_byte('.')
                line.append(op.name)
                line.append(" public=")
                line.append(if op.visibility: "1" else: "0")
                append_meta_line(meta, "abi", line.as_str())
                line.release()
            ast.Decl.decl_interface as it:
                var line = string.String.create()
                line.append("interface ")
                line.append(module_name)
                line.push_byte('.')
                line.append(it.name)
                line.append(" public=")
                line.append(if it.visibility: "1" else: "0")
                line.append(" methods=")
                append_ptr_uint_local(ref_of(line), it.interface_methods.len)
                append_meta_line(meta, "abi", line.as_str())
                line.release()
            ast.Decl.decl_extending_block as ex:
                var receiver = ast_formatter.render_type(unsafe: read(ex.type_name))
                var mi: ptr_uint = 0
                while mi < ex.methods.len:
                    let m = unsafe: read(ex.methods.data + mi)
                    var line = string.String.create()
                    line.append("method ")
                    line.append(module_name)
                    line.push_byte('.')
                    line.append(receiver.as_str())
                    line.push_byte('.')
                    line.append(m.name)
                    line.append(" public=")
                    line.append(if m.visibility: "1" else: "0")
                    line.append(" generic=")
                    line.append(if m.type_params.len > 0: "1" else: "0")
                    line.append(" comptime=")
                    line.append(if m.is_const: "1" else: "0")
                    line.append(" async=")
                    line.append(if m.is_async: "1" else: "0")
                    append_meta_line(meta, "abi", line.as_str())
                    line.release()
                    mi += 1
                receiver.release()
            ast.Decl.decl_extern_function as ef:
                var line = string.String.create()
                line.append("extern_function ")
                line.append(module_name)
                line.push_byte('.')
                line.append(ef.name)
                append_meta_line(meta, "abi", line.as_str())
                line.release()
            ast.Decl.decl_foreign_function as ff:
                var line = string.String.create()
                line.append("foreign_function ")
                line.append(module_name)
                line.push_byte('.')
                line.append(ff.name)
                line.append(" public=")
                line.append(if ff.visibility: "1" else: "0")
                append_meta_line(meta, "abi", line.as_str())
                line.release()
            _:
                pass
        i += 1
    append_generic_layouts(meta, analysis, analyses, module_name)


## True when any type argument still contains an unresolved type variable or
## error, so a concrete generic specialization layout cannot be computed.
function type_contains_unresolved(t: types.Type, depth: int) -> bool:
    if depth > 32:
        return true
    match t:
        types.Type.ty_var:
            return true
        types.Type.ty_error:
            return true
        types.Type.ty_type_meta:
            return false
        types.Type.ty_nullable as nl:
            return type_contains_unresolved(unsafe: read(nl.base), depth + 1)
        types.Type.ty_generic as g:
            let gp = unsafe: read(g.payload)
            var i: ptr_uint = 0
            while i < gp.args.len:
                if type_contains_unresolved(unsafe: read(gp.args.data + i), depth + 1):
                    return true
                i += 1
            return false
        types.Type.ty_imported as im:
            let ib = unsafe: read(im.payload)
            var i: ptr_uint = 0
            while i < ib.args.len:
                if type_contains_unresolved(unsafe: read(ib.args.data + i), depth + 1):
                    return true
                i += 1
            return false
        types.Type.ty_tuple as tup:
            let tb = unsafe: read(tup.payload)
            var i: ptr_uint = 0
            while i < tb.elements.len:
                if type_contains_unresolved(unsafe: read(tb.elements.data + i), depth + 1):
                    return true
                i += 1
            return false
        _:
            return false


function generic_instance_type_c_name(module_name: str, name: str, args: span[types.Type]) -> string.String:
    var base = string.String.from_str(name)
    if module_name == "std.option" and name == "Option":
        base.release()
        base = string.String.from_str("std_option_Option")
    else if module_name == "std.result" and name == "Result":
        base.release()
        base = string.String.from_str("std_result_Result")
    var i: ptr_uint = 0
    while i < args.len:
        base.push_byte('_')
        unsafe:
            base.append(naming.type_c_key(read(args.data + i)))
        i += 1
    if module_name.len > 0 and module_name != "std.option" and module_name != "std.result":
        let qualified = naming.qualified_c_name(module_name, base.as_str())
        base.release()
        return string.String.from_str(qualified)
    return base


function layout_seen_contains(seen: ref[vec.Vec[string.String]], name: str) -> bool:
    var i: ptr_uint = 0
    while i < seen.len():
        let sp = seen.get(i) else:
            break
        if unsafe: read(sp).as_str() == name:
            return true
        i += 1
    return false


function append_concrete_type_layout(
    meta: ref[string.String],
    seen: ref[vec.Vec[string.String]],
    owner: ptr[analyzer.Analysis]?,
    module_name: str,
    name: str,
    args: span[types.Type],
    analyses: span[analyzer.Analysis],
    current_module: str,
) -> void:
    if args.len == 0:
        return
    var has_unresolved = false
    var ai: ptr_uint = 0
    while ai < args.len:
        if type_contains_unresolved(unsafe: read(args.data + ai), 0):
            has_unresolved = true
        ai += 1
    if has_unresolved:
        return
    let owner_ptr = owner else:
        return
    var kind = ""
    match find_decl_named(owner_ptr, name):
        Option.some as decl_ref:
            match decl_ref.value:
                ast.Decl.decl_struct:
                    kind = "struct"
                ast.Decl.decl_variant:
                    kind = "variant"
                ast.Decl.decl_union:
                    kind = "union"
                _:
                    return
        Option.none:
            return
    var c_name = generic_instance_type_c_name(module_name, name, args)
    if layout_seen_contains(seen, c_name.as_str()):
        c_name.release()
        return
    seen.push(c_name)
    let c_name_text = c_name.as_str()
    if kind == "variant":
        var sub_opt = substitution_for(owner_ptr, name, args)
        match sub_opt:
            Option.some as sub_value:
                var sub_map = sub_value.value
                let info = variant_layout(
                    owner_ptr, name, analyses, current_module, 0, ptr_of(sub_map)
                )
                sub_map.release()
                if not info.known:
                    return
                var line = layout_line("variant", c_name_text, info)
                meta.append("layout=")
                meta.append(line.as_str())
                meta.push_byte('\n')
                line.release()
                append_generic_variant_arm_layouts(meta, owner_ptr, name, c_name_text)
            Option.none:
                pass
        return
    if kind == "struct":
        var sub_opt = substitution_for(owner_ptr, name, args)
        match sub_opt:
            Option.some as sub_value:
                var sub_map = sub_value.value
                let (ap, fields) = find_struct_analysis(analyses, current_module, module_name, name)
                if ap == null:
                    sub_map.release()
                    return
                let meta_decl = find_struct_meta(ap, name)
                let info = measure_fields(
                    fields, meta_decl.packed, meta_decl.alignment, analyses, current_module, 0,
                    ptr_of(sub_map),
                )
                if not info.known:
                    sub_map.release()
                    return
                var line = layout_line("struct", c_name_text, info)
                meta.append("layout=")
                meta.append(line.as_str())
                meta.append(" packed=")
                meta.append(if meta_decl.packed: "1" else: "0")
                meta.append(" explicit_align=")
                append_long(meta, meta_decl.alignment)
                meta.append(" fields=")
                append_ptr_uint_local(meta, fields.len)
                meta.push_byte('\n')
                line.release()
                var offset: long = 0
                var fi: ptr_uint = 0
                while fi < fields.len:
                    let f = unsafe: read(fields.data + fi)
                    let finfo = layout_of_type(
                        f.ty, analyses, current_module, 1, ptr_of(sub_map)
                    )
                    if not finfo.known:
                        sub_map.release()
                        return
                    let effective = if meta_decl.packed or finfo.align <= 0: 1 else: finfo.align
                    if not meta_decl.packed:
                        offset = align_up(offset, effective)
                    var fl = field_line(c_name_text, f.name, offset, finfo)
                    meta.append("field=")
                    meta.append(fl.as_str())
                    meta.push_byte('\n')
                    fl.release()
                    offset += finfo.size
                    fi += 1
                sub_map.release()
            Option.none:
                pass
        return


function append_generic_variant_arm_layouts(
    meta: ref[string.String],
    owner: ptr[analyzer.Analysis]?,
    name: str,
    c_name: str,
) -> void:
    let ap = owner else:
        return
    var i: ptr_uint = 0
    let decls = unsafe: read(ap).source_file.declarations
    while i < decls.len:
        match unsafe: read(decls.data + i):
            ast.Decl.decl_variant as vr:
                if vr.name == name:
                    var vi: ptr_uint = 0
                    while vi < vr.variant_arms.len:
                        let arm = unsafe: read(vr.variant_arms.data + vi)
                        var arm_line = string.String.create()
                        arm_line.append(c_name)
                        arm_line.push_byte('.')
                        arm_line.append(arm.name)
                        arm_line.append(" fields=")
                        append_ptr_uint_local(ref_of(arm_line), arm.arm_fields.len)
                        meta.append("layout=")
                        meta.append(arm_line.as_str())
                        meta.push_byte('\n')
                        arm_line.release()
                        vi += 1
                    return
            _:
                pass
        i += 1


function collect_generic_layout_from_type(
    meta: ref[string.String],
    seen: ref[vec.Vec[string.String]],
    t: types.Type,
    analyses: span[analyzer.Analysis],
    current_module: str,
    depth: int,
) -> void:
    if depth > 24:
        return
    match t:
        types.Type.ty_imported as im:
            let ib = unsafe: read(im.payload)
            var ai: ptr_uint = 0
            while ai < ib.args.len:
                collect_generic_layout_from_type(
                    meta, seen, unsafe: read(ib.args.data + ai), analyses, current_module, depth + 1
                )
                ai += 1
            if ib.args.len > 0:
                let owner = find_analysis(analyses, ib.module_name, current_module)
                append_concrete_type_layout(
                    meta, seen, owner, ib.module_name, ib.name, ib.args, analyses, current_module
                )
        types.Type.ty_generic as g:
            let gp = unsafe: read(g.payload)
            var ai: ptr_uint = 0
            while ai < gp.args.len:
                collect_generic_layout_from_type(
                    meta, seen, unsafe: read(gp.args.data + ai), analyses, current_module, depth + 1
                )
                ai += 1
            if gp.args.len > 0:
                let owner = find_variant_owner(analyses, gp.name, gp.args.len)
                if owner != null:
                    let owner_name = unsafe: read(owner).module_name
                    append_concrete_type_layout(
                        meta, seen, owner, owner_name, gp.name, gp.args, analyses, current_module
                    )
        types.Type.ty_nullable as nl:
            collect_generic_layout_from_type(
                meta, seen, unsafe: read(nl.base), analyses, current_module, depth + 1
            )
        types.Type.ty_null as nt:
            let target = nt.target
            if target != null:
                collect_generic_layout_from_type(
                    meta, seen, unsafe: read(ptr[types.Type]<-target), analyses, current_module, depth + 1
                )
        types.Type.ty_tuple as tup:
            let tb = unsafe: read(tup.payload)
            var ai: ptr_uint = 0
            while ai < tb.elements.len:
                collect_generic_layout_from_type(
                    meta, seen, unsafe: read(tb.elements.data + ai), analyses, current_module, depth + 1
                )
                ai += 1
        types.Type.ty_function as ft:
            let fb = unsafe: read(ft.payload)
            var ai: ptr_uint = 0
            while ai < fb.params.len:
                collect_generic_layout_from_type(
                    meta, seen, unsafe: read(fb.params.data + ai), analyses, current_module, depth + 1
                )
                ai += 1
            collect_generic_layout_from_type(
                meta, seen, unsafe: read(fb.return_type), analyses, current_module, depth + 1
            )
        types.Type.ty_dyn as dy:
            let db = unsafe: read(dy.payload)
            var ai: ptr_uint = 0
            while ai < db.args.len:
                collect_generic_layout_from_type(
                    meta, seen, unsafe: read(db.args.data + ai), analyses, current_module, depth + 1
                )
                ai += 1
        _:
            pass


function append_generic_layouts(
    meta: ref[string.String],
    analysis: analyzer.Analysis,
    analyses: span[analyzer.Analysis],
    module_name: str,
) -> void:
    var seen = vec.Vec[string.String].create()
    defer:
        var si: ptr_uint = 0
        while si < seen.len():
            let sp = seen.get(si) else:
                break
            unsafe: read(sp).release()
            si += 1
        seen.release()
    var decls = analysis.source_file.declarations
    var i: ptr_uint = 0
    while i < decls.len:
        match unsafe: read(decls.data + i):
            ast.Decl.decl_function as f:
                let sig_ptr = analysis.functions.get(f.name)
                if sig_ptr != null:
                    let sig = unsafe: read(sig_ptr)
                    var pi: ptr_uint = 0
                    while pi < sig.params.len:
                        collect_generic_layout_from_type(
                            meta, ref_of(seen), unsafe: read(sig.params.data + pi).ty,
                            analyses, module_name, 0,
                        )
                        pi += 1
                    collect_generic_layout_from_type(
                        meta, ref_of(seen), sig.return_type, analyses, module_name, 0
                    )
            ast.Decl.decl_struct as s:
                let fields_ptr = analysis.structs.get(s.name)
                if fields_ptr != null:
                    let fields = unsafe: read(fields_ptr)
                    var fi: ptr_uint = 0
                    while fi < fields.len:
                        collect_generic_layout_from_type(
                            meta, ref_of(seen), unsafe: read(fields.data + fi).ty,
                            analyses, module_name, 0,
                        )
                        fi += 1
            ast.Decl.decl_union as u:
                let fields_ptr = analysis.unions.get(u.name)
                if fields_ptr != null:
                    let fields = unsafe: read(fields_ptr)
                    var fi: ptr_uint = 0
                    while fi < fields.len:
                        collect_generic_layout_from_type(
                            meta, ref_of(seen), unsafe: read(fields.data + fi).ty,
                            analyses, module_name, 0,
                        )
                        fi += 1
            ast.Decl.decl_variant as vr:
                var ai: ptr_uint = 0
                while ai < vr.variant_arms.len:
                    let arm = unsafe: read(vr.variant_arms.data + ai)
                    let fields_ptr = analysis.arm_payload_field_types.get(
                        analyzer.payload_struct_key(vr.name, arm.name)
                    )
                    if fields_ptr != null:
                        let pf = unsafe: read(fields_ptr)
                        var fi: ptr_uint = 0
                        while fi < pf.len:
                            collect_generic_layout_from_type(
                                meta, ref_of(seen), unsafe: read(pf.data + fi).ty,
                                analyses, module_name, 0,
                            )
                            fi += 1
                    ai += 1
            ast.Decl.decl_const as c:
                let ty_ptr = analysis.value_types.get(c.name)
                if ty_ptr != null:
                    collect_generic_layout_from_type(
                        meta, ref_of(seen), unsafe: read(ty_ptr), analyses, module_name, 0
                    )
            ast.Decl.decl_var as v:
                let ty_ptr = analysis.value_types.get(v.name)
                if ty_ptr != null:
                    collect_generic_layout_from_type(
                        meta, ref_of(seen), unsafe: read(ty_ptr), analyses, module_name, 0
                    )
            ast.Decl.decl_type_alias as ta:
                let ty_ptr = analysis.type_alias_types.get(ta.name)
                if ty_ptr != null:
                    collect_generic_layout_from_type(
                        meta, ref_of(seen), unsafe: read(ty_ptr), analyses, module_name, 0
                    )
            _:
                pass
        i += 1


function append_ptr_uint_local(target: ref[string.String], value: ptr_uint) -> void:
    var temp = string.String.create()
    fmt.append_ptr_uint(ref_of(temp), value)
    target.append(temp.as_str())
    temp.release()


function append_enum_meta(
    meta: ref[string.String],
    module_name: str,
    name: str,
    backing: ptr[ast.TypeRef]?,
    members: span[ast.EnumMember],
) -> void:
    var line = string.String.create()
    line.append("enum ")
    line.append(module_name)
    line.push_byte('.')
    line.append(name)
    let layout = enum_backing_layout(backing)
    line.append(" size=")
    if layout.known:
        append_long(ref_of(line), layout.size)
    else:
        line.append("?")
    line.append(" members=")
    append_ptr_uint_local(ref_of(line), members.len)
    append_meta_line(meta, "abi", line.as_str())
    line.release()

## -- Serialization ----------------------------------------------------------

## The interface digest for an analyzed module: a stable fingerprint of its
## canonical declaration surface, ABI signatures, constants, generic/comptime
## bodies, and computed layouts.  Ordinary runtime function bodies do not
## contribute.
public function compute_interface_digest(
    analysis: analyzer.Analysis,
    analyses: span[analyzer.Analysis],
) -> string.String:
    var scratch = heap.create_region()
    let previous = heap.begin_region(ptr_of(scratch))
    var source = interface_source(analysis.source_file)
    var abi_meta = string.String.create()
    append_metadata(ref_of(abi_meta), analysis, analyses, analysis.module_name)
    var input = string.String.create()
    input.append(source.as_str())
    input.push_byte('\n')
    input.append(abi_meta.as_str())
    let digest = hash_text(input.as_str())
    heap.end_region(previous)
    var result = string.String.from_str(digest.as_str())
    scratch.release_all()
    return result


## Build a `.mti` text from an analyzed module.  `analyses` carries every loaded
## analysis (or interface analysis) so imported struct layouts can be resolved.
public function serialize_interface(
    analysis: analyzer.Analysis,
    module_path: str,
    source_hash: str,
    dependencies: span[InterfaceDependency],
    analyses: span[analyzer.Analysis],
    compiler_identity: str,
    platform: str,
) -> string.String:
    var source = interface_source(analysis.source_file)
    var abi_meta = string.String.create()
    append_metadata(ref_of(abi_meta), analysis, analyses, analysis.module_name)

    var digest_input = string.String.create()
    digest_input.append(source.as_str())
    digest_input.push_byte('\n')
    digest_input.append(abi_meta.as_str())
    var digest = hash_text(digest_input.as_str())
    digest_input.release()

    var buf = string.String.create()
    buf.append(INTERFACE_MAGIC)
    buf.push_byte('\n')
    buf.append("compiler=")
    var compiler_enc = encode_header_value(compiler_identity)
    buf.append(compiler_enc.as_str())
    compiler_enc.release()
    buf.push_byte('\n')
    buf.append("platform=")
    var platform_enc = encode_header_value(platform)
    buf.append(platform_enc.as_str())
    platform_enc.release()
    buf.push_byte('\n')
    buf.append("module=")
    var module_enc = encode_header_value(analysis.module_name)
    buf.append(module_enc.as_str())
    module_enc.release()
    buf.push_byte('\n')
    buf.append("path=")
    var path_enc = encode_header_value(module_path)
    buf.append(path_enc.as_str())
    path_enc.release()
    buf.push_byte('\n')
    buf.append("source=")
    buf.append(source_hash)
    buf.push_byte('\n')
    buf.append("digest=")
    buf.append(digest.as_str())
    buf.push_byte('\n')
    buf.append("kind=")
    buf.append(if analysis.module_kind == ast.ModuleKind.module_raw: "raw" else: "ordinary")
    buf.push_byte('\n')
    var di: ptr_uint = 0
    while di < dependencies.len:
        let dep = unsafe: read(dependencies.data + di)
        buf.append("dep=")
        var name_enc = encode_header_value(dep.module_name.as_str())
        buf.append(name_enc.as_str())
        name_enc.release()
        buf.push_byte(' ')
        buf.append(dep.digest.as_str())
        buf.push_byte(' ')
        buf.append(dep.source_hash.as_str())
        buf.push_byte('\n')
        di += 1
    buf.append(abi_meta.as_str())
    abi_meta.release()
    buf.append(INTERFACE_SOURCE_MARK)
    buf.push_byte('\n')
    buf.append(source.as_str())
    source.release()
    digest.release()
    return buf


## Parse `.mti` text.  Returns none when the header is malformed or the
## `--source--` marker is missing.
public function parse_interface(text: str) -> Option[ParsedInterface]:
    var pos: ptr_uint = 0
    var source_start: ptr_uint = 0
    var found_source = false
    var lines = vec.Vec[str].create()
    defer: lines.release()
    while pos <= text.len:
        var end = pos
        while end < text.len and text.byte_at(end) != 10:
            end += 1
        let line = text.slice(pos, end - pos)
        lines.push(line)
        if line == INTERFACE_SOURCE_MARK:
            source_start = if end < text.len: end + 1 else: end
            found_source = true
            break
        if end >= text.len:
            break
        pos = end + 1
    if not found_source or lines.len() == 0:
        return Option[ParsedInterface].none
    let first = unsafe: read(lines.data + 0)
    if first != INTERFACE_MAGIC:
        return Option[ParsedInterface].none
    var compiler_identity = string.String.from_str("")
    var platform = string.String.from_str("")
    var module_name = string.String.from_str("")
    var path = string.String.from_str("")
    var source_hash = string.String.from_str("")
    var digest = string.String.from_str("")
    var is_raw = false
    var dependencies = vec.Vec[InterfaceDependency].create()
    var metadata = string.String.create()
    var li: ptr_uint = 1
    while li < lines.len():
        let line = unsafe: read(lines.data + li)
        if line == INTERFACE_SOURCE_MARK:
            break
        match line.find_substring("="):
            Option.some as eq:
                let key = line.slice(0, eq.value)
                let value = line.slice(eq.value + 1, line.len - eq.value - 1)
                if key == "compiler":
                    compiler_identity.release()
                    compiler_identity = decode_header_value(value)
                else if key == "platform":
                    platform.release()
                    platform = decode_header_value(value)
                else if key == "module":
                    module_name.release()
                    module_name = decode_header_value(value)
                else if key == "path":
                    path.release()
                    path = decode_header_value(value)
                else if key == "source":
                    source_hash.release()
                    source_hash = string.String.from_str(value)
                else if key == "digest":
                    digest.release()
                    digest = string.String.from_str(value)
                else if key == "kind":
                    is_raw = value == "raw"
                else if key == "dep":
                    let sp = value.find_substring(" ")
                    match sp:
                        Option.some as sp_pos:
                            let dep_name = decode_header_value(value.slice(0, sp_pos.value))
                            let rest = value.slice(sp_pos.value + 1, value.len - sp_pos.value - 1)
                            var dep_digest: string.String
                            var dep_source_hash: string.String
                            match rest.find_substring(" "):
                                Option.some as hash_pos:
                                    dep_digest = string.String.from_str(rest.slice(0, hash_pos.value))
                                    dep_source_hash = string.String.from_str(
                                        rest.slice(hash_pos.value + 1, rest.len - hash_pos.value - 1)
                                    )
                                Option.none:
                                    dep_digest = string.String.from_str(rest)
                                    dep_source_hash = string.String.from_str("")
                            dependencies.push(InterfaceDependency(
                                module_name = dep_name,
                                digest = dep_digest,
                                source_hash = dep_source_hash,
                            ))
                        Option.none:
                            pass
                else if key == "abi" or key == "layout" or key == "field":
                    metadata.append(key)
                    metadata.push_byte('=')
                    metadata.append(value)
                    metadata.push_byte('\n')
            Option.none:
                pass
        li += 1
    if module_name.len == 0 or digest.len == 0:
        compiler_identity.release()
        platform.release()
        module_name.release()
        path.release()
        source_hash.release()
        digest.release()
        dependencies.release()
        metadata.release()
        return Option[ParsedInterface].none
    let source = string.String.from_str(text.slice(source_start, text.len - source_start))
    return Option[ParsedInterface].some(value = ParsedInterface(
        compiler_identity = compiler_identity,
        platform = platform,
        module_name = module_name,
        path = path,
        source_hash = source_hash,
        digest = digest,
        is_raw = is_raw,
        dependencies = dependencies,
        metadata = metadata,
        source = source,
    ))


## Parse an interface's embedded source back into an AST `SourceFile`.
public function parse_interface_source(iface: ParsedInterface) -> ast.SourceFile:
    var parse_errors = vec.Vec[pstate.ParseDiagnostic].create()
    var lex_errors = vec.Vec[token_mod.LexDiagnostic].create()
    defer: parse_errors.release()
    defer: lex_errors.release()
    return parser.parse_source_reporting(iface.source.as_str(), ref_of(parse_errors), ref_of(lex_errors))
