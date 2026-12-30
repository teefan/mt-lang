from pathlib import Path
import sys, tempfile, subprocess,json
exe=Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory() as td:
    root=Path(td)/'app';root.mkdir()
    lib=root.parent/'sdk';lib.mkdir()
    dep=lib/'onlysdk.mt'
    target=root/'main.mt'
    src='import onlysdk as sdk\n\nfunction main() -> int:\n    let x = sdk.value()\n    return x\n'
    target.write_text(src)
    def preview(*args):
        p=subprocess.run([exe,'rename','main.mt','4','9','score','-I',lib,'--format','json',*args],cwd=root,capture_output=True,timeout=60)
        a=json.loads(p.stdout)
        print(p.returncode,a.get('status'),a.get('plan_id'),a.get('diagnostics'))
        return a
    dep.write_text('public function value() -> int:\n    return 3\n')
    a=preview()
    dep.write_text('public function value() -> int:\n    return 4\n')
    b=preview()
    if not a.get('ok') or not b.get('ok'): sys.exit('FAIL preview')
    c=preview('--apply',a['plan_id'])
    if a['plan_id']==b['plan_id'] or c.get('ok') or 'rename/stale-plan' not in str(c['diagnostics']) or target.read_text()!=src:sys.exit('FAIL stale dependency')
    print('PASS include-root dependency bound')
    fresh=preview('--apply',b['plan_id'])
    if not fresh.get('ok') or target.read_text()!=src.replace('let x','let score').replace('return x','return score'):
        sys.exit('FAIL fresh apply')
    print('PASS fresh apply')
