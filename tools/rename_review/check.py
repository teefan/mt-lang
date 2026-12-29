import sys,json
failed=[]
for name,n in [(sys.argv[1],8),(sys.argv[2],16)]:
    rows=list(map(json.loads,open(name)))
    assert len(rows)==n and len({r['case'] for r in rows})==n
    for r in rows:
        print('PASS' if r['ok'] else 'FAIL',r['case'],r['before'][0],r['after'][0],r['error'] or r['after'][2][:80])
        if not r['ok']:failed.append(r['case'])
print('Passed',24-len(failed),'of 24')
sys.exit(bool(failed))
