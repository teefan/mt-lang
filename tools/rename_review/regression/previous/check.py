import json,sys
rows=list(map(json.loads,open(sys.argv[1])))
assert len(rows)==18 and {r['case'] for r in rows}=={a+'-'+b+'-'+c for a in ['single','group','call'] for b in ['safe','capture','equal'] for c in ['use','decl']}
bad=[]
for r in rows:
    case=r['case']
    assert r['before']==[4,'',''],r
    if '-safe-' in case:
        expected=next(iter(r['files'].values())).replace('BONUS','REWARD')
        ok=not r['error'] and r['after']==r['before'] and r['applied']=={next(iter(r['files'])):expected} and sum(map(len,r['changes'].values()))==2
    else:
        ok=r['error'] and 'rename/incomplete' in str(r['error']) and 'result' not in r['reply'] and not r['changes'] and not r['applied']
    print('PASS' if ok else 'FAIL',case,r['before'][0],r['after'][0])
    if not ok:bad.append(case)
sys.exit(bool(bad))
