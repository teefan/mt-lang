## Module binder — projects an analyzed module's declarations into its public
## export surface (a ModuleBinding) for importers to resolve against.
##
## Mirrors Ruby's ModuleBinder (module_binder.rb): ordinary modules export only
## `public` declarations, while raw (external) modules export everything.  The
## ModuleBinding type itself lives in the analyzer to avoid an import cycle; this
## module supplies the construction/visibility-filtering logic.  Exports
## functions (call checks), structs (construction field checks), value types, and
## methods with signatures (method-call checks).

import std.map as map_mod
import std.vec as vec

import mtc.parser.ast as ast
import mtc.semantic.analyzer as analyzer
import mtc.semantic.types as types


## Exported fields for one struct/union: `private` fields stay module-local.
## FieldEntry and ast.Field are positionally aligned.
function visible_fields(entries: span[analyzer.FieldEntry], ast_fields: span[ast.Field]) -> span[analyzer.FieldEntry]:
    var has_private = false
    var ai: ptr_uint = 0
    while ai < ast_fields.len:
        if not unsafe: read(ast_fields.data + ai).visibility:
            has_private = true
            break
        ai += 1
    if not has_private:
        return entries
    var visible = vec.Vec[analyzer.FieldEntry].create()
    var i: ptr_uint = 0
    while i < entries.len and i < ast_fields.len:
        if unsafe: read(ast_fields.data + i).visibility:
            visible.push(unsafe: read(entries.data + i))
        i += 1
    return visible.as_span()


## Export the exact callable declaration keys this module makes visible.
## Importers bind qualified free calls and receiver method calls to these
## canonical provider keys rather than reconstructing identity from spelling.
function collect_callable_decl_keys(
    analysis: analyzer.Analysis,
    functions: map_mod.Map[str, analyzer.FnSig],
    method_sigs: map_mod.Map[str, analyzer.FnSig],
) -> (map_mod.Map[str, analyzer.CallableDeclKey], map_mod.Map[str, analyzer.CallableDeclKey]):
    var fn_keys = map_mod.Map[str, analyzer.CallableDeclKey].create()
    var method_keys = map_mod.Map[str, analyzer.CallableDeclKey].create()
    var i: ptr_uint = 0
    while i < analysis.callable_decls.len():
        let d = unsafe: read(analysis.callable_decls.data + i)
        i += 1
        if d.kind == analyzer.CALLABLE_KIND_FUNCTION:
            if functions.get(d.name) != null:
                fn_keys.set(d.name, d)
        else if d.kind == analyzer.CALLABLE_KIND_METHOD:
            let key = analyzer.method_key(d.owner_name, d.name)
            if method_sigs.get(key) != null:
                method_keys.set(key, d)
    return (fn_keys, method_keys)


public function bind_module(analysis: analyzer.Analysis) -> analyzer.ModuleBinding:
    var functions = map_mod.Map[str, analyzer.FnSig].create()
    var structs = map_mod.Map[str, span[analyzer.FieldEntry]].create()
    var value_types = map_mod.Map[str, types.Type].create()
    var const_names = map_mod.Map[str, bool].create()
    var static_member_types = map_mod.Map[str, bool].create()
    var type_aliases = map_mod.Map[str, bool].create()
    var type_alias_types = map_mod.Map[str, types.Type].create()
    var type_const_values = map_mod.Map[str, types.Type].create()
    var private_type_const_values = map_mod.Map[str, types.Type].create()
    var member_keys = map_mod.Map[str, bool].create()
    var method_sigs = map_mod.Map[str, analyzer.FnSig].create()
    var method_order = vec.Vec[str].create()
    var interfaces = map_mod.Map[str, span[ast.InterfaceMethod]].create()
    var implemented = map_mod.Map[str, span[ast.QualifiedName]].create()
    var match_case_names = map_mod.Map[str, span[str]].create()
    var member_names = map_mod.Map[str, span[str]].create()
    var opaque_types = map_mod.Map[str, bool].create()
    var private_functions = map_mod.Map[str, analyzer.FnSig].create()
    var private_structs = map_mod.Map[str, span[analyzer.FieldEntry]].create()
    var unions = map_mod.Map[str, span[analyzer.FieldEntry]].create()
    var private_unions = map_mod.Map[str, span[analyzer.FieldEntry]].create()
    var private_value_types = map_mod.Map[str, types.Type].create()
    var private_static_member_types = map_mod.Map[str, bool].create()
    var private_type_aliases = map_mod.Map[str, bool].create()
    var private_member_keys = map_mod.Map[str, bool].create()
    var private_method_sigs = map_mod.Map[str, analyzer.FnSig].create()
    var private_interfaces = map_mod.Map[str, span[ast.InterfaceMethod]].create()
    var type_param_names = map_mod.Map[str, span[ast.TypeParam]].create()
    var function_type_params = map_mod.Map[str, span[ast.TypeParam]].create()
    let exports_all = analysis.source_file.module_kind == ast.ModuleKind.module_raw

    var i: ptr_uint = 0
    while i < analysis.source_file.declarations.len:
        var declaration: ast.Decl
        unsafe:
            declaration = read(analysis.source_file.declarations.data + i)
        match declaration:
            ast.Decl.decl_function as fun:
                let sig_ptr = analysis.functions.get(fun.name)
                if sig_ptr != null:
                    let sig = unsafe: read(sig_ptr)
                    if exports_all or fun.visibility:
                        functions.set(fun.name, sig)
                        if fun.type_params.len > 0:
                            function_type_params.set(fun.name, fun.type_params)
                    else:
                        private_functions.set(fun.name, sig)
            ast.Decl.decl_foreign_function as ff:
                let sig_ptr = analysis.functions.get(ff.name)
                if sig_ptr != null:
                    let sig = unsafe: read(sig_ptr)
                    if exports_all or ff.visibility:
                        functions.set(ff.name, sig)
                    else:
                        private_functions.set(ff.name, sig)
            ast.Decl.decl_extern_function as ef:
                let sig_ptr = analysis.functions.get(ef.name)
                if sig_ptr != null:
                    let sig = unsafe: read(sig_ptr)
                    functions.set(ef.name, sig)
            ast.Decl.decl_struct as s:
                type_param_names.set(s.name, s.type_params)
                let fields_ptr = analysis.structs.get(s.name)
                if exports_all or s.visibility:
                    if fields_ptr != null:
                        unsafe:
                            structs.set(s.name, visible_fields(read(fields_ptr), s.struct_fields))
                    implemented.set(s.name, s.impl_list)
                else:
                    if fields_ptr != null:
                        unsafe:
                            private_structs.set(s.name, visible_fields(read(fields_ptr), s.struct_fields))
            ast.Decl.decl_const as c:
                let type_ptr = analysis.value_types.get(c.name)
                if type_ptr != null:
                    let ty = unsafe: read(type_ptr)
                    if exports_all or c.visibility:
                        value_types.set(c.name, ty)
                        const_names.set(c.name, true)
                    else:
                        private_value_types.set(c.name, ty)
                let type_const_ptr = analysis.type_const_values.get(c.name)
                if type_const_ptr != null:
                    let type_const_ty = unsafe: read(type_const_ptr)
                    if exports_all or c.visibility:
                        type_const_values.set(c.name, type_const_ty)
                    else:
                        private_type_const_values.set(c.name, type_const_ty)
            ast.Decl.decl_var as v:
                let type_ptr = analysis.value_types.get(v.name)
                if type_ptr != null:
                    let ty = unsafe: read(type_ptr)
                    if exports_all or v.visibility:
                        value_types.set(v.name, ty)
                    else:
                        private_value_types.set(v.name, ty)
            ast.Decl.decl_enum as e:
                if exports_all or e.visibility:
                    static_member_types.set(e.name, true)
                    export_member_keys(ref_of(member_keys), e.name, e.enum_members)
                    export_case_names(ref_of(match_case_names), e.name, e.enum_members)
                    export_case_names(ref_of(member_names), e.name, e.enum_members)
                else:
                    private_static_member_types.set(e.name, true)
                    export_member_keys(ref_of(private_member_keys), e.name, e.enum_members)
            ast.Decl.decl_flags as fl:
                if exports_all or fl.visibility:
                    static_member_types.set(fl.name, true)
                    export_member_keys(ref_of(member_keys), fl.name, fl.flags_members)
                    export_case_names(ref_of(member_names), fl.name, fl.flags_members)
                else:
                    private_static_member_types.set(fl.name, true)
                    export_member_keys(ref_of(private_member_keys), fl.name, fl.flags_members)
            ast.Decl.decl_variant as vr:
                type_param_names.set(vr.name, vr.type_params)
                if exports_all or vr.visibility:
                    static_member_types.set(vr.name, true)
                    export_arm_keys(ref_of(member_keys), vr.name, vr.variant_arms)
                    export_arm_case_names(ref_of(match_case_names), vr.name, vr.variant_arms)
                    export_arm_case_names(ref_of(member_names), vr.name, vr.variant_arms)
                else:
                    private_static_member_types.set(vr.name, true)
                    export_arm_keys(ref_of(private_member_keys), vr.name, vr.variant_arms)
            ast.Decl.decl_type_alias as ta:
                if exports_all or ta.visibility:
                    type_aliases.set(ta.name, true)
                    let resolved_ptr = analysis.type_alias_types.get(ta.name)
                    if resolved_ptr != null:
                        unsafe:
                            type_alias_types.set(ta.name, read(resolved_ptr))
                else:
                    private_type_aliases.set(ta.name, true)
            ast.Decl.decl_extending_block as ex:
                export_methods(
                    ref_of(member_keys),
                    ref_of(method_sigs),
                    ref_of(method_order),
                    ref_of(private_member_keys),
                    ref_of(private_method_sigs),
                    analysis.method_sigs,
                    ex.type_name,
                    ex.methods,
                    exports_all,
                    analysis.extending_canonical_names,
                )
            ast.Decl.decl_interface as iface:
                if exports_all or iface.visibility:
                    interfaces.set(iface.name, iface.interface_methods)
                else:
                    private_interfaces.set(iface.name, iface.interface_methods)
            ast.Decl.decl_opaque as op:
                if exports_all or op.visibility:
                    opaque_types.set(op.name, true)
            ast.Decl.decl_union as u:
                # Union members are readable (`ev.type`), so export their field
                # types alongside the opaque-type marker.
                let union_fields_ptr = analysis.unions.get(u.name)
                if exports_all or u.visibility:
                    opaque_types.set(u.name, true)
                    if union_fields_ptr != null:
                        unsafe:
                            unions.set(u.name, visible_fields(read(union_fields_ptr), u.union_fields))
                else:
                    if union_fields_ptr != null:
                        unsafe:
                            private_unions.set(u.name, visible_fields(read(union_fields_ptr), u.union_fields))
            _:
                pass
        i += 1

    let (callable_decl_keys, callable_method_decl_keys) = collect_callable_decl_keys(
        analysis, functions, method_sigs
    )
    return analyzer.ModuleBinding(
        functions = functions,
        structs = structs,
        unions = unions,
        value_types = value_types,
        const_values = analysis.declared_const_values,
        const_names = const_names,
        type_aliases = type_aliases,
        type_alias_types = type_alias_types,
        type_const_values = type_const_values,
        static_member_types = static_member_types,
        member_keys = member_keys,
        declared_attributes = analysis.declared_attributes,
        declared_attribute_params = analysis.declared_attribute_params,
        method_sigs = method_sigs,
        method_order = method_order,
        interfaces = interfaces,
        implemented = implemented,
        match_case_names = match_case_names,
        member_names = member_names,
        types = opaque_types,
        private_functions = private_functions,
        private_structs = private_structs,
        private_unions = private_unions,
        private_value_types = private_value_types,
        private_type_aliases = private_type_aliases,
        private_type_const_values = private_type_const_values,
        private_static_member_types = private_static_member_types,
        private_member_keys = private_member_keys,
        private_method_sigs = private_method_sigs,
        type_param_names = type_param_names,
        variant_arm_fields = analysis.arm_payload_field_types,
        method_type_params = analysis.method_type_params,
        function_type_params = function_type_params,
        mutating_param_indices = analysis.mutating_param_indices,
        directional_param_modes = analysis.directional_param_modes,
        callable_decl_keys = callable_decl_keys,
        callable_method_decl_keys = callable_method_decl_keys,
        private_interfaces = private_interfaces,
    )


## A forward binding for a module on an import cycle: only type names are
## registered (structs and unions with empty field lists, enum/flags/variant
## names, opaque/union markers, generic parameters), mirroring the host's
## `create_forward_binding`.  A cycle's first analysis pass resolves type names
## through this skeleton; the second pass sees the full binding.
public function bind_forward_module(file: ast.SourceFile) -> analyzer.ModuleBinding:
    var structs = map_mod.Map[str, span[analyzer.FieldEntry]].create()
    var private_structs = map_mod.Map[str, span[analyzer.FieldEntry]].create()
    var unions = map_mod.Map[str, span[analyzer.FieldEntry]].create()
    var private_unions = map_mod.Map[str, span[analyzer.FieldEntry]].create()
    var static_member_types = map_mod.Map[str, bool].create()
    var private_static_member_types = map_mod.Map[str, bool].create()
    var opaque_types = map_mod.Map[str, bool].create()
    var type_aliases = map_mod.Map[str, bool].create()
    var private_type_aliases = map_mod.Map[str, bool].create()
    var interfaces = map_mod.Map[str, span[ast.InterfaceMethod]].create()
    var private_interfaces = map_mod.Map[str, span[ast.InterfaceMethod]].create()
    var type_param_names = map_mod.Map[str, span[ast.TypeParam]].create()
    var const_names = map_mod.Map[str, bool].create()
    let exports_all = file.module_kind == ast.ModuleKind.module_raw

    var i: ptr_uint = 0
    while i < file.declarations.len:
        var declaration: ast.Decl
        unsafe:
            declaration = read(file.declarations.data + i)
        match declaration:
            ast.Decl.decl_type_alias as ta:
                if exports_all or ta.visibility:
                    type_aliases.set(ta.name, true)
                else:
                    private_type_aliases.set(ta.name, true)
            ast.Decl.decl_interface as iface:
                if exports_all or iface.visibility:
                    interfaces.set(iface.name, iface.interface_methods)
                else:
                    private_interfaces.set(iface.name, iface.interface_methods)
            ast.Decl.decl_struct as s:
                type_param_names.set(s.name, s.type_params)
                if exports_all or s.visibility:
                    structs.set(s.name, empty_field_span())
                else:
                    private_structs.set(s.name, empty_field_span())
            ast.Decl.decl_enum as e:
                if exports_all or e.visibility:
                    static_member_types.set(e.name, true)
                else:
                    private_static_member_types.set(e.name, true)
            ast.Decl.decl_flags as fl:
                if exports_all or fl.visibility:
                    static_member_types.set(fl.name, true)
                else:
                    private_static_member_types.set(fl.name, true)
            ast.Decl.decl_variant as vr:
                type_param_names.set(vr.name, vr.type_params)
                if exports_all or vr.visibility:
                    static_member_types.set(vr.name, true)
                else:
                    private_static_member_types.set(vr.name, true)
            ast.Decl.decl_opaque as op:
                if exports_all or op.visibility:
                    opaque_types.set(op.name, true)
            ast.Decl.decl_union as u:
                if exports_all or u.visibility:
                    opaque_types.set(u.name, true)
                    unions.set(u.name, empty_field_span())
                else:
                    private_unions.set(u.name, empty_field_span())
            ast.Decl.decl_const as c:
                if exports_all or c.visibility:
                    const_names.set(c.name, true)
            _:
                pass
        i += 1

    return analyzer.ModuleBinding(
        functions = map_mod.Map[str, analyzer.FnSig].create(),
        structs = structs,
        unions = unions,
        value_types = map_mod.Map[str, types.Type].create(),
        const_values = map_mod.Map[str, ptr[ast.Expr]].create(),
        const_names = const_names,
        type_aliases = type_aliases,
        type_alias_types = map_mod.Map[str, types.Type].create(),
        type_const_values = map_mod.Map[str, types.Type].create(),
        static_member_types = static_member_types,
        member_keys = map_mod.Map[str, bool].create(),
        declared_attributes = map_mod.Map[str, span[str]].create(),
        declared_attribute_params = map_mod.Map[str, span[str]].create(),
        method_sigs = map_mod.Map[str, analyzer.FnSig].create(),
        method_order = vec.Vec[str].create(),
        interfaces = interfaces,
        implemented = map_mod.Map[str, span[ast.QualifiedName]].create(),
        match_case_names = map_mod.Map[str, span[str]].create(),
        member_names = map_mod.Map[str, span[str]].create(),
        types = opaque_types,
        private_functions = map_mod.Map[str, analyzer.FnSig].create(),
        private_structs = private_structs,
        private_unions = private_unions,
        private_value_types = map_mod.Map[str, types.Type].create(),
        private_type_aliases = private_type_aliases,
        private_type_const_values = map_mod.Map[str, types.Type].create(),
        private_static_member_types = private_static_member_types,
        private_member_keys = map_mod.Map[str, bool].create(),
        private_method_sigs = map_mod.Map[str, analyzer.FnSig].create(),
        type_param_names = type_param_names,
        variant_arm_fields = map_mod.Map[str, span[types.PayloadField]].create(),
        method_type_params = map_mod.Map[str, span[ast.TypeParam]].create(),
        function_type_params = map_mod.Map[str, span[ast.TypeParam]].create(),
        mutating_param_indices = map_mod.Map[str, map_mod.Map[ptr_uint, bool]].create(),
        directional_param_modes = map_mod.Map[str, map_mod.Map[ptr_uint, analyzer.DirectionalParamInfo]].create(),
        callable_decl_keys = map_mod.Map[str, analyzer.CallableDeclKey].create(),
        callable_method_decl_keys = map_mod.Map[str, analyzer.CallableDeclKey].create(),
        private_interfaces = private_interfaces,
    )


function empty_field_span() -> span[analyzer.FieldEntry]:
    let fields = vec.Vec[analyzer.FieldEntry].create()
    return fields.as_span()


function export_member_keys(
    member_keys: ref[map_mod.Map[str, bool]],
    type_name: str,
    members: span[ast.EnumMember],
) -> void:
    var i: ptr_uint = 0
    while i < members.len:
        unsafe:
            member_keys.set(analyzer.method_key(type_name, read(members.data + i).name), true)
        i += 1


function export_case_names(
    match_case_names: ref[map_mod.Map[str, span[str]]],
    type_name: str,
    members: span[ast.EnumMember],
) -> void:
    var names = vec.Vec[str].create()
    var i: ptr_uint = 0
    while i < members.len:
        unsafe:
            names.push(read(members.data + i).name)
        i += 1
    match_case_names.set(type_name, names.as_span())


function export_arm_case_names(
    match_case_names: ref[map_mod.Map[str, span[str]]],
    type_name: str,
    arms: span[ast.VariantArm],
) -> void:
    var names = vec.Vec[str].create()
    var i: ptr_uint = 0
    while i < arms.len:
        unsafe:
            names.push(read(arms.data + i).name)
        i += 1
    match_case_names.set(type_name, names.as_span())


function export_arm_keys(member_keys: ref[map_mod.Map[str, bool]], type_name: str, arms: span[ast.VariantArm]) -> void:
    var i: ptr_uint = 0
    while i < arms.len:
        unsafe:
            member_keys.set(analyzer.method_key(type_name, read(arms.data + i).name), true)
        i += 1


## Export the public methods of an extending block: their names into member_keys
## (existence, for member access) and their signatures into method_sigs (for
## method-call argument checks), keyed by the extended type name.  A method on a
## non-exported struct produces harmless dead keys (no importer can hold such a
## value), so only method visibility is gated.  `method_order` records the
## exported keys in declaration order, because the LSP's completion merge needs
## the host's registration order, not a map's bucket order.
function export_methods(
    member_keys: ref[map_mod.Map[str, bool]],
    method_sigs: ref[map_mod.Map[str, analyzer.FnSig]],
    method_order: ref[vec.Vec[str]],
    private_member_keys: ref[map_mod.Map[str, bool]],
    private_method_sigs: ref[map_mod.Map[str, analyzer.FnSig]],
    source_sigs: map_mod.Map[str, analyzer.FnSig],
    type_ref: ptr[ast.TypeRef],
    methods: span[ast.Method],
    exports_all: bool,
    canonical_names: map_mod.Map[str, str],
) -> void:
    let type_name = unsafe: analyzer.qname_to_str(read(type_ref).name)
    # An alias-qualified target (`extending b3.Vec3:`) also exports its methods
    # under the resolved type name, which is what importers' receivers resolve to.
    var canonical = ""
    let canonical_ptr = canonical_names.get(type_name)
    if canonical_ptr != null:
        canonical = unsafe: read(canonical_ptr)
    var i: ptr_uint = 0
    while i < methods.len:
        var method: ast.Method
        unsafe:
            method = read(methods.data + i)
        if exports_all or method.visibility:
            let key = analyzer.method_key(type_name, method.name)
            member_keys.set(key, true)
            let sig_ptr = source_sigs.get(key)
            if sig_ptr != null:
                unsafe:
                    method_sigs.set(key, read(sig_ptr))
                method_order.push(key)
            if canonical.len > 0:
                let canonical_key = analyzer.method_key(canonical, method.name)
                member_keys.set(canonical_key, true)
                let canonical_sig_ptr = source_sigs.get(canonical_key)
                if canonical_sig_ptr != null:
                    unsafe:
                        method_sigs.set(canonical_key, read(canonical_sig_ptr))
                    method_order.push(canonical_key)
        else:
            let key = analyzer.method_key(type_name, method.name)
            private_member_keys.set(key, true)
            let sig_ptr = source_sigs.get(key)
            if sig_ptr != null:
                unsafe:
                    private_method_sigs.set(key, read(sig_ptr))
            if canonical.len > 0:
                let canonical_key = analyzer.method_key(canonical, method.name)
                private_member_keys.set(canonical_key, true)
                let canonical_sig_ptr = source_sigs.get(canonical_key)
                if canonical_sig_ptr != null:
                    unsafe:
                        private_method_sigs.set(canonical_key, read(canonical_sig_ptr))
        i += 1
