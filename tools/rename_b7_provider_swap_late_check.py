#!/usr/bin/env python3
"""B7 late provider-swap: coherent wrong-provider plan reaches candidate verifier and is rejected at cursor bound-key comparison."""
import json, os, subprocess, sys, tempfile
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def _no_dup(pairs):
    out={}
    for k,v in pairs:
        if k in out: raise AssertionError(f"duplicate JSON key: {k}")
        out[k]=v
    return out

def parse_frames_and_tail(raw: bytes):
    frames=[]; pos=0; n=len(raw)
    while pos < n and raw[pos:pos+16] == b"Content-Length: ":
        hdr_end = raw.find(b"\r\n\r\n", pos)
        if hdr_end < 0: raise AssertionError("unterminated header")
        cl = int(raw[pos+16:hdr_end].decode("ascii").strip())
        body_start = hdr_end+4; body_end = body_start+cl
        if body_end > n: raise AssertionError("truncated body")
        frames.append(json.loads(raw[body_start:body_end].decode("utf-8"), object_pairs_hook=_no_dup))
        pos = body_end
    return frames, raw[pos:].decode("utf-8", errors="replace").strip()

def run_case(exe, method, open_order):
    with tempfile.TemporaryDirectory(prefix="mt_b7_swaplate_") as td:
        r=os.path.join(td,"r"); os.makedirs(r)
        if method:
            left = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
            right = left
            main = "import left as a\n\nfunction main() -> int:\n    let x = a.Box(base = 3)\n    return x.BONUS()\n"
            main2 = "import right as b\n\nfunction main() -> int:\n    let y = b.Box(base = 5)\n    return y.BONUS()\n"
            use_line=5; use_col=14; use_len=5
            decl_line=5; decl_col=21
        else:
            left = "public function BONUS() -> int:\n    return 4\n"
            right = left
            main = "import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n"
            main2 = "import right as b\n\nfunction main() -> int:\n    return b.BONUS()\n"
            use_line=4; use_col=14; use_len=5
            decl_line=1; decl_col=17
        for n,t in [('left.mt',left),('right.mt',right),('main.mt',main),('main2.mt',main2)]:
            with open(os.path.join(r,n),'w') as f: f.write(t)
        order = list(open_order)
        src = r'''
import std.json as json
import std.stdio as stdio
import std.string as string
import std.vec as vec
import mtc.lsp.navigation as navigation
import mtc.lsp.rename as rename
import mtc.lsp.workspace as workspace
import mtc.lsp.uri as uri
import mtc.lsp.utils as utils
import mtc.query.rename as query_rename
import mtc.semantic.analyzer as analyzer

function doc_index_by_path(snap: ref[navigation.FrozenProgramSnapshot], path: str) -> ptr_uint:
    var i: ptr_uint = 0
    while i < snap.docs.len():
        let d = unsafe: read(snap.docs.data + i)
        if d.path.as_str().equal(path) or d.canonical_path.as_str().equal(path):
            return i
        i += 1
    return snap.docs.len()

function find_key_for_decl(ws: ref[workspace.Workspace], snap: ref[navigation.FrozenProgramSnapshot], provider_idx: ptr_uint, name: str, decl_line: ptr_uint, decl_col: ptr_uint) -> Option[analyzer.CallableDeclKey]:
    let doc = unsafe: read(snap.docs.data + provider_idx)
    let entry_opt = workspace.analysis_entry_for(ws, doc.path.as_str()) else:
        return Option[analyzer.CallableDeclKey].none
    let entry = unsafe: read(entry_opt)
    var ana = entry.analysis
    var i: ptr_uint = 0
    while i < ana.callable_decls.len():
        let d = unsafe: read(ana.callable_decls.data + i)
        if d.name.equal(name) and d.line == decl_line and d.column == decl_col:
            return Option[analyzer.CallableDeclKey].some(value = d)
        i += 1
    return Option[analyzer.CallableDeclKey].none

function build_plan(
    ws: ref[workspace.Workspace],
    snap: ref[navigation.FrozenProgramSnapshot],
    provider_idx: ptr_uint,
    target_key: analyzer.CallableDeclKey,
    name: str,
    new_name: str,
) -> rename.RenamePlan:
    var plan = rename.RenamePlan(
        callable = true, edits = vec.Vec[rename.RenamePlanEdit].create(),
        old_name = name, new_name = new_name, decl_doc_index = provider_idx,
        decl_line = target_key.line, decl_column = target_key.column,
        has_decl = false, validated = false,
    )
    var incomplete = false
    var partial = false
    var collision = false
    rename.collect_callable_plan_edits(ws, snap, ref_of(plan), target_key, name, new_name, provider_idx, ref_of(incomplete), ref_of(partial), ref_of(collision))
    return plan

function main() -> int:
    let left_p = "__ROOT__/left.mt"
    let left_u = "file://__ROOT__/left.mt"
    let right_p = "__ROOT__/right.mt"
    let right_u = "file://__ROOT__/right.mt"
    let main_p = "__ROOT__/main.mt"
    let main_u = "file://__ROOT__/main.mt"
    let main2_p = "__ROOT__/main2.mt"
    let main2_u = "file://__ROOT__/main2.mt"
    let left_s = "__LEFT__"
    let right_s = "__RIGHT__"
    let main_s = "__MAIN__"
    let main2_s = "__MAIN2__"
    var ws = workspace.Workspace.create("__ROOT__")
    defer: ws.release()
    ws.set_root("__ROOT__")
    __OPEN__
    ws.set_document_version(left_p, 1)
    ws.set_document_version(right_p, 1)
    ws.set_document_version(main_p, 1)
    ws.set_document_version(main2_p, 1)

    # Controls via normal handler (must be complete).
    rename.handle_rename(ref_of(ws), main_u, __USE_LINE0__, __USE_COL0__, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc())
    rename.handle_rename(ref_of(ws), main2_u, __USE_LINE0__, __USE_COL0__, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc())

    # Build coherent left plan/snapshot.
    let paths = ws.open_paths_in_order()
    var snap_l = navigation.build_frozen_program_snapshot(ws, left_p, paths)
    defer: snap_l.release()
    let left_idx = snap_l.provider_index
    let main_idx = doc_index_by_path(ref_of(snap_l), main_p)
    let main2_idx = doc_index_by_path(ref_of(snap_l), main2_p)
    if left_idx >= snap_l.docs.len() or main_idx >= snap_l.docs.len() or main2_idx >= snap_l.docs.len():
        stdio.print("FAIL missing doc\n")
        return 2
    let lk_opt = find_key_for_decl(ref_of(ws), ref_of(snap_l), left_idx, "BONUS", __DECL_LINE__, __DECL_COL__)
    if lk_opt.is_none():
        stdio.print("FAIL no left key\n")
        return 3
    let lk = lk_opt.unwrap()
    var plan_l = build_plan(ref_of(ws), ref_of(snap_l), left_idx, lk, "BONUS", "REWARD")
    defer: plan_l.edits.release()
    if not plan_l.has_decl or plan_l.edits.len() == 0:
        stdio.print("FAIL left plan\n")
        return 4
    var req_l = rename.CallableRequest(
        request_path = string.String.from_str(main_p),
        request_doc_index = main_idx,
        request_line = __USE_LINE__,
        request_column = __USE_COL__,
        request_length = __USE_LEN__,
        provider_path = string.String.from_str(left_p),
        provider_canonical_path = string.String.from_str(left_p),
        decl_line = __DECL_LINE__,
        decl_column = __DECL_COL__,
        old_name = string.String.from_str("BONUS"),
        new_name = string.String.from_str("REWARD"),
        kind = lk.kind,
        owner_module = string.String.from_str(lk.owner_module),
        owner_name = string.String.from_str(lk.owner_name),
    )
    defer: req_l.release()
    if not plan_l.has_decl:
        stdio.print("FAIL left plan no decl\n")
        return 50
    if plan_l.edits.len() == 0:
        stdio.print("FAIL left plan no edits\n")
        return 51
    if not rename.validate_rename_plan(ref_of(plan_l), ref_of(snap_l)):
        stdio.print("FAIL left validate\n")
        return 5
    var h_ok = rename.make_rename_test_hook(rename.FAULT_NONE)
    defer: rename.release_rename_test_hook(ref_of(h_ok))
    let ok = rename.verify_rename_plan_original_vs_candidate(ref_of(snap_l), ref_of(plan_l), ptr_of(h_ok), ptr_of(req_l))
    if not ok:
        stdio.print("FAIL left control verify\n")
        return 6

    # Cross: keep left coherent plan/provider, but request cursor is right importer call (main2).
    var req_cross = rename.CallableRequest(
        request_path = string.String.from_str(main2_p),
        request_doc_index = main2_idx,
        request_line = __USE_LINE__,
        request_column = __USE_COL__,
        request_length = __USE_LEN__,
        provider_path = string.String.from_str(left_p),
        provider_canonical_path = string.String.from_str(left_p),
        decl_line = __DECL_LINE__,
        decl_column = __DECL_COL__,
        old_name = string.String.from_str("BONUS"),
        new_name = string.String.from_str("REWARD"),
        kind = lk.kind,
        owner_module = string.String.from_str(lk.owner_module),
        owner_name = string.String.from_str(lk.owner_name),
    )
    defer: req_cross.release()
    var h_cross = rename.make_rename_test_hook(rename.FAULT_NONE)
    defer: rename.release_rename_test_hook(ref_of(h_cross))
    let crossed = rename.verify_rename_plan_original_vs_candidate(ref_of(snap_l), ref_of(plan_l), ptr_of(h_cross), ptr_of(req_cross))
    if crossed:
        stdio.print("FAIL cross accepted\n")
        return 7
    if h_cross.candidate_entries != 1 or h_cross.candidate_completions != 1:
        stdio.print("FAIL cross counters\n")
        return 8

    # Negative control: if we don't substitute (use matching req_l) it must pass.
    var h_ctrl = rename.make_rename_test_hook(rename.FAULT_NONE)
    defer: rename.release_rename_test_hook(ref_of(h_ctrl))
    let ctrl = rename.verify_rename_plan_original_vs_candidate(ref_of(snap_l), ref_of(plan_l), ptr_of(h_ctrl), ptr_of(req_l))
    if not ctrl:
        stdio.print("FAIL control not accepted\n")
        return 9

    stdio.print("PASS late-swap\n")
    return 0
'''
        def esc(s):
            return s.replace('\\','\\\\').replace('"','\\"').replace('\n','\\n')
        def emit(case_name, lp,lu,ls, rp,ru,rs, mp,mu,ms, m2p,m2u,m2s, order_names):
            opens = []
            name_to_var = {lp:'left', rp:'right', mp:'main', m2p:'main2'}
            # but easier map by basename
            by_base = {os.path.basename(lp):'left', os.path.basename(rp):'right', os.path.basename(mp):'main', os.path.basename(m2p):'main2'}
            for name in order_names:
                var = by_base[name]
                opens.append(f'    ws.open({var}_u, {var}_s)')
            open_block = "\n".join(opens).strip()
            ss = src.replace('__ROOT__', r)
            ss = ss.replace('__LEFT__', esc(ls))
            ss = ss.replace('__RIGHT__', esc(rs))
            ss = ss.replace('__MAIN__', esc(ms))
            ss = ss.replace('__MAIN2__', esc(m2s))
            ss = ss.replace('__OPEN__', open_block)
            ss = ss.replace('__USE_LINE0__', str(use_line-1))
            ss = ss.replace('__USE_COL0__', str(use_col-1))
            ss = ss.replace('__USE_LINE__', str(use_line))
            ss = ss.replace('__USE_COL__', str(use_col))
            ss = ss.replace('__USE_LEN__', str(use_len))
            ss = ss.replace('__DECL_LINE__', str(decl_line))
            ss = ss.replace('__DECL_COL__', str(decl_col))
            # fix the path constants in the probe too (they were hardcoded names)
            ss = ss.replace('let left_p = "'+r+'/left.mt"', f'let left_p = "{lp}"')
            ss = ss.replace('let left_u = "file://'+r+'/left.mt"', f'let left_u = "{lu}"')
            ss = ss.replace('let right_p = "'+r+'/right.mt"', f'let right_p = "{rp}"')
            ss = ss.replace('let right_u = "file://'+r+'/right.mt"', f'let right_u = "{ru}"')
            ss = ss.replace('let main_p = "'+r+'/main.mt"', f'let main_p = "{mp}"')
            ss = ss.replace('let main_u = "file://'+r+'/main.mt"', f'let main_u = "{mu}"')
            ss = ss.replace('let main2_p = "'+r+'/main2.mt"', f'let main2_p = "{m2p}"')
            ss = ss.replace('let main2_u = "file://'+r+'/main2.mt"', f'let main2_u = "{m2u}"')
            probe_mt=os.path.join(td,case_name+'.mt'); probe_bin=os.path.join(td,case_name)
            with open(probe_mt,'w') as f: f.write(ss)
            b=subprocess.run([exe,'build',probe_mt,'-I',REPO,'-I',os.path.join(REPO,'projects/mtc/src'),'--single-file','--no-cache','-o',probe_bin],capture_output=True,text=True,timeout=180)
            if b.returncode!=0:
                raise AssertionError(f"build failed ({case_name} {method},{open_order}):\n{b.stdout}\n{b.stderr}")
            rrun=subprocess.run([probe_bin],capture_output=True,timeout=120)
            if rrun.returncode!=0:
                raise AssertionError(f"run failed ({case_name} {method},{open_order}) rc={rrun.returncode}:\n{rrun.stdout.decode(errors='replace')}\n{rrun.stderr.decode(errors='replace')}")
            frames, tail = parse_frames_and_tail(rrun.stdout)
            if tail != 'PASS late-swap':
                raise AssertionError(f"bad tail {tail!r} ({case_name} {method},{open_order})\n{rrun.stdout.decode(errors='replace')}")
            if len(frames) != 2:
                raise AssertionError(f"expected 2 control frames got {len(frames)}: {frames}")
            for i,label in enumerate(['control-a','control-b']):
                res=frames[i].get('result')
                if not isinstance(res, dict) or 'changes' not in res:
                    raise AssertionError(f"{label} not complete: {frames[i]}")
            print(f"PASS late-swap {case_name} method={method} order={open_order[0]}")
        # forward: left plan crossed with right cursor
        emit('forward', os.path.join(r,'left.mt'), 'file://'+os.path.join(r,'left.mt'), left,
             os.path.join(r,'right.mt'), 'file://'+os.path.join(r,'right.mt'), right,
             os.path.join(r,'main.mt'), 'file://'+os.path.join(r,'main.mt'), main,
             os.path.join(r,'main2.mt'), 'file://'+os.path.join(r,'main2.mt'), main2,
             order)
        # reverse: right plan crossed with left cursor
        emit('reverse', os.path.join(r,'right.mt'), 'file://'+os.path.join(r,'right.mt'), right,
             os.path.join(r,'left.mt'), 'file://'+os.path.join(r,'left.mt'), left,
             os.path.join(r,'main2.mt'), 'file://'+os.path.join(r,'main2.mt'), main2,
             os.path.join(r,'main.mt'), 'file://'+os.path.join(r,'main.mt'), main,
             order)

def run(exe):
    for method in (False, True):
        for order in (['left.mt','right.mt','main.mt','main2.mt'], ['main2.mt','main.mt','right.mt','left.mt']):
            run_case(exe, method, order)
    print("PASS provider-swap late verifier (free+method, both orders, cross rejected at cursor bound-key, 1/1 counters, controls complete)")

if __name__=='__main__':
    if len(sys.argv)<2:
        print('usage: rename_b7_provider_swap_late_check.py /abs/path/to/mtc', file=sys.stderr); sys.exit(2)
    run(sys.argv[1])
