#!/usr/bin/env python3
"""M5.2 matrix checks (focused, permanent). Run: python3 -B tools/rename_m52_matrix_check.py /path/to/mtc"""
import json, subprocess, sys, tempfile, os
from pathlib import Path
exe = Path(sys.argv[1]).resolve()
failures = []
def check(ok, label):
    print(('PASS' if ok else 'FAIL') + ' ' + label)
    if not ok: failures.append(label)
def run(*args, cwd, data=None):
    return subprocess.run([str(exe), *args], cwd=cwd, input=data, capture_output=True, timeout=120)
def pos(s,i):
    return dict(line=s[:i].count('\n'), character=len(s[:i].split('\n')[-1].encode('utf-16-le'))//2)
def span(s,i): return dict(start=pos(s,i), end=pos(s,i+1))
def sites_simple(s): return [s.index('x = 3'), s.index('x)}'), s.index(' / #{x}') + 5, s.index('return x')+7]
def unpack(data):
    replies={}
    while data:
        head,sep,data=data.partition(b'\r\n\r\n')
        lengths=[int(l.split(b':',1)[1]) for l in head.split(b'\r\n') if l.lower().startswith(b'content-length:')]
        if not sep or len(lengths)!=1 or not 0<lengths[0]<=len(data): raise ValueError('bad framing')
        n=lengths[0]; obj=json.loads(data[:n]); data=data[n:]
        if 'id' in obj and 'method' not in obj:
            if obj['id'] in replies: raise ValueError('duplicate reply')
            replies[obj['id']]=obj
    return replies

with tempfile.TemporaryDirectory() as td:
    root=Path(td)

    # 1) nested f-string: interpolation-origin clicks (inner and outer) produce same plan as declaration
    src = (
        "import std.stdio as io\n\n"
        "function main() -> int:\n"
        "    let x = 3\n"
        '    io.print_format(f"#{size(f"#{x}")} / #{x}")\n'
        "    return 0\n\n"
        "function size(s: str) -> int:\n"
        "    return int<-s.len\n"
    )
    f=root/'nested.mt'; f.write_text(src)
    decl = src.index('x = 3')
    inner = src.find('f"#{x}"') + 4
    outer = src.rfind('#{x}') + 2
    expected=[(decl,decl+1),(inner,inner+1),(outer,outer+1)]
    for name,off in [('decl',decl),('inner',inner),('outer',outer)]:
        line=src[:off].count('\n')+1
        col=len(src[:off].split('\n')[-1].encode())+1
        p=run('rename','nested.mt',str(line),str(col),'score','--format','json',cwd=root)
        plan=json.loads(p.stdout)
        edits=[(e['start_byte'],e['end_byte']) for e in plan.get('edits',[])]
        check(p.returncode==0 and plan.get('ok') and edits==expected, f'nested-fstring {name} origin exact plan')

    # 2) scope/shadow: inner and outer x
    src2 = 'function main() -> int:\n    let x = 1\n    if true:\n        let x = 2\n        return x\n    return x\n'
    f2=root/'scope.mt'; f2.write_text(src2)
    outer_decl = src2.index('x = 1')
    inner_decl = src2.index('x = 2')
    inner_use = src2.rfind('return x\n    return') + 7
    outer_use = src2.rfind('return x') + 7
    # rename outer
    p=run('rename','scope.mt','2','9','y','--format','json',cwd=root); plan=json.loads(p.stdout)
    check(p.returncode==0 and plan.get('ok') and [(e['start_byte'],e['end_byte']) for e in plan['edits']]==[(outer_decl,outer_decl+1),(outer_use,outer_use+1)], 'scope outer binding only')
    # rename inner
    p=run('rename','scope.mt','4','13','y','--format','json',cwd=root); plan=json.loads(p.stdout)
    check(p.returncode==0 and plan.get('ok') and [(e['start_byte'],e['end_byte']) for e in plan['edits']]==[(inner_decl,inner_decl+1),(inner_use,inner_use+1)], 'scope inner binding only')

    # 3) encoding/CRLF/Unicode before target
    src3 = 'import std.stdio as io\n\nfunction main() -> int:\n    let x = 3\n    io.print_format(f"Điểm 🍵 #{x}")\n    return 0\n'.replace('\n','\r\n')
    f3=root/'enc.mt'; f3.write_bytes(src3.encode())
    val = src3.find('#{x}') + 2
    line = src3[:val].count('\r\n')+1
    col = len(src3[:val].split('\r\n')[-1].encode())+1
    p=run('rename','enc.mt',str(line),str(col),'score','--format','json',cwd=root); plan=json.loads(p.stdout)
    check(p.returncode==0 and plan.get('ok') and len(plan.get('edits',[]))==2, 'CRLF+unicode interpolation origin rename')

    # 4) protected content: literal x and non-format string
    src4 = 'function main() -> int:\n    let x = 1\n    let s = "x #{x}"\n    return x\n'
    f4=root/'lit.mt'; f4.write_text(src4)
    # click literal x in plain string
    lit = src4.find('"x') + 1
    p=run('rename','lit.mt',str(src4[:lit].count('\n')+1),str(len(src4[:lit].split('\n')[-1].encode())+1),'y','--format','json',cwd=root); plan=json.loads(p.stdout)
    check(p.returncode==1 and plan.get('ok') is False and not plan.get('edits'), 'literal string x refused no edits')
    # click interpolation x in normal string (not f-string) is not an interpolation token; should refuse/no identifier or no plan
    interp_in_plain = src4.find('#{x}') + 2
    p=run('rename','lit.mt',str(src4[:interp_in_plain].count('\n')+1),str(len(src4[:interp_in_plain].split('\n')[-1].encode())+1),'y','--format','json',cwd=root); plan=json.loads(p.stdout)
    check(p.returncode==1 and plan.get('ok') is False and not plan.get('edits'), 'plain-string #{x} refused no edits')

    # 5) unsupported origins: label and member/param
    src5 = 'import std.stdio as io\n\nfunction main() -> int:\n    let x = 3\n    io.print_format(f"#{g(x = x)}")\n    return 0\n\nfunction g(x: int = 1, y: int = 2) -> int:\n    return x * 10 + y\n'
    f5=root/'unsup.mt'; f5.write_text(src5)
    label = src5.find('x = x')
    p=run('rename','unsup.mt',str(src5[:label].count('\n')+1),str(len(src5[:label].split('\n')[-1].encode())+1),'y','--format','json',cwd=root); plan=json.loads(p.stdout)
    check(p.returncode==1 and plan.get('ok') is False and not plan.get('edits'), 'label origin refused')
    # param decl
    pdecl = src5.find('x: int = 1')
    p=run('rename','unsup.mt',str(src5[:pdecl].count('\n')+1),str(len(src5[:pdecl].split('\n')[-1].encode())+1),'z','--format','json',cwd=root); plan=json.loads(p.stdout)
    check(p.returncode==1 and plan.get('ok') is False and not plan.get('edits'), 'parameter origin refused')

    # 6) collision/capture
    src6 = 'function main() -> int:\n    let x = 1\n    let y = 2\n    return x + y\n'
    f6=root/'coll.mt'; f6.write_text(src6)
    p=run('rename','coll.mt','2','9','y','--format','json',cwd=root); plan=json.loads(p.stdout)
    check(p.returncode==1 and plan.get('ok') is False, 'collision refused')

    # 7) CLI apply + stale plan
    src7 = 'import std.stdio as io\n\nfunction main() -> int:\n    let x = 3\n    io.print_format(f"#{g(x = x)} / #{x}")\n    return 0\n\nfunction g(x: int = 1, y: int = 2) -> int:\n    return x * 10 + y\n'
    f7=root/'apply.mt'; f7.write_text(src7)
    p=run('rename','apply.mt','4','9','score','--format','json',cwd=root); plan=json.loads(p.stdout)
    pid=plan['plan_id']
    # stale: change source first
    f7.write_text(src7.replace('let x = 3','let x = 4'))
    p2=run('rename','apply.mt','4','9','score','--apply',pid,'--format','json',cwd=root)
    plan2=json.loads(p2.stdout)
    check(p2.returncode==1 and plan2.get('ok') is False and f7.read_text().startswith(src7.replace('let x = 3','let x = 4')[:10]), 'stale plan refused no write')
    # restore and apply
    f7.write_text(src7)
    p3=run('rename','apply.mt','4','9','score','--apply',pid,'--format','json',cwd=root)
    plan3=json.loads(p3.stdout)
    check(p3.returncode==0 and plan3.get('ok') is True and 'let score = 3' in f7.read_text() and 'g(x = score)' in f7.read_text(), 'apply writes exact bytes')

        # 8) runtime after apply
    b=root/'out'
    p4=run('build','apply.mt','-I','.', '-o', str(b), cwd=root)
    r=subprocess.run([str(b)], capture_output=True, text=True, timeout=60)
    check(p4.returncode==0 and r.returncode==0 and r.stdout=='32 / 3', f'runtime after apply stdout={r.stdout!r} rc={r.returncode}')

    # 9) dot role / member protection
    src8 = 'struct P:\n    x: int\nfunction main() -> int:\n    let p = P(x = 1)\n    let x = 2\n    return p.x + x\n'
    f8=root/'dot.mt'; f8.write_text(src8)
    # rename local x (line 5 col 9) should not touch p.x
    p=run('rename','dot.mt','5','9','y','--format','json',cwd=root); plan=json.loads(p.stdout)
    edits=[(e['start_byte'],e['end_byte']) for e in plan.get('edits',[])]
    check(p.returncode==0 and plan.get('ok') and edits==[(src8.index('x = 2'),src8.index('x = 2')+1),(src8.rfind('+ x')+2,src8.rfind('+ x')+3)], 'dot member preserved; local x renamed')
    # clicking member x after dot refuses
    member = src8.find('p.x')+2
    p=run('rename','dot.mt',str(src8[:member].count('\n')+1),str(len(src8[:member].split('\n')[-1].encode())+1),'y','--format','json',cwd=root); plan=json.loads(p.stdout)
    check(p.returncode==1 and plan.get('ok') is False and not plan.get('edits'), 'member click refused')

    # 10) same-name and invalid identifier
    src9 = 'function main() -> int:\n    let x = 1\n    return x\n'
    f9=root/'same.mt'; f9.write_text(src9)
    p=run('rename','same.mt','2','9','x','--format','json',cwd=root); plan=json.loads(p.stdout)
    check(p.returncode==1 and plan.get('ok') is False and not plan.get('edits'), 'same-name refused')
    p=run('rename','same.mt','2','9','1bad','--format','json',cwd=root); plan=json.loads(p.stdout)
    check(p.returncode==1 and plan.get('ok') is False and not plan.get('edits'), 'invalid identifier refused')

    # 11) capture (outward)
    src10 = 'function main() -> int:\n    let x = 1\n    if true:\n        let y = 2\n        return x + y\n    return x\n'
    f10=root/'cap.mt'; f10.write_text(src10)
    p=run('rename','cap.mt','2','9','y','--format','json',cwd=root); plan=json.loads(p.stdout)
    check(p.returncode==1 and plan.get('ok') is False, 'outward capture refused')

    # 12) interpolation non-identifier/closing brace position refused (containment only)
    src11 = 'import std.stdio as io\nfunction main() -> int:\n    let x = 1\n    io.print_format(f"#{x}")\n    return 0\n'
    f11=root/'brace.mt'; f11.write_text(src11)
    brace = src11.find('x}') + 1
    p=run('rename','brace.mt',str(src11[:brace].count('\n')+1),str(len(src11[:brace].split('\n')[-1].encode())+1),'y','--format','json',cwd=root); plan=json.loads(p.stdout)
    check(p.returncode==1 and plan.get('ok') is False and not plan.get('edits'), 'closing brace position refused')

    # 13) source-change stale plan (preview id changes / apply old id refused)
    src12 = 'function main() -> int:\n    let x = 1\n    return x\n'
    f12=root/'stale2.mt'; f12.write_text(src12)
    p=run('rename','stale2.mt','2','9','y','--format','json',cwd=root); plan=json.loads(p.stdout)
    old_id = plan['plan_id']
    f12.write_text(src12.replace('return x','return x + 0'))
    p2=run('rename','stale2.mt','2','9','y','--format','json',cwd=root); plan2=json.loads(p2.stdout)
    p3=run('rename','stale2.mt','2','9','y','--apply',old_id,'--format','json',cwd=root); plan3=json.loads(p3.stdout)
    check(plan2.get('plan_id') != old_id and p3.returncode==1 and plan3.get('ok') is False, 'stale plan after source change refused')

    # 14) runtime before/after control (nonzero-safe variant)
    src13 = 'import std.stdio as io\nfunction main() -> int:\n    let x = 3\n    io.print_format(f"#{x}")\n    return 0\n'
    f13=root/'rt.mt'; f13.write_text(src13)
    before=run('run','rt.mt',cwd=root)
    p=run('rename','rt.mt','3','9','score','--format','json',cwd=root); plan=json.loads(p.stdout)
    p2=run('rename','rt.mt','3','9','score','--apply',plan['plan_id'],'--format','json',cwd=root)
    after=run('run','rt.mt',cwd=root)
    check(before.returncode==0 and before.stdout==b'3' and p2.returncode==0 and after.returncode==0 and after.stdout==b'3', 'runtime before/after unchanged')

    # 15) traversal depth limit: at-limit positive, over-limit refused with zero edits/unchanged bytes
    def nested_depth_src(n):
        expr = "#{x}"
        for _ in range(n):
            expr = '#{f"' + expr + '"}'
        expr += " / #{x}"
        return (
            "import std.stdio as io\n\n"
            "function main() -> int:\n"
            "    let x = 3\n"
            '    io.print_format(f"' + expr + '")\n'
            "    return 0\n\n"
            "function size(s: str) -> int:\n"
            "    return int<-s.len\n"
        )
    # at limit (16): declaration origin and deepest interpolation cursor produce identical plans
    src_ok = nested_depth_src(16)
    f15=root/'deep_ok.mt'; f15.write_text(src_ok)
    p=run('rename','deep_ok.mt','4','9','y','--format','json',cwd=root); plan_decl=json.loads(p.stdout)
    inner_x_ok = src_ok.find('#{x}') + 2
    line_ok=src_ok[:inner_x_ok].count('\n')+1
    col_ok=len(src_ok[:inner_x_ok].split('\n')[-1].encode())+1
    p2=run('rename','deep_ok.mt',str(line_ok),str(col_ok),'y','--format','json',cwd=root); plan_inner=json.loads(p2.stdout)
    edits_decl = plan_decl.get('edits', [])
    edits_inner = plan_inner.get('edits', [])
    spans_decl = [(e.get('line'), e.get('column'), e.get('length')) for e in edits_decl]
    spans_inner = [(e.get('line'), e.get('column'), e.get('length')) for e in edits_inner]
    check(p.returncode==0 and plan_decl.get('ok') is True and len(edits_decl) == 3, 'depth-limit at-limit declaration origin ok with exactly three spans')
    check(p2.returncode==0 and plan_inner.get('ok') is True and len(edits_inner) == 3, 'depth-limit at-limit deepest interpolation cursor ok with exactly three spans')
    check(plan_decl.get('plan_id') == plan_inner.get('plan_id'), 'depth-limit at-limit declaration/deepest cursor identical IDs')
    check(spans_decl == spans_inner, 'depth-limit at-limit declaration/deepest cursor identical spans')
    # apply declaration plan and assert complete applied byte equality
    before_ok = f15.read_bytes()
    p_apply=run('rename','deep_ok.mt','4','9','y','--apply',plan_decl['plan_id'],'--format','json',cwd=root); applied=json.loads(p_apply.stdout)
    expected_bytes = src_ok.replace('let x = 3', 'let y = 3').replace('#{x}', '#{y}').replace('/ #{x}', '/ #{y}').encode()
    after_ok = f15.read_bytes()
    check(p_apply.returncode==0 and applied.get('ok') is True, 'depth-limit at-limit apply succeeds')
    check(after_ok == expected_bytes, 'depth-limit at-limit complete applied byte equality')
    check(after_ok != before_ok, 'depth-limit at-limit bytes changed')

    # over limit (17): declaration origin refused, zero edits, unchanged
    src_bad = nested_depth_src(17)
    f16=root/'deep_bad.mt'; f16.write_text(src_bad)
    before = f16.read_bytes()
    p=run('rename','deep_bad.mt','4','9','y','--format','json',cwd=root); plan=json.loads(p.stdout)
    diags = plan.get('diagnostics', [])
    codes = [d.get('code') for d in diags]
    check(p.returncode==1 and plan.get('ok') is False and not plan.get('edits') and codes == ['rename/incomplete-traversal'] and f16.read_bytes()==before, 'depth-limit over-limit declaration refused zero edits unchanged')
    # deepest interpolation cursor on over-limit also refused (exact same refusal)
    inner_x = src_bad.find('#{x}') + 2
    line=src_bad[:inner_x].count('\n')+1
    col=len(src_bad[:inner_x].split('\n')[-1].encode())+1
    p=run('rename','deep_bad.mt',str(line),str(col),'y','--format','json',cwd=root); plan2=json.loads(p.stdout)
    diags2 = plan2.get('diagnostics', [])
    codes2 = [d.get('code') for d in diags2]
    check(p.returncode==1 and plan2.get('ok') is False and not plan2.get('edits') and codes2 == ['rename/incomplete-traversal'] and f16.read_bytes()==before, 'depth-limit over-limit deepest interpolation cursor refused zero edits unchanged')

print('Failures:', len(failures))
sys.exit(1 if failures else 0)
