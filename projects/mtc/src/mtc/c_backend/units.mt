## Module-unit planning for cc-style emission.  Given the merged whole-program
## IR, partition declarations by owning module and compute each unit's closed
## set of declarations/types.  Every unit is a self-contained C translation
## unit: unrelated module changes do not alter its source, while changes to a
## referenced signature, layout, or constant value recompile exactly the units
## that depend on it.

import std.map as map_mod
import std.vec as vec
import std.string as string
import std.mem.heap as heap

import mtc.ir as ir
import mtc.semantic.types as types
import mtc.c_naming as naming
import mtc.c_backend.c_backend as c_backend

## One module-owned translation-unit view.  Vectors own copies of IR nodes whose
## spans continue to borrow the original program arena/declarations; the view
## is only valid while the source Program stays alive.
public struct UnitView:
    module_name: string.String
    is_root: bool
    funcs: vec.Vec[ir.Function]
    constants: vec.Vec[ir.Constant]
    globals: vec.Vec[ir.Global]
    opaques: vec.Vec[ir.OpaqueDecl]
    structs: vec.Vec[ir.StructDecl]
    unions: vec.Vec[ir.UnionDecl]
    enums: vec.Vec[ir.EnumDecl]
    variants: vec.Vec[ir.VariantDecl]
    static_asserts: vec.Vec[ir.StaticAssert]
    external_functions: vec.Vec[ir.ExternalFunction]
    external_globals: vec.Vec[ir.ExternalGlobal]
    function_attributes: vec.Vec[ir.FunctionAttributes]
    data_attributes: vec.Vec[ir.DataAttributes]
    monomorphized_variants: vec.Vec[ir.VariantDecl]
    type_aliases: vec.Vec[ir.TypeAlias]


public function release_module_views(views: ref[vec.Vec[UnitView]]) -> void:
    var i: ptr_uint = 0
    while i < views.len():
        let view_ptr = views.get(i) else:
            break
        unsafe: read(view_ptr).module_name.release()
        unsafe: read(view_ptr).funcs.release()
        unsafe: read(view_ptr).constants.release()
        unsafe: read(view_ptr).globals.release()
        unsafe: read(view_ptr).opaques.release()
        unsafe: read(view_ptr).structs.release()
        unsafe: read(view_ptr).unions.release()
        unsafe: read(view_ptr).enums.release()
        unsafe: read(view_ptr).variants.release()
        unsafe: read(view_ptr).static_asserts.release()
        unsafe: read(view_ptr).external_functions.release()
        unsafe: read(view_ptr).external_globals.release()
        unsafe: read(view_ptr).function_attributes.release()
        unsafe: read(view_ptr).data_attributes.release()
        unsafe: read(view_ptr).monomorphized_variants.release()
        unsafe: read(view_ptr).type_aliases.release()
        i += 1
    views.release()


## Project a unit view back into an `ir.Program` shape accepted by the existing
## emitter.  Program-wide metadata (includes, raw modules, external ABI
## backings, external struct layouts, panic handler, source path, arena) remains
## borrowed from `base`; declaration sections come from the unit's closure.
public function view_program(view: ref[UnitView], base: ir.Program) -> ir.Program:
    return ir.Program(
        module_name = base.module_name,
        includes = base.includes,
        constants = view.constants.as_span(),
        globals = view.globals.as_span(),
        opaques = view.opaques.as_span(),
        structs = view.structs.as_span(),
        unions = view.unions.as_span(),
        enums = view.enums.as_span(),
        variants = view.variants.as_span(),
        static_asserts = view.static_asserts.as_span(),
        functions = view.funcs.as_span(),
        external_functions = view.external_functions.as_span(),
        function_attributes = view.function_attributes.as_span(),
        data_attributes = view.data_attributes.as_span(),
        external_globals = view.external_globals.as_span(),
        panic_handler = base.panic_handler,
        type_aliases = view.type_aliases.as_span(),
        source_path = base.source_path,
        raw_modules = base.raw_modules,
        external_type_backings = base.external_type_backings,
        monomorphized_structs = span[ir.StructDecl](),
        monomorphized_variants = view.monomorphized_variants.as_span(),
        external_structs = base.external_structs,
        str_buffer_structs = span[ir.StructDecl](),
        arena = base.arena,
    )


## Program-wide declaration indexes used while closing each unit.
struct UnitIndex:
    program: ir.Program
    funcs: span[ir.Function]
    consts: span[ir.Constant]
    function_by_name: map_mod.Map[str, ptr_uint]
    constant_by_name: map_mod.Map[str, ptr_uint]
    global_by_name: map_mod.Map[str, ptr_uint]
    external_function_by_name: map_mod.Map[str, ptr_uint]
    external_global_by_name: map_mod.Map[str, ptr_uint]
    struct_by_name: map_mod.Map[str, ptr_uint]
    union_by_name: map_mod.Map[str, ptr_uint]
    variant_by_name: map_mod.Map[str, ptr_uint]
    enum_by_name: map_mod.Map[str, ptr_uint]
    opaque_by_name: map_mod.Map[str, ptr_uint]
    alias_by_name: map_mod.Map[str, ptr_uint]
    mono_variant_by_name: map_mod.Map[str, ptr_uint]


## Per-unit worklist state.  Selection maps are keyed by C linkage/type name so
## closure follows exactly the names the C backend will emit.
struct UnitClosure:
    unit: str
    root: str
    export_public: bool
    index: ref[UnitIndex]
    selected_functions: map_mod.Map[str, bool]
    selected_constants: map_mod.Map[str, bool]
    selected_globals: map_mod.Map[str, bool]
    selected_external_functions: map_mod.Map[str, bool]
    selected_external_globals: map_mod.Map[str, bool]
    selected_structs: map_mod.Map[str, bool]
    selected_unions: map_mod.Map[str, bool]
    selected_variants: map_mod.Map[str, bool]
    selected_enums: map_mod.Map[str, bool]
    selected_opaques: map_mod.Map[str, bool]
    selected_aliases: map_mod.Map[str, bool]
    selected_mono_variants: map_mod.Map[str, bool]
    selected_static_asserts: map_mod.Map[ptr_uint, bool]
    seen_type_names: map_mod.Map[str, bool]
    seen_symbols: map_mod.Map[str, bool]


function owner_module(source_module: Option[str], root: str) -> str:
    return c_backend.ir_owner(source_module, root)


function make_index(
    program: ir.Program,
    funcs: span[ir.Function],
    consts: span[ir.Constant],
) -> UnitIndex:
    var function_by_name = map_mod.Map[str, ptr_uint].create()
    var i: ptr_uint = 0
    while i < funcs.len:
        unsafe:
            function_by_name.set(read(funcs.data + i).linkage_name, i)
        i += 1
    var constant_by_name = map_mod.Map[str, ptr_uint].create()
    i = 0
    while i < consts.len:
        unsafe:
            constant_by_name.set(read(consts.data + i).linkage_name, i)
        i += 1
    var global_by_name = map_mod.Map[str, ptr_uint].create()
    i = 0
    while i < program.globals.len:
        unsafe:
            global_by_name.set(read(program.globals.data + i).linkage_name, i)
        i += 1
    var external_function_by_name = map_mod.Map[str, ptr_uint].create()
    i = 0
    while i < program.external_functions.len:
        unsafe:
            external_function_by_name.set(read(program.external_functions.data + i).c_name, i)
        i += 1
    var external_global_by_name = map_mod.Map[str, ptr_uint].create()
    i = 0
    while i < program.external_globals.len:
        unsafe:
            external_global_by_name.set(read(program.external_globals.data + i).c_name, i)
        i += 1
    var struct_by_name = map_mod.Map[str, ptr_uint].create()
    i = 0
    while i < program.structs.len:
        unsafe:
            struct_by_name.set(read(program.structs.data + i).linkage_name, i)
        i += 1
    var union_by_name = map_mod.Map[str, ptr_uint].create()
    i = 0
    while i < program.unions.len:
        unsafe:
            union_by_name.set(read(program.unions.data + i).linkage_name, i)
        i += 1
    var variant_by_name = map_mod.Map[str, ptr_uint].create()
    i = 0
    while i < program.variants.len:
        unsafe:
            let vd = read(program.variants.data + i)
            variant_by_name.set(vd.linkage_name, i)
            var ai: ptr_uint = 0
            while ai < vd.arms.len:
                let arm = read(vd.arms.data + ai)
                variant_by_name.set(arm.linkage_name, i)
                ai += 1
        i += 1
    var enum_by_name = map_mod.Map[str, ptr_uint].create()
    i = 0
    while i < program.enums.len:
        unsafe:
            let ed = read(program.enums.data + i)
            enum_by_name.set(ed.linkage_name, i)
            var mi: ptr_uint = 0
            while mi < ed.members.len:
                let member = read(ed.members.data + mi)
                enum_by_name.set(member.linkage_name, i)
                mi += 1
        i += 1
    var opaque_by_name = map_mod.Map[str, ptr_uint].create()
    i = 0
    while i < program.opaques.len:
        unsafe:
            let od = read(program.opaques.data + i)
            opaque_by_name.set(od.linkage_name, i)
            opaque_by_name.set(od.name, i)
            match od.source_module:
                Option.some as src:
                    opaque_by_name.set(naming.qualified_c_name(src.value, od.name), i)
                Option.none:
                    pass
            opaque_by_name.set(naming.qualified_c_name(program.module_name, od.name), i)
        i += 1
    var alias_by_name = map_mod.Map[str, ptr_uint].create()
    i = 0
    while i < program.type_aliases.len:
        unsafe:
            alias_by_name.set(read(program.type_aliases.data + i).qualified_name, i)
        i += 1
    var mono_variant_by_name = map_mod.Map[str, ptr_uint].create()
    i = 0
    while i < program.monomorphized_variants.len:
        unsafe:
            let vd = read(program.monomorphized_variants.data + i)
            mono_variant_by_name.set(vd.linkage_name, i)
            var ai: ptr_uint = 0
            while ai < vd.arms.len:
                mono_variant_by_name.set(read(vd.arms.data + ai).linkage_name, i)
                ai += 1
        i += 1
    return UnitIndex(
        program = program,
        funcs = funcs,
        consts = consts,
        function_by_name = function_by_name,
        constant_by_name = constant_by_name,
        global_by_name = global_by_name,
        external_function_by_name = external_function_by_name,
        external_global_by_name = external_global_by_name,
        struct_by_name = struct_by_name,
        union_by_name = union_by_name,
        variant_by_name = variant_by_name,
        enum_by_name = enum_by_name,
        opaque_by_name = opaque_by_name,
        alias_by_name = alias_by_name,
        mono_variant_by_name = mono_variant_by_name,
    )


function release_index(index: ref[UnitIndex]) -> void:
    index.function_by_name.release()
    index.constant_by_name.release()
    index.global_by_name.release()
    index.external_function_by_name.release()
    index.external_global_by_name.release()
    index.struct_by_name.release()
    index.union_by_name.release()
    index.variant_by_name.release()
    index.enum_by_name.release()
    index.opaque_by_name.release()
    index.alias_by_name.release()
    index.mono_variant_by_name.release()


function create_closure(
    unit: str,
    root: str,
    index: ref[UnitIndex],
    export_public: bool,
) -> UnitClosure:
    return UnitClosure(
        unit = unit,
        root = root,
        export_public = export_public,
        index = index,
        selected_functions = map_mod.Map[str, bool].create(),
        selected_constants = map_mod.Map[str, bool].create(),
        selected_globals = map_mod.Map[str, bool].create(),
        selected_external_functions = map_mod.Map[str, bool].create(),
        selected_external_globals = map_mod.Map[str, bool].create(),
        selected_structs = map_mod.Map[str, bool].create(),
        selected_unions = map_mod.Map[str, bool].create(),
        selected_variants = map_mod.Map[str, bool].create(),
        selected_enums = map_mod.Map[str, bool].create(),
        selected_opaques = map_mod.Map[str, bool].create(),
        selected_aliases = map_mod.Map[str, bool].create(),
        selected_mono_variants = map_mod.Map[str, bool].create(),
        selected_static_asserts = map_mod.Map[ptr_uint, bool].create(),
        seen_type_names = map_mod.Map[str, bool].create(),
        seen_symbols = map_mod.Map[str, bool].create(),
    )


function release_closure(ctx: ref[UnitClosure]) -> void:
    ctx.selected_functions.release()
    ctx.selected_constants.release()
    ctx.selected_globals.release()
    ctx.selected_external_functions.release()
    ctx.selected_external_globals.release()
    ctx.selected_structs.release()
    ctx.selected_unions.release()
    ctx.selected_variants.release()
    ctx.selected_enums.release()
    ctx.selected_opaques.release()
    ctx.selected_aliases.release()
    ctx.selected_mono_variants.release()
    ctx.selected_static_asserts.release()
    ctx.seen_type_names.release()
    ctx.seen_symbols.release()


function find_index(m: map_mod.Map[str, ptr_uint], key: str) -> Option[ptr_uint]:
    let p = m.get(key) else:
        return Option[ptr_uint].none
    return Option[ptr_uint].some(value = unsafe: read(p))


function add_type(ctx: ref[UnitClosure], t: types.Type) -> void:
    # Type arguments carry compile-time-only leaves (array lengths, lifetimes,
    # null literal types) that have no C type spelling of their own.
    match t:
        types.Type.ty_literal_int:
            return
        types.Type.ty_null:
            return
        types.Type.ty_lifetime:
            return
        _:
            pass
    let c_name = c_backend.c_type(t)
    add_type_name(ctx, c_name)
    match t:
        types.Type.ty_nullable as nl:
            add_type(ctx, unsafe: read(nl.base))
        types.Type.ty_null as nt:
            let target = nt.target
            if target != null:
                add_type(ctx, unsafe: read(ptr[types.Type]<-target))
        types.Type.ty_generic as g:
            let g_bp = unsafe: read(g.payload)
            var i: ptr_uint = 0
            while i < g_bp.args.len:
                add_type(ctx, unsafe: read(g_bp.args.data + i))
                i += 1
        types.Type.ty_imported as im:
            let im_bp = unsafe: read(im.payload)
            var i: ptr_uint = 0
            while i < im_bp.args.len:
                add_type(ctx, unsafe: read(im_bp.args.data + i))
                i += 1
        types.Type.ty_opaque as op:
            let op_bp = unsafe: read(op.payload)
            let qualified = naming.qualified_c_name(op_bp.module_name, op_bp.name)
            add_type_name(ctx, qualified)
        types.Type.ty_variant_arm_payload as ap:
            let ap_bp = unsafe: read(ap.payload)
            add_type_name(ctx, ap_bp.c_name)
            var i: ptr_uint = 0
            while i < ap_bp.fields.len:
                add_type(ctx, unsafe: read(ap_bp.fields.data + i).ty)
                i += 1
        types.Type.ty_function as ft:
            let ft_bp = unsafe: read(ft.payload)
            var i: ptr_uint = 0
            while i < ft_bp.params.len:
                add_type(ctx, unsafe: read(ft_bp.params.data + i))
                i += 1
            add_type(ctx, unsafe: read(ft_bp.return_type))
        types.Type.ty_tuple as tu:
            let tu_bp = unsafe: read(tu.payload)
            var i: ptr_uint = 0
            while i < tu_bp.elements.len:
                add_type(ctx, unsafe: read(tu_bp.elements.data + i))
                i += 1
        types.Type.ty_event as ev:
            let ev_bp = unsafe: read(ev.payload)
            if ev_bp.payload_type != null:
                let pt = ev_bp.payload_type else:
                    return
                add_type(ctx, unsafe: read(pt))
        types.Type.ty_dyn as dy:
            let dy_bp = unsafe: read(dy.payload)
            var i: ptr_uint = 0
            while i < dy_bp.args.len:
                add_type(ctx, unsafe: read(dy_bp.args.data + i))
                i += 1
        _:
            pass


function add_type_name(ctx: ref[UnitClosure], name: str) -> void:
    if name.len == 0 or ctx.seen_type_names.contains(name):
        return
    ctx.seen_type_names.set(name, true)
    match find_index(ctx.index.struct_by_name, name):
        Option.some as idx_opt:
            add_struct(ctx, idx_opt.value)
        Option.none:
            pass
    match find_index(ctx.index.union_by_name, name):
        Option.some as idx_opt:
            add_union(ctx, idx_opt.value)
        Option.none:
            pass
    match find_index(ctx.index.variant_by_name, name):
        Option.some as idx_opt:
            add_variant(ctx, idx_opt.value)
        Option.none:
            pass
    match find_index(ctx.index.enum_by_name, name):
        Option.some as idx_opt:
            add_enum(ctx, idx_opt.value)
        Option.none:
            pass
    match find_index(ctx.index.opaque_by_name, name):
        Option.some as idx_opt:
            add_opaque(ctx, idx_opt.value)
        Option.none:
            pass
    match find_index(ctx.index.alias_by_name, name):
        Option.some as idx_opt:
            add_alias(ctx, idx_opt.value)
        Option.none:
            pass
    match find_index(ctx.index.mono_variant_by_name, name):
        Option.some as idx_opt:
            add_mono_variant(ctx, idx_opt.value)
        Option.none:
            pass


function add_symbol(ctx: ref[UnitClosure], name: str) -> void:
    if name.len == 0 or ctx.seen_symbols.contains(name):
        return
    ctx.seen_symbols.set(name, true)
    match find_index(ctx.index.function_by_name, name):
        Option.some as idx_opt:
            add_function(ctx, idx_opt.value)
        Option.none:
            pass
    match find_index(ctx.index.constant_by_name, name):
        Option.some as idx_opt:
            add_constant(ctx, idx_opt.value)
        Option.none:
            pass
    match find_index(ctx.index.global_by_name, name):
        Option.some as idx_opt:
            add_global(ctx, idx_opt.value)
        Option.none:
            pass
    match find_index(ctx.index.external_function_by_name, name):
        Option.some as idx_opt:
            add_external_function(ctx, idx_opt.value)
        Option.none:
            pass
    match find_index(ctx.index.external_global_by_name, name):
        Option.some as idx_opt:
            add_external_global(ctx, idx_opt.value)
        Option.none:
            pass
    # Enum member constants are referenced by linkage name in expressions.
    match find_index(ctx.index.enum_by_name, name):
        Option.some as idx_opt:
            add_enum(ctx, idx_opt.value)
        Option.none:
            pass


function add_function(ctx: ref[UnitClosure], idx: ptr_uint) -> void:
    if idx >= ctx.index.funcs.len:
        return
    let f = unsafe: read(ctx.index.funcs.data + idx)
    if ctx.selected_functions.contains(f.linkage_name):
        return
    ctx.selected_functions.set(f.linkage_name, true)
    add_type(ctx, f.return_type)
    var i: ptr_uint = 0
    while i < f.params.len:
        add_type(ctx, unsafe: read(f.params.data + i).ty)
        i += 1
    # Only the owning unit needs the body's dependencies; other units contain a
    # prototype with an empty body.
    if owner_module(f.source_module, ctx.root) == ctx.unit:
        visit_stmts(ctx, f.body)


function add_constant(ctx: ref[UnitClosure], idx: ptr_uint) -> void:
    if idx >= ctx.index.consts.len:
        return
    let c = unsafe: read(ctx.index.consts.data + idx)
    if ctx.selected_constants.contains(c.linkage_name):
        return
    ctx.selected_constants.set(c.linkage_name, true)
    add_type(ctx, c.ty)
    let attrs = c_backend.find_data_attributes(ctx.index.program, c.linkage_name)
    let owner = owner_module(c.source_module, ctx.root)
    # Consumer units only need the extern declaration for attributed constants
    # and exported public library constants; plain constants are copied as
    # TU-local static definitions and need their initializer dependencies too.
    if owner == ctx.unit or (
        attrs.is_none() and not (ctx.export_public and c.public_export)
    ):
        visit_expr(ctx, c.value)


function add_global(ctx: ref[UnitClosure], idx: ptr_uint) -> void:
    if idx >= ctx.index.program.globals.len:
        return
    let g = unsafe: read(ctx.index.program.globals.data + idx)
    if ctx.selected_globals.contains(g.linkage_name):
        return
    ctx.selected_globals.set(g.linkage_name, true)
    add_type(ctx, g.ty)
    if owner_module(g.source_module, ctx.root) == ctx.unit:
        visit_expr(ctx, g.value)


function add_external_function(ctx: ref[UnitClosure], idx: ptr_uint) -> void:
    if idx >= ctx.index.program.external_functions.len:
        return
    let ext = unsafe: read(ctx.index.program.external_functions.data + idx)
    if ctx.selected_external_functions.contains(ext.c_name):
        return
    ctx.selected_external_functions.set(ext.c_name, true)
    add_type(ctx, ext.return_type)
    var i: ptr_uint = 0
    while i < ext.params.len:
        add_type(ctx, unsafe: read(ext.params.data + i).ty)
        i += 1


function add_external_global(ctx: ref[UnitClosure], idx: ptr_uint) -> void:
    if idx >= ctx.index.program.external_globals.len:
        return
    let ext = unsafe: read(ctx.index.program.external_globals.data + idx)
    if ctx.selected_external_globals.contains(ext.c_name):
        return
    ctx.selected_external_globals.set(ext.c_name, true)
    add_type(ctx, ext.ty)


function add_struct(ctx: ref[UnitClosure], idx: ptr_uint) -> void:
    if idx >= ctx.index.program.structs.len:
        return
    let s = unsafe: read(ctx.index.program.structs.data + idx)
    if ctx.selected_structs.contains(s.linkage_name):
        return
    ctx.selected_structs.set(s.linkage_name, true)
    var i: ptr_uint = 0
    while i < s.fields.len:
        add_type(ctx, unsafe: read(s.fields.data + i).ty)
        i += 1


function add_union(ctx: ref[UnitClosure], idx: ptr_uint) -> void:
    if idx >= ctx.index.program.unions.len:
        return
    let u = unsafe: read(ctx.index.program.unions.data + idx)
    if ctx.selected_unions.contains(u.linkage_name):
        return
    ctx.selected_unions.set(u.linkage_name, true)
    var i: ptr_uint = 0
    while i < u.fields.len:
        add_type(ctx, unsafe: read(u.fields.data + i).ty)
        i += 1


function add_variant(ctx: ref[UnitClosure], idx: ptr_uint) -> void:
    if idx >= ctx.index.program.variants.len:
        return
    let vd = unsafe: read(ctx.index.program.variants.data + idx)
    if ctx.selected_variants.contains(vd.linkage_name):
        return
    ctx.selected_variants.set(vd.linkage_name, true)
    var ai: ptr_uint = 0
    while ai < vd.arms.len:
        let arm = unsafe: read(vd.arms.data + ai)
        var fi: ptr_uint = 0
        while fi < arm.fields.len:
            add_type(ctx, unsafe: read(arm.fields.data + fi).ty)
            fi += 1
        ai += 1


function add_mono_variant(ctx: ref[UnitClosure], idx: ptr_uint) -> void:
    if idx >= ctx.index.program.monomorphized_variants.len:
        return
    let vd = unsafe: read(ctx.index.program.monomorphized_variants.data + idx)
    if ctx.selected_mono_variants.contains(vd.linkage_name):
        return
    ctx.selected_mono_variants.set(vd.linkage_name, true)
    var ai: ptr_uint = 0
    while ai < vd.arms.len:
        let arm = unsafe: read(vd.arms.data + ai)
        var fi: ptr_uint = 0
        while fi < arm.fields.len:
            add_type(ctx, unsafe: read(arm.fields.data + fi).ty)
            fi += 1
        ai += 1


function add_enum(ctx: ref[UnitClosure], idx: ptr_uint) -> void:
    if idx >= ctx.index.program.enums.len:
        return
    let ed = unsafe: read(ctx.index.program.enums.data + idx)
    if ctx.selected_enums.contains(ed.linkage_name):
        return
    ctx.selected_enums.set(ed.linkage_name, true)
    add_type(ctx, ed.backing_type)
    var i: ptr_uint = 0
    while i < ed.members.len:
        visit_expr(ctx, unsafe: read(ed.members.data + i).value)
        i += 1


function add_opaque(ctx: ref[UnitClosure], idx: ptr_uint) -> void:
    if idx >= ctx.index.program.opaques.len:
        return
    let od = unsafe: read(ctx.index.program.opaques.data + idx)
    ctx.selected_opaques.set(od.linkage_name, true)


function add_alias(ctx: ref[UnitClosure], idx: ptr_uint) -> void:
    if idx >= ctx.index.program.type_aliases.len:
        return
    let ta = unsafe: read(ctx.index.program.type_aliases.data + idx)
    if ctx.selected_aliases.contains(ta.qualified_name):
        return
    ctx.selected_aliases.set(ta.qualified_name, true)
    add_type(ctx, ta.target_type)


function add_static_assert(ctx: ref[UnitClosure], idx: ptr_uint) -> void:
    if idx >= ctx.index.program.static_asserts.len:
        return
    if ctx.selected_static_asserts.contains(idx):
        return
    ctx.selected_static_asserts.set(idx, true)
    let assertion = unsafe: read(ctx.index.program.static_asserts.data + idx)
    visit_expr(ctx, assertion.condition)
    visit_expr(ctx, assertion.message)


function visit_stmts(ctx: ref[UnitClosure], body: span[ir.Stmt]) -> void:
    var i: ptr_uint = 0
    while i < body.len:
        unsafe:
            visit_stmt(ctx, body.data + i)
        i += 1


function visit_stmt(ctx: ref[UnitClosure], sp: ptr[ir.Stmt]) -> void:
    unsafe:
        match read(sp):
            ir.Stmt.stmt_local as loc:
                add_type(ctx, loc.ty)
                visit_expr(ctx, loc.value)
            ir.Stmt.stmt_assignment as asg:
                visit_expr(ctx, asg.target)
                visit_expr(ctx, asg.value)
            ir.Stmt.stmt_block as blk:
                visit_stmts(ctx, blk.body)
            ir.Stmt.stmt_if as iff:
                visit_expr(ctx, iff.condition)
                visit_stmts(ctx, iff.then_body)
                match iff.else_body:
                    Option.some as els:
                        visit_stmts(ctx, els.value)
                    Option.none:
                        pass
            ir.Stmt.stmt_while as w:
                visit_expr(ctx, w.condition)
                visit_stmts(ctx, w.body)
            ir.Stmt.stmt_for as f:
                visit_stmt(ctx, f.init)
                visit_expr(ctx, f.condition)
                visit_stmt(ctx, f.post)
                visit_stmts(ctx, f.body)
            ir.Stmt.stmt_switch as sw:
                visit_expr(ctx, sw.expression)
                var ci: ptr_uint = 0
                while ci < sw.cases.len:
                    let sc = read(sw.cases.data + ci)
                    let cv = sc.value
                    if cv != null:
                        visit_expr(ctx, unsafe: ptr[ir.Expr]<-cv)
                    visit_stmts(ctx, sc.body)
                    ci += 1
            ir.Stmt.stmt_static_assert as sa:
                visit_expr(ctx, sa.condition)
                visit_expr(ctx, sa.message)
            ir.Stmt.stmt_return as ret:
                let rv = ret.value
                if rv != null:
                    visit_expr(ctx, unsafe: ptr[ir.Expr]<-rv)
            ir.Stmt.stmt_expression as ex:
                visit_expr(ctx, ex.expression)
            _:
                pass


function visit_aggregate_fields(ctx: ref[UnitClosure], fields: span[ir.AggregateField]) -> void:
    var i: ptr_uint = 0
    while i < fields.len:
        visit_expr(ctx, unsafe: read(fields.data + i).value)
        i += 1


function visit_expr(ctx: ref[UnitClosure], ep: ptr[ir.Expr]) -> void:
    add_type(ctx, c_backend.expr_result_type(ep))
    unsafe:
        match read(ep):
            ir.Expr.expr_name as x:
                add_symbol(ctx, x.name)
                add_type(ctx, x.ty)
            ir.Expr.expr_member as x:
                visit_expr(ctx, x.receiver)
                add_type(ctx, x.ty)
            ir.Expr.expr_index as x:
                visit_expr(ctx, x.receiver)
                visit_expr(ctx, x.index)
                add_type(ctx, x.ty)
            ir.Expr.expr_checked_index as x:
                visit_expr(ctx, x.receiver)
                visit_expr(ctx, x.index)
                add_type(ctx, x.receiver_type)
                add_type(ctx, x.ty)
            ir.Expr.expr_checked_span_index as x:
                visit_expr(ctx, x.receiver)
                visit_expr(ctx, x.index)
                add_type(ctx, x.receiver_type)
                add_type(ctx, x.ty)
            ir.Expr.expr_nullable_index as x:
                visit_expr(ctx, x.receiver)
                visit_expr(ctx, x.index)
                add_type(ctx, x.receiver_type)
                add_type(ctx, x.ty)
            ir.Expr.expr_nullable_span_index as x:
                visit_expr(ctx, x.receiver)
                visit_expr(ctx, x.index)
                add_type(ctx, x.receiver_type)
                add_type(ctx, x.ty)
            ir.Expr.expr_call as call:
                add_symbol(ctx, call.callee)
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    visit_expr(ctx, call.arguments.data + i)
                    i += 1
                add_type(ctx, call.ty)
            ir.Expr.expr_call_indirect as call:
                visit_expr(ctx, call.callee)
                var i: ptr_uint = 0
                while i < call.arguments.len:
                    visit_expr(ctx, call.arguments.data + i)
                    i += 1
                add_type(ctx, call.ty)
            ir.Expr.expr_unary as x:
                visit_expr(ctx, x.operand)
                add_type(ctx, x.ty)
            ir.Expr.expr_binary as x:
                visit_expr(ctx, x.left)
                visit_expr(ctx, x.right)
                add_type(ctx, x.ty)
            ir.Expr.expr_conditional as x:
                visit_expr(ctx, x.condition)
                visit_expr(ctx, x.then_expression)
                visit_expr(ctx, x.else_expression)
                add_type(ctx, x.ty)
            ir.Expr.expr_reinterpret as x:
                let payload = read(x.payload)
                add_type(ctx, payload.target_type)
                add_type(ctx, payload.source_type)
                visit_expr(ctx, payload.expression)
                add_type(ctx, payload.ty)
            ir.Expr.expr_sizeof as x:
                add_type(ctx, x.target_type)
                add_type(ctx, x.ty)
            ir.Expr.expr_alignof as x:
                add_type(ctx, x.target_type)
                add_type(ctx, x.ty)
            ir.Expr.expr_offsetof as x:
                add_type(ctx, x.target_type)
                add_type(ctx, x.ty)
            ir.Expr.expr_integer_literal as x:
                add_type(ctx, x.ty)
            ir.Expr.expr_unsigned_integer_literal as x:
                add_type(ctx, x.ty)
            ir.Expr.expr_float_literal as x:
                add_type(ctx, x.ty)
            ir.Expr.expr_string_literal as x:
                add_type(ctx, x.ty)
            ir.Expr.expr_boolean_literal as x:
                add_type(ctx, x.ty)
            ir.Expr.expr_null_literal as x:
                add_type(ctx, x.ty)
            ir.Expr.expr_zero_init as x:
                add_type(ctx, x.ty)
            ir.Expr.expr_address_of as x:
                visit_expr(ctx, x.expression)
                add_type(ctx, x.ty)
            ir.Expr.expr_cast as x:
                add_type(ctx, x.target_type)
                visit_expr(ctx, x.expression)
                add_type(ctx, x.ty)
            ir.Expr.expr_aggregate_literal as x:
                visit_aggregate_fields(ctx, x.fields)
                add_type(ctx, x.ty)
            ir.Expr.expr_variant_literal as x:
                visit_aggregate_fields(ctx, x.fields)
                add_type(ctx, x.ty)
            ir.Expr.expr_array_literal as x:
                var i: ptr_uint = 0
                while i < x.elements.len:
                    visit_expr(ctx, x.elements.data + i)
                    i += 1
                add_type(ctx, x.ty)
            ir.Expr.expr_stmt_expr as x:
                visit_stmts(ctx, x.setup)
                visit_expr(ctx, x.result)
                add_type(ctx, x.ty)
            ir.Expr.expr_assignment as x:
                visit_expr(ctx, x.target)
                visit_expr(ctx, x.value)
            ir.Expr.expr_simd_lane_with as x:
                visit_expr(ctx, x.src)
                visit_expr(ctx, x.index)
                visit_expr(ctx, x.value)
                add_type(ctx, x.ty)


function has_any_data_attribute(program: ir.Program, linkage_name: str) -> bool:
    return c_backend.find_data_attributes(program, linkage_name).is_some()


function add_owner(
    owners: ref[vec.Vec[string.String]],
    seen: ref[map_mod.Map[str, bool]],
    name: str,
) -> void:
    if seen.contains(name):
        return
    seen.set(name, true)
    owners.push(string.String.from_str(name))


## A synthetic zero initializer standing in for a declaration whose definition
## lives in another unit.  Keeping the original initializer in a consumer view
## would let backend pre-scans collect types/helpers from code that is never
## emitted there.
function dummy_initializer(ty: types.Type) -> ptr[ir.Expr]:
    let ep = heap.must_alloc[ir.Expr](1)
    read(ep) = ir.Expr.expr_zero_init(ty = ty)
    return ep


function build_view(
    unit_name: str,
    is_root: bool,
    ctx: ref[UnitClosure],
    program: ir.Program,
) -> UnitView:
    var funcs = vec.Vec[ir.Function].create()
    var i: ptr_uint = 0
    while i < ctx.index.funcs.len:
        let f = unsafe: read(ctx.index.funcs.data + i)
        if ctx.selected_functions.contains(f.linkage_name):
            var copy = f
            if owner_module(f.source_module, ctx.root) != unit_name:
                copy.body = span[ir.Stmt]()
            funcs.push(copy)
        i += 1
    var constants = vec.Vec[ir.Constant].create()
    i = 0
    while i < program.constants.len:
        var c = unsafe: read(program.constants.data + i)
        if ctx.selected_constants.contains(c.linkage_name):
            let externally_defined = has_any_data_attribute(
                program, c.linkage_name
            ) or (ctx.export_public and c.public_export)
            if owner_module(c.source_module, ctx.root) != unit_name and externally_defined:
                c.value = dummy_initializer(c.ty)
            constants.push(c)
        i += 1
    var globals = vec.Vec[ir.Global].create()
    i = 0
    while i < program.globals.len:
        var g = unsafe: read(program.globals.data + i)
        if ctx.selected_globals.contains(g.linkage_name):
            if owner_module(g.source_module, ctx.root) != unit_name:
                g.value = dummy_initializer(g.ty)
            globals.push(g)
        i += 1
    var opaques = vec.Vec[ir.OpaqueDecl].create()
    i = 0
    while i < program.opaques.len:
        let od = unsafe: read(program.opaques.data + i)
        if ctx.selected_opaques.contains(od.linkage_name):
            opaques.push(od)
        i += 1
    var structs = vec.Vec[ir.StructDecl].create()
    i = 0
    while i < program.structs.len:
        let s = unsafe: read(program.structs.data + i)
        if ctx.selected_structs.contains(s.linkage_name):
            structs.push(s)
        i += 1
    var unions = vec.Vec[ir.UnionDecl].create()
    i = 0
    while i < program.unions.len:
        let u = unsafe: read(program.unions.data + i)
        if ctx.selected_unions.contains(u.linkage_name):
            unions.push(u)
        i += 1
    var enums = vec.Vec[ir.EnumDecl].create()
    i = 0
    while i < program.enums.len:
        let ed = unsafe: read(program.enums.data + i)
        if ctx.selected_enums.contains(ed.linkage_name):
            enums.push(ed)
        i += 1
    var variants = vec.Vec[ir.VariantDecl].create()
    i = 0
    while i < program.variants.len:
        let vd = unsafe: read(program.variants.data + i)
        if ctx.selected_variants.contains(vd.linkage_name):
            variants.push(vd)
        i += 1
    var static_asserts = vec.Vec[ir.StaticAssert].create()
    i = 0
    while i < program.static_asserts.len:
        if ctx.selected_static_asserts.contains(i):
            static_asserts.push(unsafe: read(program.static_asserts.data + i))
        i += 1
    var external_functions = vec.Vec[ir.ExternalFunction].create()
    i = 0
    while i < program.external_functions.len:
        let ext = unsafe: read(program.external_functions.data + i)
        if ctx.selected_external_functions.contains(ext.c_name):
            external_functions.push(ext)
        i += 1
    var external_globals = vec.Vec[ir.ExternalGlobal].create()
    i = 0
    while i < program.external_globals.len:
        let ext = unsafe: read(program.external_globals.data + i)
        if ctx.selected_external_globals.contains(ext.c_name):
            external_globals.push(ext)
        i += 1
    var function_attributes = vec.Vec[ir.FunctionAttributes].create()
    i = 0
    while i < program.function_attributes.len:
        let fa = unsafe: read(program.function_attributes.data + i)
        if ctx.selected_functions.contains(fa.linkage_name):
            function_attributes.push(fa)
        i += 1
    var data_attributes = vec.Vec[ir.DataAttributes].create()
    i = 0
    while i < program.data_attributes.len:
        let da = unsafe: read(program.data_attributes.data + i)
        if ctx.selected_constants.contains(da.linkage_name) or ctx.selected_globals.contains(da.linkage_name):
            data_attributes.push(da)
        i += 1
    var mono_variants = vec.Vec[ir.VariantDecl].create()
    i = 0
    while i < program.monomorphized_variants.len:
        let vd = unsafe: read(program.monomorphized_variants.data + i)
        if ctx.selected_mono_variants.contains(vd.linkage_name):
            mono_variants.push(vd)
        i += 1
    var type_aliases = vec.Vec[ir.TypeAlias].create()
    i = 0
    while i < program.type_aliases.len:
        let ta = unsafe: read(program.type_aliases.data + i)
        if ctx.selected_aliases.contains(ta.qualified_name):
            type_aliases.push(ta)
        i += 1
    return UnitView(
        module_name = string.String.from_str(unit_name),
        is_root = is_root,
        funcs = funcs,
        constants = constants,
        globals = globals,
        opaques = opaques,
        structs = structs,
        unions = unions,
        enums = enums,
        variants = variants,
        static_asserts = static_asserts,
        external_functions = external_functions,
        external_globals = external_globals,
        function_attributes = function_attributes,
        data_attributes = data_attributes,
        monomorphized_variants = mono_variants,
        type_aliases = type_aliases,
    )


## Build one closed unit view per owning module, with the root module first.
## `global_funcs` and `global_consts` are the already-reachability-pruned
## declarations that any unit may reference or define.
public function build_module_views(
    program: ir.Program,
    global_funcs: span[ir.Function],
    global_consts: span[ir.Constant],
    export_public: bool,
) -> vec.Vec[UnitView]:
    var index = make_index(program, global_funcs, global_consts)
    var root = program.module_name
    var owners = vec.Vec[string.String].create()
    var owner_seen = map_mod.Map[str, bool].create()
    add_owner(ref_of(owners), ref_of(owner_seen), root)
    var i: ptr_uint = 0
    while i < global_funcs.len:
        unsafe:
            add_owner(
                ref_of(owners),
                ref_of(owner_seen),
                owner_module(read(global_funcs.data + i).source_module, root),
            )
        i += 1
    i = 0
    while i < program.globals.len:
        unsafe:
            add_owner(
                ref_of(owners),
                ref_of(owner_seen),
                owner_module(read(program.globals.data + i).source_module, root),
            )
        i += 1
    i = 0
    while i < program.static_asserts.len:
        unsafe:
            add_owner(
                ref_of(owners),
                ref_of(owner_seen),
                owner_module(read(program.static_asserts.data + i).source_module, root),
            )
        i += 1
    i = 0
    while i < global_consts.len:
        unsafe:
            let c = read(global_consts.data + i)
            if has_any_data_attribute(program, c.linkage_name) or (
                export_public and c.public_export
            ):
                add_owner(ref_of(owners), ref_of(owner_seen), owner_module(c.source_module, root))
        i += 1
    owner_seen.release()

    var views = vec.Vec[UnitView].create()
    var ui: ptr_uint = 0
    while ui < owners.len():
        let owner_ptr = owners.get(ui) else:
            break
        let unit_name = unsafe: read(owner_ptr).as_str()
        var ctx = create_closure(unit_name, root, ref_of(index), export_public)
        # Owning-unit seeds.
        i = 0
        while i < global_funcs.len:
            unsafe:
                let f = read(global_funcs.data + i)
                if owner_module(f.source_module, root) == unit_name:
                    add_function(ref_of(ctx), i)
            i += 1
        i = 0
        while i < global_consts.len:
            unsafe:
                let c = read(global_consts.data + i)
                if owner_module(c.source_module, root) == unit_name:
                    if ui == 0 or has_any_data_attribute(
                        program, c.linkage_name
                    ) or (export_public and c.public_export):
                        add_constant(ref_of(ctx), i)
            i += 1
        i = 0
        while i < program.globals.len:
            unsafe:
                let g = read(program.globals.data + i)
                if owner_module(g.source_module, root) == unit_name:
                    add_global(ref_of(ctx), i)
            i += 1
        i = 0
        while i < program.static_asserts.len:
            unsafe:
                let assertion = read(program.static_asserts.data + i)
                if owner_module(assertion.source_module, root) == unit_name:
                    add_static_assert(ref_of(ctx), i)
            i += 1
        # Panic handlers are called only from generated mt_fatal helpers; every
        # unit needs the prototype even though only the owner emits the body.
        match program.panic_handler:
            Option.some as handler:
                match find_index(index.function_by_name, handler.value):
                    Option.some as idx_opt:
                        add_function(ref_of(ctx), idx_opt.value)
                    Option.none:
                        pass
            Option.none:
                pass
        let is_root = unit_name == root
        let view = build_view(unit_name, is_root, ref_of(ctx), program)
        views.push(view)
        release_closure(ref_of(ctx))
        ui += 1
    ui = 0
    while ui < owners.len():
        let owner_ptr = owners.get(ui) else:
            break
        unsafe: read(owner_ptr).release()
        ui += 1
    owners.release()
    release_index(ref_of(index))
    return views
