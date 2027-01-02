## Semantic symbol table and declaration facts extracted from a checked
## Snapshot.  This is a read-only view over the compiler's own AST and analysis,
## not a second analyzer.

import std.map as map_mod
import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.inspect.source as inspect_source
import mtc.parser.ast as ast
import mtc.query.snapshot as snapshot_mod
import mtc.strings as strings

public struct Symbol:
    qualified_name: string.String
    module_name: string.String
    name: string.String
    kind: str
    parent: string.String
    owner_type: string.String
    path_rel: string.String
    signature: string.String
    foreign_target: string.String
    doc: string.String
    is_public: bool
    is_external: bool
    is_test: bool
    has_body: bool
    line: ptr_uint
    column: ptr_uint
    start_offset: ptr_uint
    end_offset: ptr_uint
    end_line: ptr_uint
    end_column: ptr_uint
    decl_hash: uint
    attributes_hash: uint
    attribute_count: ptr_uint


extending Symbol:
    public editable function release() -> void:
        this.qualified_name.release()
        this.module_name.release()
        this.name.release()
        this.parent.release()
        this.owner_type.release()
        this.path_rel.release()
        this.signature.release()
        this.foreign_target.release()
        this.doc.release()

public struct Edge:
    ## Container symbol (qualified name), or "" for a module-level construct.
    source: string.String
    ## Target symbol (qualified name), or "" for an unresolved call/receiver.
    target: string.String
    ## "call", "method_call", "value_reference", "type_reference",
    ## "member_access", "construction", "member" (declaration link).
    kind: str
    ## "proven", "possible", "unresolved".
    certainty: str
    reason: str
    module_name: string.String
    path_rel: string.String
    line: ptr_uint
    column: ptr_uint
    start_offset: ptr_uint
    end_offset: ptr_uint


extending Edge:
    public editable function release() -> void:
        this.source.release()
        this.target.release()
        this.module_name.release()
        this.path_rel.release()

public struct ModuleFacts:
    name: string.String
    functions: map_mod.Map[str, ptr_uint]
    types: map_mod.Map[str, ptr_uint]
    values: map_mod.Map[str, ptr_uint]
    ## Import alias -> index into the snapshot's module list.
    imports: map_mod.Map[str, ptr_uint]


extending ModuleFacts:
    public editable function release() -> void:
        this.name.release()
        this.functions.release()
        this.types.release()
        this.values.release()
        this.imports.release()

public struct FactSet:
    symbols: vec.Vec[Symbol]
    edges: vec.Vec[Edge]
    modules: vec.Vec[ModuleFacts]
    modules_by_name: map_mod.Map[str, ptr_uint]
    by_qname: map_mod.Map[str, ptr_uint]
    methods_by_owner: map_mod.Map[str, ptr_uint]
    method_lookup_keys: vec.Vec[string.String]


extending FactSet:
    public editable function release() -> void:
        this.by_qname.release()
        this.methods_by_owner.release()
        var ki: ptr_uint = 0
        while ki < this.method_lookup_keys.len():
            let item = this.method_lookup_keys.get(ki) else:
                break
            unsafe:
                read(item).release()
            ki += 1
        this.method_lookup_keys.release()
        this.modules_by_name.release()
        var mi: ptr_uint = 0
        while mi < this.modules.len():
            let item = this.modules.get(mi) else:
                break
            unsafe:
                read(item).release()
            mi += 1
        this.modules.release()
        var ei: ptr_uint = 0
        while ei < this.edges.len():
            let item = this.edges.get(ei) else:
                break
            unsafe:
                read(item).release()
            ei += 1
        this.edges.release()
        var si: ptr_uint = 0
        while si < this.symbols.len():
            let item = this.symbols.get(si) else:
                break
            unsafe:
                read(item).release()
            si += 1
        this.symbols.release()

    public function symbol_at(index: ptr_uint) -> ptr[Symbol]?:
        return this.symbols.get(index)

    public function edge_at(index: ptr_uint) -> ptr[Edge]?:
        return this.edges.get(index)

    public function find_qname(qualified_name: str) -> Option[ptr_uint]:
        var key = string.String.from_str(qualified_name)
        defer: key.release()
        let found = this.by_qname.get(key.as_str()) else:
            return Option[ptr_uint].none
        return Option[ptr_uint].some(value = unsafe: read(found))

    public function find_module(name: str) -> Option[ptr_uint]:
        var key = string.String.from_str(name)
        defer: key.release()
        let found = this.modules_by_name.get(key.as_str()) else:
            return Option[ptr_uint].none
        return Option[ptr_uint].some(value = unsafe: read(found))

    public function module_at(index: ptr_uint) -> ptr[ModuleFacts]?:
        return this.modules.get(index)


## Render a type reference back to source-like text for signatures.
public function append_type_ref(output: ref[string.String], tref: ast.TypeRef) -> void:
    if tref.is_fn:
        output.append("fn")
        append_callable_type(output, tref)
        return
    if tref.is_proc:
        output.append("proc")
        append_callable_type(output, tref)
        return
    if tref.is_dyn:
        output.append("dyn[")
        append_qname(output, tref.dyn_interface)
        output.append("]")
        if tref.nullable:
            output.push_byte(63)
        return
    if tref.is_tuple:
        output.push_byte(40)
        var ti: ptr_uint = 0
        while ti < tref.arguments.len:
            if ti > 0:
                output.append(", ")
            let argument = unsafe: read(tref.arguments.data + ti)
            if ti < tref.tuple_field_names.len:
                let field_name = unsafe: read(tref.tuple_field_names.data + ti)
                if field_name.len > 0:
                    output.append(field_name)
                    output.append(" = ")
            append_type_ref(output, argument)
            ti += 1
        output.push_byte(41)
        if tref.nullable:
            output.push_byte(63)
        return
    match tref.lifetime:
        Option.some as lifetime:
            output.push_byte(64)
            output.append(lifetime.value)
            output.push_byte(32)
        Option.none:
            pass
    append_qname(output, tref.name)
    if tref.arguments.len > 0:
        output.push_byte(91)
        var ai: ptr_uint = 0
        while ai < tref.arguments.len:
            if ai > 0:
                output.append(", ")
            let argument = unsafe: read(tref.arguments.data + ai)
            append_type_ref(output, argument)
            ai += 1
        output.push_byte(93)
    if tref.nullable:
        output.push_byte(63)


function append_callable_type(output: ref[string.String], tref: ast.TypeRef) -> void:
    output.push_byte(40)
    var pi: ptr_uint = 0
    while pi < tref.fn_params.len:
        if pi > 0:
            output.append(", ")
        let param = unsafe: read(tref.fn_params.data + pi)
        output.append(param.name)
        output.append(": ")
        append_type_ref(output, param.param_type)
        pi += 1
    output.append(") -> ")
    let ret = tref.fn_return
    if ret != null:
        append_type_ref(output, unsafe: read(ret))
    else:
        output.append("void")


public function append_qname(output: ref[string.String], qname: ast.QualifiedName) -> void:
    var i: ptr_uint = 0
    while i < qname.parts.len:
        if i > 0:
            output.push_byte(46)
        output.append(unsafe: read(qname.parts.data + i))
        i += 1


function append_type_params(output: ref[string.String], params: span[ast.TypeParam], lifetimes: span[str]) -> void:
    if params.len == 0 and lifetimes.len == 0:
        return
    output.push_byte(91)
    var first = true
    var i: ptr_uint = 0
    while i < params.len:
        let param = unsafe: read(params.data + i)
        if not first:
            output.append(", ")
        first = false
        output.append(param.name)
        let value_type = param.value_type
        if param.is_value and value_type != null:
            output.append(": ")
            append_type_ref(output, unsafe: read(value_type))
        var ci: ptr_uint = 0
        while ci < param.constraints.len:
            let constraint = unsafe: read(param.constraints.data + ci)
            output.append(": ")
            append_qname(output, constraint.interface_ref)
            ci += 1
        i += 1
    i = 0
    while i < lifetimes.len:
        if not first:
            output.append(", ")
        first = false
        output.push_byte(64)
        output.append(unsafe: read(lifetimes.data + i))
        i += 1
    output.push_byte(93)


function append_params(output: ref[string.String], params: span[ast.Param]) -> void:
    output.push_byte(40)
    var i: ptr_uint = 0
    while i < params.len:
        if i > 0:
            output.append(", ")
        let param = unsafe: read(params.data + i)
        output.append(param.name)
        output.append(": ")
        append_type_ref(output, param.param_type)
        if param.default_value != null:
            output.append(" = ...")
        i += 1
    output.push_byte(41)


function append_foreign_params(output: ref[string.String], params: span[ast.ForeignParam]) -> void:
    output.push_byte(40)
    var i: ptr_uint = 0
    while i < params.len:
        if i > 0:
            output.append(", ")
        let param = unsafe: read(params.data + i)
        output.append(param.name)
        output.append(": ")
        append_type_ref(output, param.param_type)
        i += 1
    output.push_byte(41)


function append_return(output: ref[string.String], ret: ptr[ast.TypeRef]?) -> void:
    output.append(" -> ")
    if ret != null:
        append_type_ref(output, unsafe: read(ret))
    else:
        output.append("void")


function decl_has_attribute(attrs: span[ast.AttributeApplication], wanted: str) -> bool:
    var index: ptr_uint = 0
    while index < attrs.len:
        let attr = unsafe: read(attrs.data + index)
        if attr.name.parts.len > 0:
            let last = unsafe: read(attr.name.parts.data + (attr.name.parts.len - 1))
            if last.equal(wanted):
                return true
        index += 1
    return false


function attribute_hash(
    view: ref[inspect_source.SourceView],
    source: str,
    attrs: span[ast.AttributeApplication],
    decl_line: ptr_uint,
) -> uint:
    if attrs.len == 0:
        return 0
    var first_line = decl_line
    var found = false
    var index: ptr_uint = 0
    while index < attrs.len:
        let attr = unsafe: read(attrs.data + index)
        if attr.line > 0:
            if not found or attr.line < first_line:
                first_line = attr.line
                found = true
        index += 1
    if not found:
        return 0
    let start = inspect_source.line_start_offset(view, first_line)
    let end = inspect_source.line_start_offset(view, decl_line)
    if end <= start:
        return 0
    return uint<-strings.fnv1a_hash(source.slice(start, end - start))


public function qualified_name_for(module_name: str, prefix: str, name: str) -> string.String:
    var result = string.String.create()
    result.append(module_name)
    result.push_byte(46)
    result.append(prefix)
    result.append(name)
    return result


public function type_ref_written_name(tref: ast.TypeRef) -> string.String:
    var result = string.String.create()
    if tref.is_fn:
        result.append("fn")
        return result
    if tref.is_proc:
        result.append("proc")
        return result
    if tref.is_dyn:
        result.append("dyn")
        return result
    if tref.is_tuple:
        result.append("tuple")
        return result
    append_qname(ref_of(result), tref.name)
    if result.len() == 0:
        result.append("type")
    return result


function make_symbol(
    facts: ref[FactSet],
    module_name: str,
    path_rel: str,
    module_is_external: bool,
    qualified: string.String,
    name: str,
    kind: str,
    parent: string.String,
    owner_type: string.String,
    signature: string.String,
    view: ref[inspect_source.SourceView],
    source: str,
    line: ptr_uint,
    column: ptr_uint,
    end_line: ptr_uint,
    attrs: span[ast.AttributeApplication],
    doc: string.String,
    visibility: bool,
    is_test: bool,
    has_body: bool,
) -> ptr_uint:
    let start_offset = inspect_source.position_offset(view, line, column)
    let end_offset = inspect_source.line_end_offset(view, end_line)
    let clamped_end = if end_offset < start_offset: start_offset else: end_offset
    let decl_hash: uint = if clamped_end > start_offset: uint<-strings.fnv1a_hash(source.slice(
        start_offset, clamped_end - start_offset
    )) else: uint<-0
    let end_line_value = inspect_source.offset_line(view, clamped_end)
    let end_column_value = inspect_source.offset_column(view, clamped_end)
    let attr_hash: uint = attribute_hash(view, source, attrs, line)
    facts.symbols.push(Symbol(
        qualified_name = qualified,
        module_name = string.String.from_str(module_name),
        name = string.String.from_str(name),
        kind = kind,
        parent = parent,
        owner_type = owner_type,
        path_rel = string.String.from_str(path_rel),
        signature = signature,
        foreign_target = empty_string(),
        doc = doc,
        is_public = visibility,
        is_external = module_is_external,
        is_test = is_test,
        has_body = has_body,
        line = line,
        column = column,
        start_offset = start_offset,
        end_offset = clamped_end,
        end_line = end_line_value,
        end_column = end_column_value,
        decl_hash = decl_hash,
        attributes_hash = attr_hash,
        attribute_count = attrs.len,
    ))
    return facts.symbols.len() - 1


function empty_string() -> string.String:
    return string.String.create()


function foreign_mapping_target(expr: ptr[ast.Expr]) -> Option[string.String]:
    let node = unsafe: read(expr)
    match node:
        ast.Expr.expr_member_access as item:
            let receiver = unsafe: read(item.receiver)
            match receiver:
                ast.Expr.expr_identifier:
                    return Option[string.String].some(
                        value = string.String.from_str(item.member_name),
                    )
                _:
                    return Option[string.String].none
        ast.Expr.expr_identifier as item:
            return Option[string.String].some(value = string.String.from_str(item.name))
        ast.Expr.expr_call as item:
            return foreign_mapping_target(item.callee)
        ast.Expr.expr_unsafe as item:
            return foreign_mapping_target(item.expression)
        ast.Expr.expr_named as item:
            return foreign_mapping_target(item.value)
        ast.Expr.expr_specialization as item:
            return foreign_mapping_target(item.callee)
        _:
            return Option[string.String].none


function set_symbol_foreign_target(
    facts: ref[FactSet], index: ptr_uint, target: Option[string.String],
) -> void:
    match target:
        Option.some as name:
            let sym_ptr = symbol_ptr_at(facts, index)
            var sym = unsafe: read(sym_ptr)
            sym.foreign_target.release()
            sym.foreign_target = name.value
            unsafe:
                read(sym_ptr) = sym
        Option.none:
            pass


function symbol_visibility_for(decl: ast.Decl) -> bool:
    match decl:
        ast.Decl.decl_function as item:
            return item.visibility
        ast.Decl.decl_struct as item:
            return item.visibility
        ast.Decl.decl_union as item:
            return item.visibility
        ast.Decl.decl_enum as item:
            return item.visibility
        ast.Decl.decl_flags as item:
            return item.visibility
        ast.Decl.decl_variant as item:
            return item.visibility
        ast.Decl.decl_opaque as item:
            return item.visibility
        ast.Decl.decl_type_alias as item:
            return item.visibility
        ast.Decl.decl_interface as item:
            return item.visibility
        ast.Decl.decl_attribute as item:
            return item.visibility
        ast.Decl.decl_event as item:
            return item.visibility
        ast.Decl.decl_const as item:
            return item.visibility
        ast.Decl.decl_var as item:
            return item.visibility
        ast.Decl.decl_foreign_function as item:
            return item.visibility
        _:
            return true


function add_visibility_prefix(output: ref[string.String], visible: bool) -> void:
    if visible:
        output.append("public ")


function symbol_ptr_at(facts: ref[FactSet], index: ptr_uint) -> ptr[Symbol]:
    let found = facts.symbols.get(index) else:
        fatal(c"query.symbols missing symbol")
    return found


## Build one top-level or nested declaration's symbol and recurse into fields /
## members / nested declarations.  Extending-block methods are added in a
## separate pass after every module's type table exists.
function build_decl_symbols(
    facts: ref[FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    mf: ref[ModuleFacts],
    module_index: ptr_uint,
    module_name: str,
    path_rel: str,
    module_external: bool,
    view: ref[inspect_source.SourceView],
    source: str,
    decl: ast.Decl,
    prefix: str,
) -> void:
    match decl:
        ast.Decl.decl_function as item:
            var qualified = qualified_name_for(module_name, prefix, item.name)
            var sig = string.String.create()
            add_visibility_prefix(ref_of(sig), item.visibility)
            if item.is_async:
                sig.append("async ")
            if item.is_const:
                sig.append("const ")
            sig.append("function ")
            sig.append(item.name)
            append_type_params(ref_of(sig), item.type_params, span[str]())
            append_params(ref_of(sig), item.method_params)
            append_return(ref_of(sig), item.return_type)
            var parent = empty_string()
            var owner = empty_string()
            if prefix.len > 0:
                var p = qualified_name_for(module_name, "", prefix.slice(0, prefix.len - 1))
                parent.release()
                parent = p
            var doc = inspect_source.doc_comment(view, item.line)
            let idx = make_symbol(
                facts, module_name, path_rel, module_external, qualified, item.name, "function",
                parent, owner, sig, view, source, item.line, item.column,
                inspect_source.block_end_line(view, item.line), item.attributes, doc,
                item.visibility, decl_has_attribute(item.attributes, "test"), item.body != null,
            )
            if prefix.len == 0:
                mf.functions.set(unsafe: read(symbol_ptr_at(facts, idx)).name.as_str(), idx)
            else:
                # Nested function (struct event method) is addressable by its
                # qualified name through the global table only.
                pass
        ast.Decl.decl_extern_function as item:
            var qualified = qualified_name_for(module_name, prefix, item.name)
            var sig = string.String.create()
            sig.append("external function ")
            sig.append(item.name)
            append_type_params(ref_of(sig), item.type_params, span[str]())
            append_foreign_params(ref_of(sig), item.extern_params)
            append_return(ref_of(sig), item.return_type)
            let parent = empty_string()
            let owner = empty_string()
            var doc = inspect_source.doc_comment(view, item.line)
            let idx = make_symbol(
                facts, module_name, path_rel, module_external, qualified, item.name, "function",
                parent, owner, sig, view, source, item.line, 1,
                inspect_source.block_end_line(view, item.line), item.attrs, doc,
                true, false, false,
            )
            if item.mapping != null:
                let mapping_ptr = unsafe: ptr[ast.Expr]<-item.mapping
                set_symbol_foreign_target(
                    ref_of(facts), idx, foreign_mapping_target(mapping_ptr),
                )
            if prefix.len == 0:
                mf.functions.set(unsafe: read(symbol_ptr_at(facts, idx)).name.as_str(), idx)
        ast.Decl.decl_foreign_function as item:
            var qualified = qualified_name_for(module_name, prefix, item.name)
            var sig = string.String.create()
            add_visibility_prefix(ref_of(sig), item.visibility)
            sig.append("external function ")
            sig.append(item.name)
            append_type_params(ref_of(sig), item.type_params, span[str]())
            append_foreign_params(ref_of(sig), item.foreign_params)
            append_return(ref_of(sig), item.return_type)
            let parent = empty_string()
            let owner = empty_string()
            var doc = inspect_source.doc_comment(view, item.line)
            let idx = make_symbol(
                facts, module_name, path_rel, module_external, qualified, item.name, "function",
                parent, owner, sig, view, source, item.line, 1,
                inspect_source.block_end_line(view, item.line), item.attrs, doc,
                item.visibility, false, false,
            )
            set_symbol_foreign_target(
                ref_of(facts), idx, foreign_mapping_target(item.mapping),
            )
            if prefix.len == 0:
                mf.functions.set(unsafe: read(symbol_ptr_at(facts, idx)).name.as_str(), idx)
        ast.Decl.decl_struct as item:
            build_type_symbol(
                ref_of(facts), ref_of(snapshot), ref_of(mf), module_index, module_name, path_rel,
                module_external, ref_of(view), source, item.name, "struct", item.type_params,
                item.lifetime_params, item.struct_attrs, item.visibility, item.line, item.column,
                item.packed, item.alignment, item.impl_list, item.struct_fields,
                item.nested_types, item.struct_events, prefix,
            )
        ast.Decl.decl_union as item:
            build_type_symbol(
                ref_of(facts), ref_of(snapshot), ref_of(mf), module_index, module_name, path_rel,
                module_external, ref_of(view), source, item.name, "union", span[ast.TypeParam](),
                span[str](), item.union_attrs, item.visibility, item.line, item.column,
                false, 0, span[ast.QualifiedName](), item.union_fields,
                span[ast.Decl](), span[ast.Decl](), prefix,
            )
        ast.Decl.decl_enum as item:
            build_enum_symbol(
                ref_of(facts), ref_of(mf), module_name, path_rel, module_external,
                ref_of(view), source, item.name, "enum", item.backing_type,
                item.enum_members, item.visibility, item.enum_attrs, item.line,
                item.column, prefix,
            )
        ast.Decl.decl_flags as item:
            build_enum_symbol(
                ref_of(facts), ref_of(mf), module_name, path_rel, module_external,
                ref_of(view), source, item.name, "flags", item.backing_type,
                item.flags_members, item.visibility, item.flags_attrs, item.line,
                item.column, prefix,
            )
        ast.Decl.decl_variant as item:
            build_variant_symbol(
                ref_of(facts), ref_of(mf), module_name, path_rel, module_external,
                ref_of(view), source, item.name, item.type_params, item.variant_arms,
                item.visibility, item.variant_attrs, item.line, item.column, prefix,
            )
        ast.Decl.decl_opaque as item:
            var qualified = qualified_name_for(module_name, prefix, item.name)
            var sig = string.String.create()
            add_visibility_prefix(ref_of(sig), item.visibility)
            sig.append("opaque ")
            sig.append(item.name)
            if item.c_name.is_some():
                match item.c_name:
                    Option.some as cname:
                        sig.append(" c_name = ")
                        sig.append(cname.value)
                    Option.none:
                        pass
            if item.opaque_implements.len > 0:
                sig.append(" implements ")
                append_qnames(ref_of(sig), item.opaque_implements)
            var parent = empty_string()
            var owner = empty_string()
            var doc = inspect_source.doc_comment(view, item.line)
            let idx = make_symbol(
                facts, module_name, path_rel, module_external, qualified, item.name, "opaque",
                parent, owner, sig, view, source, item.line, item.column,
                inspect_source.block_end_line(view, item.line), span[ast.AttributeApplication](),
                doc, item.visibility, false, false,
            )
            register_type_symbol(ref_of(mf), ref_of(facts), idx, prefix)
        ast.Decl.decl_type_alias as item:
            var qualified = qualified_name_for(module_name, prefix, item.name)
            var sig = string.String.create()
            add_visibility_prefix(ref_of(sig), item.visibility)
            sig.append("type ")
            sig.append(item.name)
            sig.append(" = ")
            append_type_ref(ref_of(sig), unsafe: read(item.target))
            let parent = empty_string()
            let owner = empty_string()
            var doc = inspect_source.doc_comment(view, item.line)
            let idx = make_symbol(
                facts, module_name, path_rel, module_external, qualified, item.name, "type_alias",
                parent, owner, sig, view, source, item.line, item.column, item.line,
                span[ast.AttributeApplication](), doc, item.visibility, false, false,
            )
            register_type_symbol(ref_of(mf), ref_of(facts), idx, prefix)
        ast.Decl.decl_interface as item:
            build_interface_symbol(
                ref_of(facts), ref_of(mf), module_name, path_rel, module_external,
                ref_of(view), source, item.name, item.type_params, item.interface_methods,
                item.visibility, item.line, item.column, prefix,
            )
        ast.Decl.decl_attribute as item:
            var qualified = qualified_name_for(module_name, prefix, item.name)
            var sig = string.String.create()
            add_visibility_prefix(ref_of(sig), item.visibility)
            sig.append("attribute[")
            var ti: ptr_uint = 0
            while ti < item.targets.len:
                if ti > 0:
                    sig.append(", ")
                sig.append(unsafe: read(item.targets.data + ti))
                ti += 1
            sig.append("] ")
            sig.append(item.name)
            append_params(ref_of(sig), item.attr_params)
            let parent = empty_string()
            let owner = empty_string()
            var doc = inspect_source.doc_comment(view, item.line)
            let idx = make_symbol(
                facts, module_name, path_rel, module_external, qualified, item.name, "attribute",
                parent, owner, sig, view, source, item.line, item.column, item.line,
                span[ast.AttributeApplication](), doc, item.visibility, false, false,
            )
            if prefix.len == 0:
                mf.values.set(unsafe: read(symbol_ptr_at(facts, idx)).name.as_str(), idx)
        ast.Decl.decl_event as item:
            var qualified = qualified_name_for(module_name, prefix, item.name)
            var sig = string.String.create()
            add_visibility_prefix(ref_of(sig), item.visibility)
            sig.append("event ")
            sig.append(item.name)
            sig.append(" capacity=")
            var cap = string.String.create()
            defer: cap.release()
            append_uint_text(ref_of(cap), ptr_uint<-item.capacity)
            sig.append(cap.as_str())
            let event_payload = item.payload_type
            if event_payload != null:
                sig.append(" payload=")
                append_type_ref(ref_of(sig), unsafe: read(event_payload))
            var parent = empty_string()
            var owner = empty_string()
            if prefix.len > 0:
                parent.release()
                parent = qualified_name_for(module_name, "", prefix.slice(0, prefix.len - 1))
            var doc = inspect_source.doc_comment(view, item.line)
            let idx = make_symbol(
                facts, module_name, path_rel, module_external, qualified, item.name, "event",
                parent, owner, sig, view, source, item.line, item.column, item.line,
                item.attrs, doc, item.visibility, false, false,
            )
            if prefix.len == 0:
                mf.values.set(unsafe: read(symbol_ptr_at(facts, idx)).name.as_str(), idx)
        ast.Decl.decl_const as item:
            var qualified = qualified_name_for(module_name, prefix, item.name)
            var sig = string.String.create()
            add_visibility_prefix(ref_of(sig), item.visibility)
            sig.append("const ")
            sig.append(item.name)
            sig.append(": ")
            append_type_ref(ref_of(sig), unsafe: read(item.const_type))
            var parent = empty_string()
            let owner = empty_string()
            if prefix.len > 0:
                parent.release()
                parent = qualified_name_for(module_name, "", prefix.slice(0, prefix.len - 1))
            var end_line = if item.block_body != null: inspect_source.block_end_line(view, item.line) else: item.line
            var doc = inspect_source.doc_comment(view, item.line)
            let idx = make_symbol(
                facts, module_name, path_rel, module_external, qualified, item.name, "const",
                parent, owner, sig, view, source, item.line, item.column, end_line,
                item.attributes, doc, item.visibility, false, item.block_body != null,
            )
            if prefix.len == 0:
                mf.values.set(unsafe: read(symbol_ptr_at(facts, idx)).name.as_str(), idx)
        ast.Decl.decl_var as item:
            var qualified = qualified_name_for(module_name, prefix, item.name)
            var sig = string.String.create()
            add_visibility_prefix(ref_of(sig), item.visibility)
            if item.is_external:
                sig.append("external ")
            sig.append("var ")
            sig.append(item.name)
            let var_type_opt = item.var_type
            if var_type_opt != null:
                sig.append(": ")
                append_type_ref(ref_of(sig), unsafe: read(var_type_opt))
            var parent = empty_string()
            let owner = empty_string()
            if prefix.len > 0:
                parent.release()
                parent = qualified_name_for(module_name, "", prefix.slice(0, prefix.len - 1))
            var doc = inspect_source.doc_comment(view, item.line)
            let idx = make_symbol(
                facts, module_name, path_rel, module_external, qualified, item.name, "var",
                parent, owner, sig, view, source, item.line, item.column, item.line,
                item.attributes, doc, item.visibility, false, false,
            )
            if prefix.len == 0:
                mf.values.set(unsafe: read(symbol_ptr_at(facts, idx)).name.as_str(), idx)
        ast.Decl.decl_extending_block:
            pass
        _:
            pass


function append_qnames(output: ref[string.String], names: span[ast.QualifiedName]) -> void:
    var i: ptr_uint = 0
    while i < names.len:
        if i > 0:
            output.append(", ")
        append_qname(output, unsafe: read(names.data + i))
        i += 1


function register_type_symbol(mf: ref[ModuleFacts], facts: ref[FactSet], idx: ptr_uint, prefix: str) -> void:
    if prefix.len > 0:
        return
    let sym_ptr = facts.symbols.get(idx) else:
        return
    let sym = unsafe: read(sym_ptr)
    mf.types.set(sym.name.as_str(), idx)


function append_uint_text(output: ref[string.String], value: ptr_uint) -> void:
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


function build_type_symbol(
    facts: ref[FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    mf: ref[ModuleFacts],
    module_index: ptr_uint,
    module_name: str,
    path_rel: str,
    module_external: bool,
    view: ref[inspect_source.SourceView],
    source: str,
    name: str,
    kind: str,
    type_params: span[ast.TypeParam],
    lifetime_params: span[str],
    attrs: span[ast.AttributeApplication],
    visibility: bool,
    line: ptr_uint,
    column: ptr_uint,
    packed: bool,
    alignment: int,
    impl_list: span[ast.QualifiedName],
    fields: span[ast.Field],
    nested_types: span[ast.Decl],
    struct_events: span[ast.Decl],
    prefix: str,
) -> void:
    let qualified = qualified_name_for(module_name, prefix, name)
    var sig = string.String.create()
    add_visibility_prefix(ref_of(sig), visibility)
    sig.append(kind)
    sig.append(" ")
    sig.append(name)
    append_type_params(ref_of(sig), type_params, lifetime_params)
    if packed:
        sig.append(" packed")
    if alignment != 0:
        sig.append(" align=")
        append_uint_text(ref_of(sig), ptr_uint<-alignment)
    if impl_list.len > 0:
        sig.append(" implements ")
        append_qnames(ref_of(sig), impl_list)
    let parent = empty_string()
    let owner = empty_string()
    let end_line = inspect_source.block_end_line(view, line)
    var doc = inspect_source.doc_comment(view, line)
    let idx = make_symbol(
        facts, module_name, path_rel, module_external, qualified, name, kind,
        parent, owner, sig, view, source, line, column, end_line, attrs, doc,
        visibility, false, true,
    )
    register_type_symbol(ref_of(mf), ref_of(facts), idx, prefix)
    let owner_qname = unsafe: read(symbol_ptr_at(facts, idx))
    var nested_prefix_buf = string.String.create()
    defer: nested_prefix_buf.release()
    nested_prefix_buf.append(prefix)
    nested_prefix_buf.append(name)
    nested_prefix_buf.push_byte(46)
    let nested_prefix = nested_prefix_buf.as_str()
    var field_index: ptr_uint = 0
    while field_index < fields.len:
        let field = unsafe: read(fields.data + field_index)
        let fq = qualified_name_for(module_name, nested_prefix, field.name)
        var fsig = string.String.create()
        add_visibility_prefix(ref_of(fsig), field.visibility)
        fsig.append("field ")
        fsig.append(field.name)
        fsig.append(": ")
        append_type_ref(ref_of(fsig), field.field_type)
        let fparent = string.String.from_str(owner_qname.qualified_name.as_str())
        let fowner = string.String.from_str(owner_qname.qualified_name.as_str())
        var fdoc = inspect_source.doc_comment(view, field.line)
        let fidx = make_symbol(
            facts, module_name, path_rel, module_external, fq, field.name, "field",
            fparent, fowner, fsig, view, source, field.line, field.column, field.line,
            field.attributes, fdoc, field.visibility, false, false,
        )
        let field_sym = unsafe: read(symbol_ptr_at(facts, fidx))
        facts.edges.push(Edge(
            source = string.String.from_str(owner_qname.qualified_name.as_str()),
            target = string.String.from_str(field_sym.qualified_name.as_str()),
            kind = "member",
            certainty = "proven",
            reason = "declared-field",
            module_name = string.String.from_str(module_name),
            path_rel = string.String.from_str(path_rel),
            line = field.line,
            column = field.column,
            start_offset = field_sym.start_offset,
            end_offset = field_sym.end_offset,
        ))
        field_index += 1
    var nested_index: ptr_uint = 0
    while nested_index < nested_types.len:
        let nested = unsafe: read(nested_types.data + nested_index)
        build_decl_symbols(
            ref_of(facts), ref_of(snapshot), ref_of(mf), module_index, module_name, path_rel,
            module_external, ref_of(view), source, nested, nested_prefix,
        )
        nested_index += 1
    var event_index: ptr_uint = 0
    while event_index < struct_events.len:
        let event_decl = unsafe: read(struct_events.data + event_index)
        build_decl_symbols(
            ref_of(facts), ref_of(snapshot), ref_of(mf), module_index, module_name, path_rel,
            module_external, ref_of(view), source, event_decl, nested_prefix,
        )
        event_index += 1


function build_enum_symbol(
    facts: ref[FactSet],
    mf: ref[ModuleFacts],
    module_name: str,
    path_rel: str,
    module_external: bool,
    view: ref[inspect_source.SourceView],
    source: str,
    name: str,
    kind: str,
    backing_opt: ptr[ast.TypeRef]?,
    members: span[ast.EnumMember],
    visibility: bool,
    attrs: span[ast.AttributeApplication],
    line: ptr_uint,
    column: ptr_uint,
    prefix: str,
) -> void:
    let qualified = qualified_name_for(module_name, prefix, name)
    var sig = string.String.create()
    add_visibility_prefix(ref_of(sig), visibility)
    sig.append(kind)
    sig.append(" ")
    sig.append(name)
    if backing_opt != null:
        sig.append(": ")
        append_type_ref(ref_of(sig), unsafe: read(backing_opt))
    let parent = empty_string()
    let owner = empty_string()
    let end_line = inspect_source.block_end_line(view, line)
    var doc = inspect_source.doc_comment(view, line)
    let idx = make_symbol(
        facts, module_name, path_rel, module_external, qualified, name, kind,
        parent, owner, sig, view, source, line, column, end_line, attrs, doc,
        visibility, false, true,
    )
    register_type_symbol(ref_of(mf), ref_of(facts), idx, prefix)
    let owner_sym = unsafe: read(symbol_ptr_at(facts, idx))
    let owner_q = owner_sym.qualified_name.as_str()
    var member_prefix = string.String.create()
    defer: member_prefix.release()
    member_prefix.append(prefix)
    member_prefix.append(name)
    member_prefix.push_byte(46)
    var member_index: ptr_uint = 0
    while member_index < members.len:
        let member = unsafe: read(members.data + member_index)
        let mq = qualified_name_for(module_name, member_prefix.as_str(), member.name)
        var msig = string.String.create()
        msig.append(member.name)
        let mparent = string.String.from_str(owner_q)
        let mowner = string.String.from_str(owner_q)
        var mdoc = inspect_source.doc_comment(view, member.line)
        let midx = make_symbol(
            facts, module_name, path_rel, module_external, mq, member.name,
            if kind == "enum": "enum_member" else: "flags_member",
            mparent, mowner, msig, view, source, member.line, member.column, member.line,
            span[ast.AttributeApplication](), mdoc, true, false, false,
        )
        let msym = unsafe: read(symbol_ptr_at(facts, midx))
        facts.edges.push(Edge(
            source = string.String.from_str(owner_q),
            target = string.String.from_str(msym.qualified_name.as_str()),
            kind = "member",
            certainty = "proven",
            reason = "declared-member",
            module_name = string.String.from_str(module_name),
            path_rel = string.String.from_str(path_rel),
            line = member.line,
            column = member.column,
            start_offset = msym.start_offset,
            end_offset = msym.end_offset,
        ))
        member_index += 1


function build_variant_symbol(
    facts: ref[FactSet],
    mf: ref[ModuleFacts],
    module_name: str,
    path_rel: str,
    module_external: bool,
    view: ref[inspect_source.SourceView],
    source: str,
    name: str,
    type_params: span[ast.TypeParam],
    arms: span[ast.VariantArm],
    visibility: bool,
    attrs: span[ast.AttributeApplication],
    line: ptr_uint,
    column: ptr_uint,
    prefix: str,
) -> void:
    let qualified = qualified_name_for(module_name, prefix, name)
    var sig = string.String.create()
    add_visibility_prefix(ref_of(sig), visibility)
    sig.append("variant ")
    sig.append(name)
    append_type_params(ref_of(sig), type_params, span[str]())
    let parent = empty_string()
    let owner = empty_string()
    let end_line = inspect_source.block_end_line(view, line)
    var doc = inspect_source.doc_comment(view, line)
    let idx = make_symbol(
        facts, module_name, path_rel, module_external, qualified, name, "variant",
        parent, owner, sig, view, source, line, column, end_line, attrs, doc,
        visibility, false, true,
    )
    register_type_symbol(ref_of(mf), ref_of(facts), idx, prefix)
    let owner_sym = unsafe: read(symbol_ptr_at(facts, idx))
    let owner_q = owner_sym.qualified_name.as_str()
    var arm_prefix = string.String.create()
    defer: arm_prefix.release()
    arm_prefix.append(prefix)
    arm_prefix.append(name)
    arm_prefix.push_byte(46)
    var payload_prefix = string.String.create()
    defer: payload_prefix.release()
    payload_prefix.append(arm_prefix.as_str())
    var search_line = line + 1
    var arm_index: ptr_uint = 0
    while arm_index < arms.len:
        let arm = unsafe: read(arms.data + arm_index)
        var arm_line = find_arm_line(ref_of(view), search_line, end_line, arm.name)
        if arm_line == 0:
            arm_line = line
        else:
            search_line = arm_line + 1
        let aq = qualified_name_for(module_name, arm_prefix.as_str(), arm.name)
        var asig = string.String.create()
        asig.append("arm ")
        asig.append(arm.name)
        asig.append("(")
        var fi: ptr_uint = 0
        while fi < arm.arm_fields.len:
            if fi > 0:
                asig.append(", ")
            let pf = unsafe: read(arm.arm_fields.data + fi)
            asig.append(pf.name)
            asig.append(": ")
            append_type_ref(ref_of(asig), pf.field_type)
            fi += 1
        asig.append(")")
        let aparent = string.String.from_str(owner_q)
        let aowner = string.String.from_str(owner_q)
        let leading = inspect_source.leading_spaces(inspect_source.line_text(ref_of(view), arm_line)) + 1
        var adoc = inspect_source.doc_comment(ref_of(view), arm_line)
        let aidx = make_symbol(
            facts, module_name, path_rel, module_external, aq, arm.name, "variant_arm",
            aparent, aowner, asig, ref_of(view), source, arm_line, leading, arm_line,
            span[ast.AttributeApplication](), adoc, true, false, false,
        )
        let asym = unsafe: read(symbol_ptr_at(facts, aidx))
        facts.edges.push(Edge(
            source = string.String.from_str(owner_q),
            target = string.String.from_str(asym.qualified_name.as_str()),
            kind = "member",
            certainty = "proven",
            reason = "declared-arm",
            module_name = string.String.from_str(module_name),
            path_rel = string.String.from_str(path_rel),
            line = arm_line,
            column = leading,
            start_offset = asym.start_offset,
            end_offset = asym.end_offset,
        ))
        payload_prefix.clear()
        payload_prefix.append(arm_prefix.as_str())
        payload_prefix.append(arm.name)
        payload_prefix.push_byte(46)
        var pfi: ptr_uint = 0
        while pfi < arm.arm_fields.len:
            let pf = unsafe: read(arm.arm_fields.data + pfi)
            let pq = qualified_name_for(module_name, payload_prefix.as_str(), pf.name)
            var psig = string.String.create()
            add_visibility_prefix(ref_of(psig), pf.visibility)
            psig.append("field ")
            psig.append(pf.name)
            psig.append(": ")
            append_type_ref(ref_of(psig), pf.field_type)
            let pparent = string.String.from_str(asym.qualified_name.as_str())
            let powner = string.String.from_str(owner_q)
            var pdoc = inspect_source.doc_comment(ref_of(view), pf.line)
            let pidx = make_symbol(
                facts, module_name, path_rel, module_external, pq, pf.name, "field",
                pparent, powner, psig, ref_of(view), source, pf.line, pf.column, pf.line,
                pf.attributes, pdoc, pf.visibility, false, false,
            )
            let psym = unsafe: read(symbol_ptr_at(facts, pidx))
            pfi += 1
        arm_index += 1


function find_arm_line(
    view: ref[inspect_source.SourceView],
    start_line: ptr_uint,
    end_line: ptr_uint,
    arm_name: str,
) -> ptr_uint:
    var line = start_line
    while line <= end_line:
        let text = inspect_source.line_text(view, line)
        let trimmed = text.trim_ascii_whitespace()
        if trimmed.len > 0 and trimmed.byte_at(0) != 35 and trimmed.starts_with(arm_name):
            if trimmed.len == arm_name.len:
                return line
            let next = trimmed.byte_at(arm_name.len)
            if next == 40 or next == 32 or next == 9 or next == 58:
                return line
        line += 1
    return 0


function build_interface_symbol(
    facts: ref[FactSet],
    mf: ref[ModuleFacts],
    module_name: str,
    path_rel: str,
    module_external: bool,
    view: ref[inspect_source.SourceView],
    source: str,
    iface_name: str,
    type_params: span[ast.TypeParam],
    interface_methods: span[ast.InterfaceMethod],
    visibility: bool,
    line: ptr_uint,
    column: ptr_uint,
    prefix: str,
) -> void:
    let qualified = qualified_name_for(module_name, prefix, iface_name)
    var sig = string.String.create()
    add_visibility_prefix(ref_of(sig), visibility)
    sig.append("interface ")
    sig.append(iface_name)
    append_type_params(ref_of(sig), type_params, span[str]())
    let parent = empty_string()
    let owner = empty_string()
    let end_line = inspect_source.block_end_line(view, line)
    var doc = inspect_source.doc_comment(view, line)
    let idx = make_symbol(
        facts, module_name, path_rel, module_external, qualified, iface_name, "interface",
        parent, owner, sig, view, source, line, column, end_line,
        span[ast.AttributeApplication](), doc, visibility, false, true,
    )
    register_type_symbol(ref_of(mf), ref_of(facts), idx, prefix)
    let owner_sym = unsafe: read(symbol_ptr_at(facts, idx))
    let owner_q = owner_sym.qualified_name.as_str()
    var method_prefix = string.String.create()
    defer: method_prefix.release()
    method_prefix.append(prefix)
    method_prefix.append(iface_name)
    method_prefix.push_byte(46)
    var method_index: ptr_uint = 0
    while method_index < interface_methods.len:
        let method = unsafe: read(interface_methods.data + method_index)
        let mq = qualified_name_for(module_name, method_prefix.as_str(), method.name)
        var msig = string.String.create()
        msig.append("method ")
        msig.append(method.name)
        append_params(ref_of(msig), method.method_params)
        append_return(ref_of(msig), method.return_type)
        let mparent = string.String.from_str(owner_q)
        let mowner = string.String.from_str(owner_q)
        var mdoc = inspect_source.doc_comment(view, method.line)
        let midx = make_symbol(
            facts, module_name, path_rel, module_external, mq, method.name,
            "interface_method", mparent, mowner, msig, view, source,
            method.line, method.column, inspect_source.block_end_line(view, method.line),
            method.attributes, mdoc, true, false, false,
        )
        let msym = unsafe: read(symbol_ptr_at(facts, midx))
        facts.edges.push(Edge(
            source = string.String.from_str(owner_q),
            target = string.String.from_str(msym.qualified_name.as_str()),
            kind = "member",
            certainty = "proven",
            reason = "interface-method",
            module_name = string.String.from_str(module_name),
            path_rel = string.String.from_str(path_rel),
            line = method.line,
            column = method.column,
            start_offset = msym.start_offset,
            end_offset = msym.end_offset,
        ))
        method_index += 1


function find_type_in_module(facts: ref[FactSet], module_index: ptr_uint, name: str) -> Option[string.String]:
    let mf_ptr = facts.modules.get(module_index) else:
        return Option[string.String].none
    let found = unsafe: read(mf_ptr).types.get(name) else:
        return Option[string.String].none
    let sym_idx = unsafe: read(found)
    let sym = facts.symbols.get(sym_idx) else:
        return Option[string.String].none
    return Option[string.String].some(value = string.String.from_str(unsafe: read(sym).qualified_name.as_str()))


function resolve_extending_owner(
    facts: ref[FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    mf: ref[ModuleFacts],
    module_index: ptr_uint,
    module_name: str,
    tref: ast.TypeRef,
) -> string.String:
    var written = type_ref_written_name(tref)
    defer: written.release()
    if tref.name.parts.len == 1:
        let target_name = unsafe: read(tref.name.parts.data + 0)
        match find_type_in_module(facts, module_index, target_name):
            Option.some as found:
                return found.value
            Option.none:
                return string.String.from_str(written.as_str())
    if tref.name.parts.len >= 2:
        let alias = unsafe: read(tref.name.parts.data + 0)
        let found_alias = mf.imports.get(alias)
        if found_alias != null:
            let target_module_index = unsafe: read(found_alias)
            var member = string.String.create()
            defer: member.release()
            var pi: ptr_uint = 1
            while pi < tref.name.parts.len:
                if pi > 1:
                    member.push_byte(46)
                member.append(unsafe: read(tref.name.parts.data + pi))
                pi += 1
            match find_type_in_module(facts, target_module_index, member.as_str()):
                Option.some as found:
                    return found.value
                Option.none:
                    let target_module = snapshot.modules.get(target_module_index) else:
                        return string.String.from_str(written.as_str())
                    var result = string.String.create()
                    result.append(unsafe: read(target_module).name)
                    result.push_byte(46)
                    result.append(member.as_str())
                    return result
    return string.String.from_str(written.as_str())


function add_extending_methods(
    facts: ref[FactSet],
    snapshot: ref[snapshot_mod.Snapshot],
    module_index: ptr_uint,
    module_name: str,
    path_rel: str,
    module_external: bool,
    view: ref[inspect_source.SourceView],
    source: str,
    file: ast.SourceFile,
) -> void:
    let mf_ptr = facts.modules.get(module_index) else:
        return
    var decl_index: ptr_uint = 0
    while decl_index < file.declarations.len:
        let decl = unsafe: read(file.declarations.data + decl_index)
        decl_index += 1
        match decl:
            ast.Decl.decl_extending_block as ext:
                var target_written = type_ref_written_name(unsafe: read(ext.type_name))
                defer: target_written.release()
                var method_prefix = string.String.create()
                defer: method_prefix.release()
                method_prefix.append(target_written.as_str())
                method_prefix.push_byte(46)
                let parent = qualified_name_for(module_name, "", target_written.as_str())
                var owner = resolve_extending_owner(
                    ref_of(facts), ref_of(snapshot), ref_of(unsafe: read(mf_ptr)), module_index,
                    module_name, unsafe: read(ext.type_name),
                )
                var method_index: ptr_uint = 0
                while method_index < ext.methods.len:
                    let method = unsafe: read(ext.methods.data + method_index)
                    let mq = qualified_name_for(module_name, method_prefix.as_str(), method.name)
                    var sig = string.String.create()
                    add_visibility_prefix(ref_of(sig), method.visibility)
                    if method.is_async:
                        sig.append("async ")
                    if method.is_const:
                        sig.append("const ")
                    match method.method_kind:
                        ast.MethodKind.mk_editable:
                            sig.append("editable method ")
                        ast.MethodKind.mk_static:
                            sig.append("static method ")
                        _:
                            sig.append("method ")
                    sig.append(method.name)
                    append_type_params(ref_of(sig), method.type_params, span[str]())
                    append_params(ref_of(sig), method.method_params)
                    append_return(ref_of(sig), method.return_type)
                    let mparent = string.String.from_str(parent.as_str())
                    let mowner = string.String.from_str(owner.as_str())
                    var mdoc = inspect_source.doc_comment(view, method.line)
                    let midx = make_symbol(
                        facts, module_name, path_rel, module_external, mq, method.name,
                        "method", mparent, mowner, sig, view, source, method.line,
                        method.column, inspect_source.block_end_line(view, method.line),
                        method.attributes, mdoc, method.visibility,
                        decl_has_attribute(method.attributes, "test"), true,
                    )
                    if owner.len() > 0:
                        match facts.find_qname(owner.as_str()):
                            Option.some as owner_idx:
                                let owner_sym = unsafe: read(symbol_ptr_at(facts, owner_idx.value))
                                let method_sym = unsafe: read(symbol_ptr_at(facts, midx))
                                facts.edges.push(Edge(
                                    source = string.String.from_str(owner_sym.qualified_name.as_str()),
                                    target = string.String.from_str(method_sym.qualified_name.as_str()),
                                    kind = "member",
                                    certainty = "proven",
                                    reason = "extending-method",
                                    module_name = string.String.from_str(module_name),
                                    path_rel = string.String.from_str(path_rel),
                                    line = method.line,
                                    column = method.column,
                                    start_offset = method_sym.start_offset,
                                    end_offset = method_sym.end_offset,
                                ))
                            Option.none:
                                pass
                    method_index += 1
                owner.release()
            _:
                pass


function populate_module_imports(
    snapshot: ref[snapshot_mod.Snapshot],
    facts: ref[FactSet],
    module_index: ptr_uint,
    file: ast.SourceFile,
    mf: ref[ModuleFacts],
) -> void:
    var index: ptr_uint = 0
    while index < file.imports.len:
        let decl = unsafe: read(file.imports.data + index)
        index += 1
        match decl:
            ast.Decl.decl_import as imported:
                var alias = ""
                match imported.alias_name:
                    Option.some as named:
                        alias = named.value
                    Option.none:
                        if imported.path.parts.len == 0:
                            continue
                        alias = unsafe: read(imported.path.parts.data + (imported.path.parts.len - 1))
                var target = string.String.create()
                defer: target.release()
                var pi: ptr_uint = 0
                while pi < imported.path.parts.len:
                    if pi > 0:
                        target.push_byte(46)
                    target.append(unsafe: read(imported.path.parts.data + pi))
                    pi += 1
                var target_index: ptr_uint = 0
                var found = false
                while target_index < snapshot.modules.len():
                    let mod_ptr = snapshot.modules.get(target_index) else:
                        break
                    if unsafe: read(mod_ptr).name.equal(target.as_str()):
                        found = true
                        break
                    target_index += 1
                if found:
                    mf.imports.set(alias, target_index)
            _:
                pass


## Build the symbol table, module maps, import tables and global lookup maps.
public function build_fact_symbols(snapshot: ref[snapshot_mod.Snapshot]) -> FactSet:
    var facts = FactSet(
        symbols = vec.Vec[Symbol].create(),
        edges = vec.Vec[Edge].create(),
        modules = vec.Vec[ModuleFacts].create(),
        modules_by_name = map_mod.Map[str, ptr_uint].create(),
        by_qname = map_mod.Map[str, ptr_uint].create(),
        methods_by_owner = map_mod.Map[str, ptr_uint].create(),
        method_lookup_keys = vec.Vec[string.String].create(),
    )

    var module_index: ptr_uint = 0
    while module_index < snapshot.modules.len():
        let mod_ptr = snapshot.modules.get(module_index) else:
            break
        let modinfo = unsafe: read(mod_ptr)
        var mf = ModuleFacts(
            name = string.String.from_str(modinfo.name),
            functions = map_mod.Map[str, ptr_uint].create(),
            types = map_mod.Map[str, ptr_uint].create(),
            values = map_mod.Map[str, ptr_uint].create(),
            imports = map_mod.Map[str, ptr_uint].create(),
        )
        var view = inspect_source.create_view(modinfo.source)
        defer: inspect_source.release_view(ref_of(view))
        var file = modinfo.source_file
        populate_module_imports(ref_of(snapshot), ref_of(facts), module_index, file, ref_of(mf))
        var decl_index: ptr_uint = 0
        while decl_index < file.declarations.len:
            let decl = unsafe: read(file.declarations.data + decl_index)
            decl_index += 1
            build_decl_symbols(
                ref_of(facts), ref_of(snapshot), ref_of(mf), module_index, modinfo.name,
                modinfo.path_rel.as_str(), modinfo.is_external, ref_of(view),
                modinfo.source, decl, "",
            )
        facts.modules.push(mf)
        module_index += 1

    # Second pass: extending blocks know every module's type table now.
    module_index = 0
    while module_index < snapshot.modules.len():
        let mod_ptr = snapshot.modules.get(module_index) else:
            break
        let modinfo = unsafe: read(mod_ptr)
        var view = inspect_source.create_view(modinfo.source)
        defer: inspect_source.release_view(ref_of(view))
        add_extending_methods(
            ref_of(facts), ref_of(snapshot), module_index, modinfo.name,
            modinfo.path_rel.as_str(), modinfo.is_external, ref_of(view), modinfo.source,
            modinfo.source_file,
        )
        module_index += 1

    # Global symbol index keyed by qualified name.
    var si: ptr_uint = 0
    while si < facts.symbols.len():
        let symbol = facts.symbols.get(si) else:
            break
        facts.by_qname.set(unsafe: read(symbol).qualified_name.as_str(), si)
        si += 1

    # Module-by-name index.
    var mi: ptr_uint = 0
    while mi < facts.modules.len():
        let mf = facts.modules.get(mi) else:
            break
        facts.modules_by_name.set(unsafe: read(mf).name.as_str(), mi)
        mi += 1

    # Method lookup keyed `<owner_type>::<method>`, with a bare type-name
    # fallback for builtins (`str::len`, `ptr::load`).
    var method_i: ptr_uint = 0
    while method_i < facts.symbols.len():
        let symbol = facts.symbols.get(method_i) else:
            break
        let sym = unsafe: read(symbol)
        if sym.kind == "method" or sym.kind == "interface_method":
            var key = string.String.create()
            key.append(sym.owner_type.as_str())
            key.append("::")
            key.append(sym.name.as_str())
            facts.method_lookup_keys.push(string.String.from_str(key.as_str()))
            let stored = facts.method_lookup_keys.get(facts.method_lookup_keys.len() - 1) else:
                key.release()
                method_i += 1
                continue
            if not facts.methods_by_owner.contains(unsafe: read(stored).as_str()):
                facts.methods_by_owner.set(unsafe: read(stored).as_str(), method_i)
            else:
                # Keep the first declaration deterministic; duplicate methods
                # are diagnostics already handled before facts are built.
                let existing = facts.methods_by_owner.get(unsafe: read(stored).as_str()) else:
                    key.release()
                    method_i += 1
                    continue
                let existing_sym = facts.symbols.get(unsafe: read(existing)) else:
                    key.release()
                    method_i += 1
                    continue
                if unsafe: read(existing_sym).is_external and not sym.is_external:
                    unsafe: read(existing) = method_i
                key.release()
        method_i += 1
    return facts


## Resolve a method symbol on an owner type.  `owner_type` is either a
## qualified `<module>.<Type>` or a bare builtin name.
public function find_method_symbol(
    facts: ref[FactSet],
    owner_type: str,
    method_name: str,
) -> Option[ptr_uint]:
    var key = string.String.create()
    defer: key.release()
    key.append(owner_type)
    key.append("::")
    key.append(method_name)
    let found = facts.methods_by_owner.get(key.as_str()) else:
        return Option[ptr_uint].none
    return Option[ptr_uint].some(value = unsafe: read(found))


public function find_method_by_type_name(
    facts: ref[FactSet],
    type_name: str,
    method_name: str,
) -> Option[ptr_uint]:
    var key = string.String.create()
    defer: key.release()
    key.append(type_name)
    key.append("::")
    key.append(method_name)
    let found = facts.methods_by_owner.get(key.as_str()) else:
        return Option[ptr_uint].none
    return Option[ptr_uint].some(value = unsafe: read(found))


public function module_function_symbol(
    facts: ref[FactSet],
    module_index: ptr_uint,
    name: str,
) -> Option[ptr_uint]:
    let mf = facts.modules.get(module_index) else:
        return Option[ptr_uint].none
    let found = unsafe: read(mf).functions.get(name) else:
        return Option[ptr_uint].none
    return Option[ptr_uint].some(value = unsafe: read(found))


public function module_type_symbol(
    facts: ref[FactSet],
    module_index: ptr_uint,
    name: str,
) -> Option[ptr_uint]:
    let mf = facts.modules.get(module_index) else:
        return Option[ptr_uint].none
    let found = unsafe: read(mf).types.get(name) else:
        return Option[ptr_uint].none
    return Option[ptr_uint].some(value = unsafe: read(found))


public function module_value_symbol(
    facts: ref[FactSet],
    module_index: ptr_uint,
    name: str,
) -> Option[ptr_uint]:
    let mf = facts.modules.get(module_index) else:
        return Option[ptr_uint].none
    let found = unsafe: read(mf).values.get(name) else:
        return Option[ptr_uint].none
    return Option[ptr_uint].some(value = unsafe: read(found))


public function compare_edges(left: ptr[Edge], right: ptr[Edge]) -> int:
    let a = unsafe: read(left)
    let b = unsafe: read(right)
    let by_module = a.module_name.as_str().compare(b.module_name.as_str())
    if by_module != 0:
        return by_module
    let by_path = a.path_rel.as_str().compare(b.path_rel.as_str())
    if by_path != 0:
        return by_path
    if a.start_offset < b.start_offset:
        return -1
    if a.start_offset > b.start_offset:
        return 1
    let by_kind = a.kind.compare(b.kind)
    if by_kind != 0:
        return by_kind
    let by_target = a.target.as_str().compare(b.target.as_str())
    if by_target != 0:
        return by_target
    let by_source = a.source.as_str().compare(b.source.as_str())
    if by_source != 0:
        return by_source
    let by_reason = a.reason.compare(b.reason)
    if by_reason != 0:
        return by_reason
    return a.certainty.compare(b.certainty)


public function sort_fact_edges(facts: ref[FactSet]) -> void:
    facts.edges.sort_by(compare_edges)
