"""Cold CLI preview, same exact bytes and settings for both origins. Use absolute compiler path."""
import sys,subprocess,time,tempfile,json,statistics
from pathlib import Path
exe=Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory() as td:
    path=Path(td)/'main.mt'
    for n in (1,100,1000):
        src='import std.stdio as io\nfunction main() -> int:\n    let value = 3\n    io.print_format(f"'+'#{value} '*n+'")\n    return value\n'
        path.write_text(src)
        line=src.splitlines()[3]
        expected=[i for i in range(len(src)) if src.startswith('value',i)]
        times={'declaration':[], 'interpolation':[]}
        plan_id=None
        for rep in range(3):
            for name,pos in [('declaration',(3,9)), ('interpolation',(4,line.rindex('value')+3))]:
                t=time.monotonic()
                p=subprocess.run([exe,'rename','main.mt',*map(str,pos),'score','--format','json'],cwd=td,capture_output=True,timeout=90)
                times[name].append(time.monotonic()-t)
                r=json.loads(p.stdout)
                if not plan_id:plan_id=r.get('plan_id')
                spans=[(e['start_byte'],e['end_byte']) for e in r.get('edits',[])]
                if p.returncode or not r['ok'] or not r['complete'] or not plan_id or r['plan_id']!=plan_id or spans!=[(i,i+5) for i in expected] or path.read_bytes()!=src.encode():
                    sys.exit(f"FAIL n={n} {name} {r.get('diagnostics')} {len(spans)} edits")
        for name,ts in times.items():
            print(f"PASS {name} n={n} edits={len(expected)} median={statistics.median(ts):.4f}s samples={ts}",flush=True)
