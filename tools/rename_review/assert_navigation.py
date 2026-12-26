"""Run after navigation.py. One row per layout/cursor. No spelling-only hits."""
import json,sys
rows=list(map(json.loads,open(sys.argv[1])))
assert len(rows)==6 and {(r['layout'],r['cursor']) for r in rows}=={(a,b) for a in ['inline','split'] for b in ['field','decl','use']}
def span(uri,r):
    s,e=r['start'],r['end']
    return uri,s['line'],s['character'],e['line'],e['character']
failed=0
for r in rows:
    layout,c=r['layout'],r['cursor']
    target=('left.mt',0,13,0,18)
    use=('main.mt',4,13,4,18) if layout=='inline' else ('main.mt',5,8,5,13)
    want=sorted([target,use])
    definition=r['definition']
    refs=sorted(span(x['uri'],x['range']) for x in r['references'] or [])
    prep=r['prepareRename']
    rename=r['rename'] or {}
    edits=sorted((span(uri,x['range']),x['newText']) for uri,xs in rename.get('changes',{}).items() for x in xs)
    if c=='field':
        checks={'definition':not definition or definition.get('uri')=='main.mt',
                'references':all(x[0]=='main.mt' and x[1]>=7+(layout=='split') for x in refs),
                'prepare':not prep,'rename':not edits and 'changes' not in rename}
    else:
        origin=target if c=='decl' else use
        checks={'definition':definition and span(definition['uri'],definition['range'])==target,
                'references':refs==want,'prepare':prep and 'range' in prep and span(origin[0],prep['range'])==origin,
                'rename':edits==[(v,'REWARD') for v in want]}
    bad=[name for name,ok in checks.items() if not ok]
    print(layout,c,'FAIL '+','.join(bad) if bad else 'PASS')
    failed+=bool(bad)
sys.exit(bool(failed))
