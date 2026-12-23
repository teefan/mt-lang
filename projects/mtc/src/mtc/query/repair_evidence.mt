## Binding-specific conservative repair eligibility evidence.  Resolves the
## selected declaration's semantic binding id through the analyzer facts,
## walks the parsed AST with identifier-binding ids (respecting shadowing) and
## follows local alias initializers/assignments; comments, strings and
## same-suffix names never match.

import std.map as map_mod
import std.string as string
import std.vec as vec

import mtc.parser.ast as ast
import mtc.semantic.analyzer as analyzer


struct AliasEdge:
    target_id: ptr_uint
    source_id: ptr_uint

public struct BindingEvidence:
    found: bool
    has_span_view: bool
    has_borrow_argument: bool


struct EvidenceScan:
    analysis: ptr[analyzer.Analysis]
    node_ids: map_mod.Map[ptr_uint, ptr_uint]
    alias_edges: vec.Vec[AliasEdge]
    view_ids: vec.Vec[ptr_uint]
    borrow_ids: vec.Vec[ptr_uint]


public function declaration_binding_id(
    analysis: ref[analyzer.Analysis],
    line: ptr_uint,
    column: ptr_uint,
) -> ptr_uint:
    let key = analyzer.binding_key(line, column)
    var info = unsafe: read(analysis)
    var i: ptr_uint = 0
    while i < info.declaration_sites.len():
        let sp = info.declaration_sites.get(i) else:
            break
        let site = unsafe: read(sp)
        if site.node == key:
            return site.id
        i += 1
    return 0


function evidence_node_binding_id(scan: ref[EvidenceScan], ep: ptr[ast.Expr]) -> ptr_uint:
    let key = unsafe: reinterpret[ptr_uint](ep)
    let id_ptr = read(scan).node_ids.get(key) else:
        return 0
    return unsafe: read(id_ptr)


function evidence_expr_opt_binding_id(
    scan: ref[EvidenceScan],
    ep: ptr[ast.Expr]?,
) -> ptr_uint:
    let pointed = ep else:
        return 0
    return evidence_node_binding_id(scan, pointed)


function note_borrow_identifier(
    scan: ref[EvidenceScan],
    id: ptr_uint,
    name: str,
    line: ptr_uint,
    column: ptr_uint,
) -> void:
    if id == 0:
        return
    let ap = read(scan).analysis
    var info = unsafe: read(ap)
    var i: ptr_uint = 0
    while i < info.borrow_argument_sites.len():
        let sp = info.borrow_argument_sites.get(i) else:
            break
        let site = unsafe: read(sp)
        if site.line == line and site.column == column and site.name.equal(name):
            read(scan).borrow_ids.push(id)
            return
        i += 1


function walk_expr_evidence(
    scan: ref[EvidenceScan],
    ep: ptr[ast.Expr],
    in_view: bool,
) -> void:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as ident:
                let id = evidence_node_binding_id(scan, ep)
                if id != 0:
                    if in_view:
                        read(scan).view_ids.push(id)
                    note_borrow_identifier(scan, id, ident.name, ident.line, ident.column)
            ast.Expr.expr_integer_literal:
                pass
            ast.Expr.expr_float_literal:
                pass
            ast.Expr.expr_string_literal:
                pass
            ast.Expr.expr_char_literal:
                pass
            ast.Expr.expr_bool_literal:
                pass
            ast.Expr.expr_null_literal:
                pass
            ast.Expr.expr_format_string as fs:
                var pi: ptr_uint = 0
                while pi < fs.parts.len:
                    let part = read(fs.parts.data + pi)
                    match part:
                        ast.FormatStringPart.fmt_expr as fe:
                            walk_expr_evidence(scan, fe.expression, in_view)
                        ast.FormatStringPart.fmt_text:
                            pass
                    pi += 1
            ast.Expr.expr_binary_op as bin:
                walk_expr_evidence(scan, bin.left, in_view)
                walk_expr_evidence(scan, bin.right, in_view)
            ast.Expr.expr_unary_op as un:
                walk_expr_evidence(scan, un.operand, in_view)
            ast.Expr.expr_member_access as ma:
                if ma.member_name.equal("as_span"):
                    walk_expr_evidence(scan, ma.receiver, true)
                else:
                    walk_expr_evidence(scan, ma.receiver, in_view)
            ast.Expr.expr_call as call:
                walk_expr_evidence(scan, call.callee, in_view)
                var ai: ptr_uint = 0
                while ai < call.args.len:
                    let arg = read(call.args.data + ai)
                    walk_expr_evidence(scan, arg.arg_value, in_view)
                    ai += 1
            ast.Expr.expr_index_access as ix:
                walk_expr_evidence(scan, ix.receiver, in_view)
                walk_expr_evidence(scan, ix.index, in_view)
            ast.Expr.expr_specialization as sp:
                walk_expr_evidence(scan, sp.callee, in_view)
            ast.Expr.expr_if as iff:
                walk_expr_evidence(scan, iff.condition, in_view)
                walk_expr_evidence(scan, iff.then_expr, in_view)
                walk_expr_evidence(scan, iff.else_expr, in_view)
            ast.Expr.expr_match as mm:
                walk_expr_evidence(scan, mm.scrutinee, in_view)
                var mi: ptr_uint = 0
                while mi < mm.arms.len:
                    let arm = read(mm.arms.data + mi)
                    if arm.pattern != null:
                        let pat = ptr[ast.Expr]<-arm.pattern
                        walk_expr_evidence(scan, pat, in_view)
                    walk_expr_evidence(scan, arm.value, in_view)
                    mi += 1
            ast.Expr.expr_proc as pr:
                var pi: ptr_uint = 0
                while pi < pr.method_params.len:
                    let param = read(pr.method_params.data + pi)
                    if param.default_value != null:
                        let dv = ptr[ast.Expr]<-param.default_value
                        walk_expr_evidence(scan, dv, in_view)
                    pi += 1
                walk_stmt_opt_evidence(scan, pr.body, in_view)
            ast.Expr.expr_await as aw:
                walk_expr_evidence(scan, aw.expression, in_view)
            ast.Expr.expr_detach as dt:
                walk_expr_evidence(scan, dt.expression, in_view)
            ast.Expr.expr_named as nm:
                walk_expr_evidence(scan, nm.value, in_view)
            ast.Expr.expr_range as rg:
                walk_expr_evidence(scan, rg.start_expr, in_view)
                walk_expr_evidence(scan, rg.end_expr, in_view)
            ast.Expr.expr_prefix_cast as pc:
                walk_expr_evidence(scan, pc.expression, in_view)
            ast.Expr.expr_unsafe as us:
                walk_expr_evidence(scan, us.expression, in_view)
            ast.Expr.expr_expression_list as el:
                var ei: ptr_uint = 0
                while ei < el.elements.len:
                    let ep_item = el.elements.data + ei
                    walk_expr_evidence(scan, ep_item, in_view)
                    ei += 1
            ast.Expr.expr_sizeof:
                pass
            ast.Expr.expr_alignof:
                pass
            ast.Expr.expr_offsetof:
                pass
            ast.Expr.expr_error:
                pass
            _:
                pass


function walk_expr_opt_evidence(
    scan: ref[EvidenceScan],
    ep: ptr[ast.Expr]?,
    in_view: bool,
) -> void:
    let pointed = ep else:
        return
    walk_expr_evidence(scan, pointed, in_view)


function walk_stmt_opt_evidence(
    scan: ref[EvidenceScan],
    sp: ptr[ast.Stmt]?,
    in_view: bool,
) -> void:
    let pointed = sp else:
        return
    walk_stmt_evidence(scan, pointed, in_view)


function walk_stmt_evidence(
    scan: ref[EvidenceScan],
    sp: ptr[ast.Stmt],
    in_view: bool,
) -> void:
    unsafe:
        match read(sp):
            ast.Stmt.stmt_block as blk:
                var i: ptr_uint = 0
                while i < blk.statements.len:
                    let item = blk.statements.data + i
                    walk_stmt_evidence(scan, item, in_view)
                    i += 1
            ast.Stmt.stmt_local as loc:
                if loc.value != null:
                    let decl_id = declaration_binding_id(
                        ref_of(read(read(scan).analysis)), loc.line, loc.column,
                    )
                    let source_id = evidence_expr_opt_binding_id(scan, loc.value)
                    if decl_id != 0 and source_id != 0:
                        read(scan).alias_edges.push(AliasEdge(
                            target_id = decl_id, source_id = source_id,
                        ))
                    walk_expr_opt_evidence(scan, loc.value, in_view)
                walk_stmt_opt_evidence(scan, loc.else_body, in_view)
            ast.Stmt.stmt_assignment as asg:
                let target_id = evidence_node_binding_id(scan, asg.target)
                let source_id = evidence_node_binding_id(scan, asg.value)
                if target_id != 0 and source_id != 0 and asg.operator.equal("="):
                    read(scan).alias_edges.push(AliasEdge(
                        target_id = target_id, source_id = source_id,
                    ))
                walk_expr_evidence(scan, asg.target, in_view)
                walk_expr_evidence(scan, asg.value, in_view)
            ast.Stmt.stmt_if as iff:
                var bi: ptr_uint = 0
                while bi < iff.branches.len:
                    let branch = read(iff.branches.data + bi)
                    walk_expr_evidence(scan, branch.condition, in_view)
                    walk_stmt_opt_evidence(scan, branch.body, in_view)
                    bi += 1
                walk_stmt_opt_evidence(scan, iff.else_body, in_view)
            ast.Stmt.stmt_while as wh:
                walk_expr_evidence(scan, wh.condition, in_view)
                walk_stmt_opt_evidence(scan, wh.body, in_view)
            ast.Stmt.stmt_for as fr:
                var fi: ptr_uint = 0
                while fi < fr.iterables.len:
                    let item = fr.iterables.data + fi
                    walk_expr_evidence(scan, item, in_view)
                    fi += 1
                walk_stmt_opt_evidence(scan, fr.body, in_view)
            ast.Stmt.stmt_match as mt:
                walk_expr_evidence(scan, mt.scrutinee, in_view)
                var mi: ptr_uint = 0
                while mi < mt.arms.len:
                    let arm = read(mt.arms.data + mi)
                    if arm.pattern != null:
                        let pat = ptr[ast.Expr]<-arm.pattern
                        walk_expr_evidence(scan, pat, in_view)
                    walk_stmt_opt_evidence(scan, arm.body, in_view)
                    mi += 1
            ast.Stmt.stmt_ret as ret:
                walk_expr_opt_evidence(scan, ret.value, in_view)
            ast.Stmt.stmt_break:
                pass
            ast.Stmt.stmt_continue:
                pass
            ast.Stmt.stmt_pass:
                pass
            ast.Stmt.stmt_defer as df:
                walk_expr_opt_evidence(scan, df.expression, in_view)
                walk_stmt_opt_evidence(scan, df.body, in_view)
            ast.Stmt.stmt_unsafe as un:
                walk_stmt_opt_evidence(scan, un.body, in_view)
            ast.Stmt.stmt_expression as ex:
                walk_expr_evidence(scan, ex.expression, in_view)
            ast.Stmt.stmt_static_assert as sa:
                walk_expr_evidence(scan, sa.condition, in_view)
                walk_expr_opt_evidence(scan, sa.message, in_view)
            ast.Stmt.stmt_emit as em:
                if em.declaration != null:
                    let d = ptr[ast.Decl]<-em.declaration
                    walk_decl_evidence(scan, d)
            ast.Stmt.stmt_when as wn:
                walk_expr_evidence(scan, wn.discriminant, in_view)
                var wi: ptr_uint = 0
                while wi < wn.branches.len:
                    let branch = read(wn.branches.data + wi)
                    walk_expr_evidence(scan, branch.pattern, in_view)
                    var si: ptr_uint = 0
                    while si < branch.body.len:
                        let item = branch.body.data + si
                        walk_stmt_evidence(scan, item, in_view)
                        si += 1
                    wi += 1
                walk_stmt_opt_evidence(scan, wn.else_body, in_view)
            ast.Stmt.stmt_parallel_block as pb:
                var pi: ptr_uint = 0
                while pi < pb.bodies.len:
                    let item = pb.bodies.data + pi
                    walk_stmt_evidence(scan, item, in_view)
                    pi += 1
            ast.Stmt.stmt_gather as ga:
                var gi: ptr_uint = 0
                while gi < ga.handles.len:
                    let item = ga.handles.data + gi
                    walk_expr_evidence(scan, item, in_view)
                    gi += 1
            ast.Stmt.stmt_error:
                pass
            ast.Stmt.stmt_error_block as eb:
                walk_stmt_opt_evidence(scan, eb.body, in_view)


function walk_params_evidence(scan: ref[EvidenceScan], params: span[ast.Param]) -> void:
    var i: ptr_uint = 0
    while i < params.len:
        let pp = unsafe: params.data + i
        let param = unsafe: read(pp)
        walk_expr_opt_evidence(scan, param.default_value, false)
        i += 1


function walk_decl_evidence(scan: ref[EvidenceScan], dp: ptr[ast.Decl]) -> void:
    unsafe:
        match read(dp):
            ast.Decl.decl_const as c:
                walk_expr_opt_evidence(scan, c.value, false)
                walk_stmt_opt_evidence(scan, c.block_body, false)
            ast.Decl.decl_var as v:
                walk_expr_opt_evidence(scan, v.value, false)
            ast.Decl.decl_function as f:
                walk_params_evidence(scan, f.method_params)
                walk_stmt_opt_evidence(scan, f.body, false)
            ast.Decl.decl_struct as st:
                var ei: ptr_uint = 0
                while ei < st.struct_events.len:
                    let dp_item = st.struct_events.data + ei
                    walk_decl_evidence(scan, dp_item)
                    ei += 1
                var ni: ptr_uint = 0
                while ni < st.nested_types.len:
                    let dp_item = st.nested_types.data + ni
                    walk_decl_evidence(scan, dp_item)
                    ni += 1
            ast.Decl.decl_union:
                pass
            ast.Decl.decl_enum as en:
                var ei: ptr_uint = 0
                while ei < en.enum_members.len:
                    let member = read(en.enum_members.data + ei)
                    walk_expr_opt_evidence(scan, member.value, false)
                    ei += 1
            ast.Decl.decl_flags as fl:
                var fi: ptr_uint = 0
                while fi < fl.flags_members.len:
                    let member = read(fl.flags_members.data + fi)
                    walk_expr_opt_evidence(scan, member.value, false)
                    fi += 1
            ast.Decl.decl_variant:
                pass
            ast.Decl.decl_opaque:
                pass
            ast.Decl.decl_type_alias:
                pass
            ast.Decl.decl_interface:
                pass
            ast.Decl.decl_extending_block as ext:
                var mi: ptr_uint = 0
                while mi < ext.methods.len:
                    let method = read(ext.methods.data + mi)
                    walk_params_evidence(scan, method.method_params)
                    walk_stmt_opt_evidence(scan, method.body, false)
                    mi += 1
            ast.Decl.decl_extern_function as ef:
                walk_expr_opt_evidence(scan, ef.mapping, false)
            ast.Decl.decl_foreign_function as ff:
                walk_expr_evidence(scan, ff.mapping, false)
            ast.Decl.decl_event:
                pass
            ast.Decl.decl_static_assert as sa:
                walk_expr_evidence(scan, sa.condition, false)
                walk_expr_opt_evidence(scan, sa.message, false)
            ast.Decl.decl_when as wn:
                walk_expr_evidence(scan, wn.discriminant, false)
                var wi: ptr_uint = 0
                while wi < wn.branches.len:
                    let branch = read(wn.branches.data + wi)
                    walk_expr_evidence(scan, branch.pattern, false)
                    var di: ptr_uint = 0
                    while di < branch.body.len:
                        let dp_item = branch.body.data + di
                        walk_decl_evidence(scan, dp_item)
                        di += 1
                    wi += 1
                var ei: ptr_uint = 0
                while ei < wn.else_body.len:
                    let dp_item = wn.else_body.data + ei
                    walk_decl_evidence(scan, dp_item)
                    ei += 1
            ast.Decl.decl_attribute as at:
                walk_params_evidence(scan, at.attr_params)
            ast.Decl.decl_import:
                pass
            ast.Decl.decl_link:
                pass
            ast.Decl.decl_include:
                pass
            ast.Decl.decl_compiler_flag:
                pass


function id_list_contains(ids: ref[vec.Vec[ptr_uint]], wanted: ptr_uint) -> bool:
    var i: ptr_uint = 0
    while i < ids.len():
        let ip = ids.get(i) else:
            break
        if unsafe: read(ip) == wanted:
            return true
        i += 1
    return false


function any_id_in_aliases(
    ids: ref[vec.Vec[ptr_uint]],
    aliases: ref[vec.Vec[ptr_uint]],
) -> bool:
    var i: ptr_uint = 0
    while i < ids.len():
        let ip = ids.get(i) else:
            break
        if id_list_contains(aliases, unsafe: read(ip)):
            return true
        i += 1
    return false


## Binding-specific conservative evidence for one prefer-let candidate:
## resolves the declaration binding id, follows semantic identifier uses and
## local/assignment aliases, and declines when any alias is used as the
## receiver of `.as_span()` or passed to an implicit `ref[T]`/mutable `span[T]`
## parameter.  Uses the analyzer's binding ids, so comments, strings, similar
## names and shadowed spellings do not affect the decision.
public function binding_evidence(
    analysis: ref[analyzer.Analysis],
    line: ptr_uint,
    column: ptr_uint,
) -> BindingEvidence:
    let target_id = declaration_binding_id(analysis, line, column)
    if target_id == 0:
        return BindingEvidence(found = false, has_span_view = false, has_borrow_argument = false)
    var scan = EvidenceScan(
        analysis = ptr_of(analysis),
        node_ids = map_mod.Map[ptr_uint, ptr_uint].create(),
        alias_edges = vec.Vec[AliasEdge].create(),
        view_ids = vec.Vec[ptr_uint].create(),
        borrow_ids = vec.Vec[ptr_uint].create(),
    )
    var info = unsafe: read(analysis)
    var si: ptr_uint = 0
    while si < info.identifier_sites.len():
        let sp = info.identifier_sites.get(si) else:
            break
        let site = unsafe: read(sp)
        scan.node_ids.set(site.node, site.id)
        si += 1
    var file = info.source_file
    var di: ptr_uint = 0
    while di < file.imports.len:
        let dp = unsafe: file.imports.data + di
        walk_decl_evidence(ref_of(scan), dp)
        di += 1
    di = 0
    while di < file.directives.len:
        let dp = unsafe: file.directives.data + di
        walk_decl_evidence(ref_of(scan), dp)
        di += 1
    di = 0
    while di < file.declarations.len:
        let dp = unsafe: file.declarations.data + di
        walk_decl_evidence(ref_of(scan), dp)
        di += 1

    var aliases = vec.Vec[ptr_uint].create()
    aliases.push(target_id)
    var changed = true
    while changed:
        changed = false
        var ei: ptr_uint = 0
        while ei < scan.alias_edges.len():
            let ep = scan.alias_edges.get(ei) else:
                break
            let edge = unsafe: read(ep)
            if (
                id_list_contains(ref_of(aliases), edge.source_id)
                and not id_list_contains(ref_of(aliases), edge.target_id)
            ):
                aliases.push(edge.target_id)
                changed = true
            ei += 1
    let has_view = any_id_in_aliases(ref_of(scan.view_ids), ref_of(aliases))
    let has_borrow = any_id_in_aliases(ref_of(scan.borrow_ids), ref_of(aliases))
    aliases.release()
    scan.borrow_ids.release()
    scan.view_ids.release()
    scan.alias_edges.release()
    scan.node_ids.release()
    return BindingEvidence(
        found = true,
        has_span_view = has_view,
        has_borrow_argument = has_borrow,
    )
