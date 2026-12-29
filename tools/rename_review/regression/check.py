import sys,json
rows=list(map(json.loads,open(sys.argv[1])))
assert {r['case'] for r in rows}=={f'{s}-{o}-{c}' for s in ['shift','new','both','consumer','alias','local'] for o in [0,1] for c in ['decl','use']} and len(rows)==24
for r in rows:
    print(r['case'],'PASS' if r['ok'] else 'REFUSED' if r['error'] else 'FAIL',r['before'][0],r['after'][0],len(r['changes']),r['after'][2][:65])
print(sum(r['ok'] for r in rows),'of',len(rows))
sys.exit(int(any(not r['ok'] for r in rows)))
