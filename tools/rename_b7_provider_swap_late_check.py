#!/usr/bin/env python3
"""B7 late provider-swap: shared-importer crossings prove original-key mismatch
with observation; separate-importer case proves distinct origin-not-visited refusal."""
from rename_b7_control import strict_changes
import json, os, subprocess, sys, tempfile
from contextlib import ExitStack
REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def _no_dup(pairs):
    out = {}
    for k, v in pairs:
        if k in out:
            raise AssertionError(f"duplicate JSON key: {k}")
        out[k] = v
    return out

def parse_frames_and_tail(raw: bytes):
    frames = []
    pos = 0
    n = len(raw)
    while pos < n and raw[pos:pos+16] == b"Content-Length: ":
        hdr_end = raw.find(b"\r\n\r\n", pos)
        if hdr_end < 0:
            raise AssertionError("unterminated header")
        cl = int(raw[pos+16:hdr_end].decode("ascii").strip())
        body_start = hdr_end + 4
        body_end = body_start + cl
        if body_end > n:
            raise AssertionError("truncated body")
        frames.append(json.loads(raw[body_start:body_end].decode("utf-8"), object_pairs_hook=_no_dup))
        pos = body_end
    return frames, raw[pos:].decode("utf-8", errors="replace").strip()

def uri_for(path):
    return "file://" + path

def apply_edits_to_text(text, edits):
    # edits: list of dicts with range/newText (UTF-16 positions)
    # apply in reverse document order
    def key(e):
        s = e["range"]["start"]
        return (s["line"], s["character"])
    for e in sorted(edits, key=key, reverse=True):
        lines = text.split("\n")
        s = e["range"]["start"]; en = e["range"]["end"]
        def off(line_idx, char_u16):
            if line_idx >= len(lines):
                line_idx = len(lines) - 1
            line = lines[line_idx]
            # convert utf-16 units to python char index
            units = 0
            i = 0
            for ch in line:
                u = 2 if ord(ch) > 0xFFFF else 1
                if units + u > char_u16:
                    break
                units += u
                i += 1
                if units == char_u16:
                    break
            return sum(len(l) + 1 for l in lines[:line_idx]) + i
        so = off(s["line"], s["character"])
        eo = off(en["line"], en["character"])
        text = text[:so] + e["newText"] + text[eo:]
    return text

def compile_and_run(sources, root, exe, label):
    with tempfile.TemporaryDirectory(prefix="mt_b7_late_build_") as td:
        for name, src in sources.items():
            p = os.path.join(td, name)
            os.makedirs(os.path.dirname(p), exist_ok=True)
            with open(p, "w") as f:
                f.write(src)
        # compile each distinct control output (the main/importer files that form programs)
        # the fixture programs are main.mt importing left.mt and/or right.mt
        mains = [n for n in sources if n.startswith("main")]
        for m in mains:
            cmd = [exe, "build", os.path.join(td, m), "-I", td, "-o", os.path.join(td, m.replace('.mt', '.bin')), "--no-cache"]
            b = subprocess.run(cmd, capture_output=True, text=True, timeout=180)
            if b.returncode != 0:
                raise AssertionError(f"{label}: compile {m} failed:\n{b.stdout}\n{b.stderr}")
            r = subprocess.run([os.path.join(td, m.replace('.mt','.bin'))], capture_output=True, text=True, timeout=60)
            if r.returncode != 8:
                raise AssertionError(f"{label}: run {m} rc={r.returncode} stdout={r.stdout!r} stderr={r.stderr!r}")

def line_col_u16(text, needle, nth=0):
    # returns (line, col_u16) of nth occurrence of needle
    count = 0
    line = 0
    col = 0
    i = 0
    while i <= len(text) - len(needle):
        if text[i:i+len(needle)] == needle:
            if count == nth:
                # compute utf-16 col
                line_text = text[:i].split("\n")[-1]
                u16 = sum(2 if ord(ch) > 0xFFFF else 1 for ch in line_text)
                line_no = text[:i].count("\n")
                return line_no, u16
            count += 1
        i += 1
    raise AssertionError(f"needle not found nth={nth}: {needle!r}")

def expected_edit(uri, line, col, old_len, new_text):
    return (uri, line, col, line, col + old_len, new_text)

def make_sources(kind, shared):
    if kind == "function":
        left = "public function BONUS() -> int:\n    return 3\n"
        right = "public function BONUS() -> int:\n    return 5\n"
        if shared:
            main = "import left as a\nimport right as b\n\nfunction main() -> int:\n    return a.BONUS() + b.BONUS()\n"
            mains = {"main.mt": main}
        else:
            left = "public function BONUS() -> int:\n    return 8\n"
            right = "public function BONUS() -> int:\n    return 8\n"
            main = "import left as a\n\nfunction main() -> int:\n    return a.BONUS()\n"
            main2 = "import right as b\n\nfunction main() -> int:\n    return b.BONUS()\n"
            mains = {"main.mt": main, "main2.mt": main2}
        decl_line, decl_col, decl_len = 1, 17, 5
    else:
        left = "public struct Box:\n    base: int\n\nextending Box:\n    public function BONUS() -> int:\n        return this.base\n"
        right = left
        if shared:
            main = ("import left as a\nimport right as b\n\nfunction main() -> int:\n"
                    "    let x = a.Box(base = 3)\n    let y = b.Box(base = 5)\n"
                    "    return x.BONUS() + y.BONUS()\n")
            mains = {"main.mt": main}
        else:
            main = ("import left as a\n\nfunction main() -> int:\n"
                    "    let x = a.Box(base = 8)\n    return x.BONUS()\n")
            main2 = ("import right as b\n\nfunction main() -> int:\n"
                     "    let y = b.Box(base = 8)\n    return y.BONUS()\n")
            mains = {"main.mt": main, "main2.mt": main2}
        decl_line, decl_col, decl_len = 5, 21, 5
    sources = {"left.mt": left, "right.mt": right}
    sources.update(mains)
    return sources, decl_line, decl_col, decl_len

def find_use(text, alias, name="BONUS"):
    needle = alias + "." + name
    idx = text.find(needle)
    if idx < 0:
        raise AssertionError("not found")
    line0 = text[:idx].count("\n")
    line_start = text.rfind("\n", 0, idx) + 1
    col0 = (idx - line_start) + len(alias) + 1  # 0-based col of name within line
    return line0, col0

def collect_suite(kind, shared, stack):
    sources, decl_line, decl_col, decl_len = make_sources(kind, shared)
    left = sources["left.mt"]; right = sources["right.mt"]
    # compute use positions
    if shared:
        main = sources["main.mt"]
        if kind == "function":
            a_line0, a_col0 = find_use(main, "a")
            b_line0, b_col0 = find_use(main, "b")
        else:
            a_line0, a_col0 = find_use(main, "x")
            b_line0, b_col0 = find_use(main, "y")
        # two controls/crossings
        cases = [
            ("left", "main.mt", a_line0, a_col0, "main.mt", b_line0, b_col0),
            ("right", "main.mt", b_line0, b_col0, "main.mt", a_line0, a_col0),
        ]
        open_orders = [["left.mt","right.mt","main.mt"], ["main.mt","right.mt","left.mt"]]
    else:
        main = sources["main.mt"]; main2 = sources["main2.mt"]
        if kind == "function":
            a_line0, a_col0 = find_use(main, "a")
            b_line0, b_col0 = find_use(main2, "b")
        else:
            a_line0, a_col0 = find_use(main, "x")
            b_line0, b_col0 = find_use(main2, "y")
        cases = [
            ("left", "main.mt", a_line0, a_col0, "main2.mt", b_line0, b_col0),
            ("right", "main2.mt", b_line0, b_col0, "main.mt", a_line0, a_col0),
        ]
        open_orders = [["left.mt","right.mt","main.mt","main2.mt"], ["main2.mt","main.mt","right.mt","left.mt"]]

    td = stack.enter_context(tempfile.TemporaryDirectory(prefix="mt_b7_late_"))
    root = os.path.join(td, "r")
    os.makedirs(root)
    def prepare_scenarios():

        # Expected LSP results for controls
        def expected_for(provider_name, importer_name, importer_text, alias):
            prov_file = provider_name + ".mt"
            prov_uri = uri_for(os.path.join(root, prov_file))
            imp_uri = uri_for(os.path.join(root, importer_name))
            # provider decl
            prov_text = sources[prov_file]
            p_line0, p_col0 = line_col_u16(prov_text, "BONUS", 0)
            edits = [expected_edit(prov_uri, p_line0, p_col0, 5, "REWARD")]
            # importer uses
            # find all alias.BONUS in importer
            needle = alias + ".BONUS"
            start = 0
            seen_imp = False
            while True:
                idx = importer_text.find(needle, start)
                if idx < 0: break
                line0 = importer_text[:idx].count("\n")
                col16 = sum(2 if ord(ch) > 0xFFFF else 1 for ch in importer_text[:idx].split("\n")[-1]) + len(alias) + 1
                edits.append(expected_edit(imp_uri, line0, col16, 5, "REWARD"))
                seen_imp = True
                start = idx + 1
            return sorted(edits)

        scenarios = []
        # Build one probe per kind/shared suite that runs all.
        probe = r'''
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
    if incomplete or partial or collision:
        plan.has_decl = false
    return plan
'''
        # We'll generate the main function per scenario.
        # But easier to just generate a python-driven set of probes: one per (direction,order).
        # That is 4 per suite which is fine.
        total_frames = []
        for provider_name, req_importer, req_l0, req_c0, cross_importer, cross_l0, cross_c0 in cases:
            provider_file = provider_name + ".mt"
            other_provider = "right.mt" if provider_name == "left" else "left.mt"
            alias = "a" if provider_name == "left" else "b"
            use_receiver = alias if kind == "function" else ("x" if provider_name == "left" else "y")
            # expected control edits
            prov_uri = uri_for(os.path.join(root, provider_file))
            imp_uri = uri_for(os.path.join(root, req_importer))
            expected = expected_for(provider_name, req_importer, sources[req_importer], use_receiver)
            # also cross control (the other direction) is run as a separate case
            for order in open_orders:
                # build probe
                ss = probe
                ss += f'''
function main() -> int:
    let left_p = "{root}/left.mt"
    let left_u = "{uri_for(os.path.join(root,'left.mt'))}"
    let right_p = "{root}/right.mt"
    let right_u = "{uri_for(os.path.join(root,'right.mt'))}"
    let main_p = "{root}/main.mt"
    let main_u = "{uri_for(os.path.join(root,'main.mt'))}"
'''
                if not shared:
                    ss += f'''    let main2_p = "{root}/main2.mt"
    let main2_u = "{uri_for(os.path.join(root,'main2.mt'))}"
'''
                # source literals
                def lit(s):
                    return '"' + s.replace('\\','\\\\').replace('"','\\"').replace('\n','\\n') + '"'
                ss += f'''    let left_s = {lit(left)}
    let right_s = {lit(right)}
    let main_s = {lit(sources["main.mt"])}
'''
                if not shared:
                    ss += f'''    let main2_s = {lit(sources["main2.mt"])}
'''
                ss += '''    var ws = workspace.Workspace.create("__ROOT__")
    defer: ws.release()
    ws.set_root("__ROOT__")
'''.replace("__ROOT__", root)
                # open in order
                for name in order:
                    var = name.replace('.mt','')
                    ss += f'    ws.open({var}_u, {var}_s)\n'
                ss += '''    ws.set_document_version(left_p, 1)
    ws.set_document_version(right_p, 1)
    ws.set_document_version(main_p, 1)
'''
                if not shared:
                    ss += '''    ws.set_document_version(main2_p, 1)
'''
                # control: normal rename through handler (produces LSP frame)
                ctrl_uri = "main_u" if req_importer == "main.mt" else "main2_u"
                ss += f'''    rename.handle_rename(ref_of(ws), {ctrl_uri}, {req_l0}, {req_c0}, "REWARD", json.null_value(), query_rename.lsp_rename_service_proc())
'''
                # build snapshot/plan for provider
                prov_var = provider_name
                prov_p = f'{prov_var}_p'
                ss += f'''
    let paths = ws.open_paths_in_order()
    var snap = navigation.build_frozen_program_snapshot(ws, {prov_p}, paths)
    defer: snap.release()
    let provider_idx = snap.provider_index
    let req_doc_idx = doc_index_by_path(ref_of(snap), { "main_p" if req_importer=="main.mt" else "main2_p" })
    let cross_doc_idx = doc_index_by_path(ref_of(snap), { "main_p" if cross_importer=="main.mt" else "main2_p" })
    if provider_idx >= snap.docs.len() or req_doc_idx >= snap.docs.len() or cross_doc_idx >= snap.docs.len():
        stdio.print("FAIL missing doc\\n")
        return 2
    let key_opt = find_key_for_decl(ref_of(ws), ref_of(snap), provider_idx, "BONUS", {decl_line}, {decl_col})
    if key_opt.is_none():
        stdio.print("FAIL no key\\n")
        return 3
    let key = key_opt.unwrap()
    var plan = build_plan(ref_of(ws), ref_of(snap), provider_idx, key, "BONUS", "REWARD")
    defer: plan.edits.release()
    if not plan.has_decl or plan.edits.len() == 0:
        stdio.print("FAIL plan empty\\n")
        return 4
    if plan.edits.len() != 2:
        stdio.print("FAIL plan count\\n")
        return 41
    if not rename.validate_rename_plan(ref_of(plan), ref_of(snap)):
        stdio.print("FAIL validate\\n")
        return 5
    # exact sites: plan must contain provider decl + the request importer use(s)
    var saw_provider = false
    var saw_req = false
    var pi: ptr_uint = 0
    while pi < plan.edits.len():
        let pe = unsafe: read(plan.edits.data + pi)
        pi += 1
        if pe.doc_index == provider_idx and pe.line == {decl_line} and pe.column == {decl_col} and pe.length == {decl_len}:
            saw_provider = true
        if pe.doc_index == req_doc_idx and pe.line == {req_l0+1} and pe.column == {req_c0+1} and pe.length == {decl_len}:
            saw_req = true
    if not saw_provider or not saw_req:
        if saw_provider:
            stdio.print("saw_provider\\n")
        if not saw_provider:
            stdio.print("miss_provider\\n")
        if saw_req:
            stdio.print("saw_req\\n")
        if not saw_req:
            stdio.print("miss_req\\n")
        stdio.print("FAIL plan sites\\n")
        return 6

    var req = rename.CallableRequest(
        request_path = string.String.from_str({ "main_p" if req_importer=="main.mt" else "main2_p" }),
        request_doc_index = req_doc_idx,
        request_line = {req_l0+1},
        request_column = {req_c0+1},
        request_length = {decl_len},
        provider_path = string.String.from_str({prov_p}),
        provider_canonical_path = string.String.from_str({prov_p}),
        decl_line = {decl_line},
        decl_column = {decl_col},
        old_name = string.String.from_str("BONUS"),
        new_name = string.String.from_str("REWARD"),
        kind = key.kind,
        owner_module = string.String.from_str(key.owner_module),
        owner_name = string.String.from_str(key.owner_name),
    )
    defer: req.release()
    var h_ok = rename.make_rename_test_hook(rename.FAULT_NONE)
    defer: rename.release_rename_test_hook(ref_of(h_ok))
    var obs_ok = rename.RenameVerifyObservation(origin_visited = 0, original_comparisons = 0, refusal_reason = rename.VERIFY_REFUSAL_NONE)
    let ok = rename.verify_rename_plan_original_vs_candidate(ref_of(snap), ref_of(plan), ptr_of(h_ok), ptr_of(req), ptr_of(obs_ok))
    if not ok:
        stdio.print("FAIL control verify\\n")
        return 7
    if obs_ok.origin_visited != 1 or obs_ok.original_comparisons != 1 or obs_ok.refusal_reason != rename.VERIFY_REFUSAL_NONE:
        stdio.print("FAIL control observation\\n")
        return 8

    # Cross: keep coherent plan/provider, change just request cursor to opposite call.
    var req_cross = rename.CallableRequest(
        request_path = string.String.from_str({ "main_p" if cross_importer=="main.mt" else "main2_p" }),
        request_doc_index = cross_doc_idx,
        request_line = {cross_l0+1},
        request_column = {cross_c0+1},
        request_length = {decl_len},
        provider_path = string.String.from_str({prov_p}),
        provider_canonical_path = string.String.from_str({prov_p}),
        decl_line = {decl_line},
        decl_column = {decl_col},
        old_name = string.String.from_str("BONUS"),
        new_name = string.String.from_str("REWARD"),
        kind = key.kind,
        owner_module = string.String.from_str(key.owner_module),
        owner_name = string.String.from_str(key.owner_name),
    )
    defer: req_cross.release()
    var h_cross = rename.make_rename_test_hook(rename.FAULT_NONE)
    defer: rename.release_rename_test_hook(ref_of(h_cross))
    var obs_cross = rename.RenameVerifyObservation(origin_visited = 0, original_comparisons = 0, refusal_reason = rename.VERIFY_REFUSAL_NONE)
    let crossed = rename.verify_rename_plan_original_vs_candidate(ref_of(snap), ref_of(plan), ptr_of(h_cross), ptr_of(req_cross), ptr_of(obs_cross))
    if crossed:
        stdio.print("FAIL cross accepted\\n")
        return 9
    if h_cross.candidate_entries != 1 or h_cross.candidate_completions != 1:
        stdio.print("FAIL cross counters\\n")
        return 10
'''
                if shared:
                    ss += '''    if obs_cross.origin_visited != 1 or obs_cross.original_comparisons != 1 or obs_cross.refusal_reason != rename.VERIFY_REFUSAL_ORIGINAL_KEY_MISMATCH:
        stdio.print("FAIL cross observation\\n")
        return 11
'''
                else:
                    ss += '''    if obs_cross.origin_visited != 0 or obs_cross.original_comparisons != 0 or obs_cross.refusal_reason != rename.VERIFY_REFUSAL_ORIGIN_NOT_VISITED:
        stdio.print("FAIL separate observation\\n")
        return 11
'''
                # Reuse observation: failed (cross) request then good request with same obs.
                ss += r'''
    # Reuse obs_cross (failed/cross state) for a good request: must reset.
    let good_after_bad = rename.verify_rename_plan_original_vs_candidate(ref_of(snap), ref_of(plan), ptr_of(h_cross), ptr_of(req), ptr_of(obs_cross))
    if not good_after_bad:
        stdio.print("FAIL good-after-bad\n")
        return 12
    if obs_cross.origin_visited != 1 or obs_cross.original_comparisons != 1 or obs_cross.refusal_reason != rename.VERIFY_REFUSAL_NONE:
        stdio.print("FAIL reused-obs-reset\n")
        return 13
'''
                ss += r'''
    stdio.print("PASS late-swap\n")
    return 0
'''
                scenarios.append({
                    "body": ss[len(probe):],
                    "kind": kind, "shared": shared, "provider_name": provider_name,
                    "order": order, "expected": expected, "sources": sources,
                    "root": root, "provider_file": provider_file,
                    "req_importer": req_importer, "use_receiver": use_receiver,
                })
        return probe, scenarios

    for name, text in sources.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    return prepare_scenarios()

def run_batched(exe, probe, all_scenarios):
    if len(all_scenarios) != 16:
        raise AssertionError(f"expected 16 scenarios, got {len(all_scenarios)}")
    with tempfile.TemporaryDirectory(prefix="mt_b7_late_batch_") as td:
        path = os.path.join(td, "batch.mt")
        out = os.path.join(td, "batch")
        with open(path, "w") as f:
            f.write(probe)
            for i, sc in enumerate(all_scenarios):
                f.write(sc["body"].replace("function main()", f"function scenario_{i}()", 1))
            f.write("\nfunction main() -> int:\n")
            for i in range(len(all_scenarios)):
                f.write(f"    if scenario_{i}() != 0: return {i + 1}\n")
            f.write("    return 0\n")
        b = subprocess.run([exe, "build", path, "-I", REPO, "-I", os.path.join(REPO, "projects/mtc/src"),
                            "--single-file", "--no-cache", "-o", out], capture_output=True, text=True, timeout=400)
        if b.returncode != 0:
            raise AssertionError(f"batch build failed:\n{b.stdout}\n{b.stderr}")
        rrun = subprocess.run([out], capture_output=True, timeout=120)
        if rrun.returncode != 0:
            raise AssertionError(f"batch run failed rc={rrun.returncode}:\n{rrun.stdout.decode(errors='replace')}\n{rrun.stderr.decode(errors='replace')}")
        pieces = rrun.stdout.split(b"PASS late-swap\n")
        if len(pieces) != 17 or pieces[-1] != b"":
            raise AssertionError(f"expected 16 PASS late-swap frames, got {len(pieces)-1} tail={pieces[-1]!r}")
        checked = 0
        for raw, sc in zip(pieces[:-1], all_scenarios, strict=True):
            kind = sc["kind"]; shared = sc["shared"]; provider_name = sc["provider_name"]
            order = sc["order"]; expected = sc["expected"]; sources = sc["sources"]
            root = sc["root"]; provider_file = sc["provider_file"]; req_importer = sc["req_importer"]
            use_receiver = sc["use_receiver"]
            frames, tail = parse_frames_and_tail(raw+b"PASS late-swap")
            if tail != "PASS late-swap":
                raise AssertionError(f"bad tail: {tail!r} raw={raw!r}")
            # Strict LSP control frame
            if len(frames) != 1:
                raise AssertionError(f"expected 1 frame got {len(frames)}: {frames}")
            strict_changes(frames[0], expected, f"{kind} shared={shared} prov={provider_name} order={order}")
            # Apply edits to actual sources and compile each distinct control output, exit 8.
            changes = frames[0]["result"]["changes"]
            updated = dict(sources)
            for name, text in sources.items():
                uri = uri_for(os.path.join(root, name))
                if uri in changes:
                    updated[name] = apply_edits_to_text(text, changes[uri])
            # verify only targeted names changed
            for name in sources:
                if name == provider_file:
                    if updated[name] != sources[name].replace("BONUS", "REWARD"):
                        raise AssertionError(f"provider not updated as expected: {name}")
                elif name == req_importer:
                    expected_text = sources[name].replace(use_receiver + ".BONUS", use_receiver + ".REWARD")
                    if updated[name] != expected_text:
                        raise AssertionError(f"importer not updated as expected: {name}\nexpected={expected_text!r}\nactual={updated[name]!r}")
                else:
                    # other files unchanged (including other provider and other importer)
                    if updated[name] != sources[name]:
                        raise AssertionError(f"unexpected change in {name}")
            compile_and_run(updated, root, exe, f"{kind} shared={shared} prov={provider_name} order={order}")
            print(f"PASS {kind} shared={shared} provider={provider_name} order={order[0]}")
            checked += 1
        if checked != 16:
            raise AssertionError(f"checked only {checked} controls")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("usage: rename_b7_provider_swap_late_check.py /abs/path/to/mtc", file=sys.stderr)
        sys.exit(2)
    exe = sys.argv[1]
    with ExitStack() as stack:
        probe = None
        all_scenarios = []
        for kind in ("function", "method"):
            for shared in (True, False):
                p, scenarios = collect_suite(kind, shared, stack)
                if probe is None:
                    probe = p
                elif probe != p:
                    raise AssertionError("probe prefix mismatch across suites")
                all_scenarios.extend(scenarios)
        run_batched(exe, probe, all_scenarios)
    print("PASS provider-swap late check (shared+separate, both kinds, both directions, both orders, batched)")
