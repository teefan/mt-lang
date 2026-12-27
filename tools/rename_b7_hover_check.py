#!/usr/bin/env python3
"""Phase-5 hover/definition parity regressions (exact owner-qualified signature+position).

Usage: python3 tools/rename_b7_hover_check.py /absolute/path/to/mtc
"""
import sys, tempfile
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent
if len(sys.argv) < 2:
    print("usage: rename_b7_hover_check.py /absolute/path/to/mtc", file=sys.stderr)
    sys.exit(2)
EXE = Path(sys.argv[1]).resolve()
sys.path.insert(0, str(ROOT / "tools"))
sys.argv = [sys.argv[0], str(EXE)]
import rename_memory_check as rmc  # noqa: E402
import rename_b7_callers_check as b  # noqa: E402
rmc.EXE = EXE

def hover_sig(result):
    contents = (result or {}).get('contents')
    value = contents.get('value') if isinstance(contents, dict) else contents
    if not isinstance(value, str):
        return None
    for raw in value.splitlines():
        ln = raw.strip()
        if ln.startswith('```'):
            continue
        if ln:
            return ln
    return None

def def_span(result):
    if isinstance(result, dict) and 'uri' in result and 'range' in result:
        r = result['range']
        return (result['uri'].split('/')[-1], r['start']['line'], r['start']['character'], r['end']['line'], r['end']['character'])
    return result

def run_case(name, files, queries, expected_runtime):
    failures = []
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        for n,t in files.items(): (root/n).write_text(t)
        got = b.run_app(root)
        if got != expected_runtime:
            return [f"{name}: runtime {got!r} != {expected_runtime!r}"]
        srv = rmc.Server(str(root))
        try:
            srv.send('initialize', dict(rootUri=root.as_uri(), capabilities={}, processId=None))
            srv.send('initialized', {}, False)
            for n,t in files.items():
                srv.send('textDocument/didOpen', dict(textDocument=dict(uri=(root/n).as_uri(),version=1,languageId='milktea',text=t)), False)
            for q in queries:
                fn,line,col,label,expect_def,expect_hover = q
                p = dict(textDocument=dict(uri=(root/fn).as_uri()), position=dict(line=line,character=col))
                d = srv.send('textDocument/definition', p).get('result')
                h = srv.send('textDocument/hover', p).get('result')
                ds = def_span(d)
                hs = hover_sig(h)
                if ds != expect_def:
                    failures.append(f"{name} {label} def {ds} != {expect_def}")
                if hs != expect_hover:
                    failures.append(f"{name} {label} hover {hs!r} != {expect_hover!r}")
        finally:
            srv.close()
    return failures

def case_exported_suffix_decoy():
    # Extends exported_owner_files with Second.BONUS(n:int) and a suffix decoy BONUS2.
    files = b.exported_owner_files()
    files['left.mt'] = files['left.mt'].replace(
'''public function BONUS() -> int:
    return 3

public struct Other:
    base: int

extending Other:
    public function BONUS() -> int:
        return this.base
''',
'''public function BONUS() -> int:
    return 3

public struct Other:
    base: int

extending Other:
    public function BONUS() -> int:
        return this.base

public struct Second:
    base: int

extending Second:
    public function BONUS(n: int) -> int:
        return this.base + n
    public function BONUS2() -> int:
        return this.base + 100
''')
    files['main.mt'] = '''import left as a

function main() -> int:
    let t = a.Other(base = 13)
    let u = a.Second(base = 7)
    return u.BONUS(2) + t.BONUS() + a.BONUS()
'''
    # left.mt lines:
    # 0 public function BONUS() -> int:
    # 1     return 3
    # 2
    # 3 public struct Other:
    # 4     base: int
    # 5
    # 6 extending Other:
    # 7     public function BONUS() -> int:
    # 8         return this.base
    # 9
    # 10 public struct Second:
    # 11     base: int
    # 12
    # 13 extending Second:
    # 14     public function BONUS(n: int) -> int:
    # 15         return this.base + n
    # 16     public function BONUS2() -> int:
    # 17         return this.base + 100
    queries = [
        ('left.mt', 7, 20, 'Other.decl', ('left.mt',7,20,7,25), 'function BONUS() -> int'),
        ('main.mt', 5, 26, 'Other.call', ('left.mt',7,20,7,25), 'function BONUS() -> int'),
        ('left.mt', 14, 20, 'Second.decl', ('left.mt',14,20,14,25), 'function BONUS(n: int) -> int'),
        ('main.mt', 5, 13, 'Second.call', ('left.mt',14,20,14,25), 'function BONUS(n: int) -> int'),
        ('left.mt', 0, 16, 'free.decl', ('left.mt',0,16,0,21), 'function BONUS() -> int'),
        ('main.mt', 5, 38, 'free.call', ('left.mt',0,16,0,21), 'function BONUS() -> int'),
        ('left.mt', 16, 20, 'BONUS2.decl', ('left.mt',16,20,16,26), 'function BONUS2() -> int'),
    ]
    return run_case('exported-suffix-decoy', files, queries, 25)

def case_reversed_order():
    # Second declared before Other; both have BONUS with different signatures.
    left = '''public struct Second:
    base: int

extending Second:
    public function BONUS(n: int) -> int:
        return this.base + n

public struct Other:
    base: int

extending Other:
    public function BONUS() -> int:
        return this.base

public function BONUS() -> int:
    return 3
'''
    main = '''import left as a

function main() -> int:
    let t = a.Other(base = 13)
    let u = a.Second(base = 7)
    return u.BONUS(2) + t.BONUS() + a.BONUS()
'''
    files = {'left.mt': left, 'main.mt': main}
    queries = [
        ('left.mt', 4, 20, 'Second.decl', ('left.mt',4,20,4,25), 'function BONUS(n: int) -> int'),
        ('main.mt', 5, 13, 'Second.call', ('left.mt',4,20,4,25), 'function BONUS(n: int) -> int'),
        ('left.mt', 11, 20, 'Other.decl', ('left.mt',11,20,11,25), 'function BONUS() -> int'),
        ('main.mt', 5, 26, 'Other.call', ('left.mt',11,20,11,25), 'function BONUS() -> int'),
        ('left.mt', 14, 16, 'free.decl', ('left.mt',14,16,14,21), 'function BONUS() -> int'),
        ('main.mt', 5, 38, 'free.call', ('left.mt',14,16,14,21), 'function BONUS() -> int'),
    ]
    return run_case('reversed-order', files, queries, 25)

def main():
    failures = []
    for fn in (case_exported_suffix_decoy, case_reversed_order):
        failures.extend(fn())
    if failures:
        for f in failures:
            print('FAIL', f)
        print(len(failures), 'failures')
        sys.exit(1)
    print('hover parity: PASS (exported+suffix-decoy, reversed-order, decl/use parity)')

if __name__ == '__main__':
    main()
