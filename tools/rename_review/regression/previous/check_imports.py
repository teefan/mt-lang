import sys,json
rows=list(map(json.loads,open(sys.argv[1])))
assert len(rows)==10 and {r['case'] for r in rows}=={f'pad{p}-{c}' for p in [0,6,8,9,10] for c in ['decl','use']}
for r in rows:
    print('PASS' if r['ok'] else 'FAIL',r['case'],r['before'][0],r['after'][0],r['error'] or '')
    assert r['before']==[3,'','']
sys.exit(int(any(not r['ok'] for r in rows)))
