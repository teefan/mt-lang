import sys,json
for r in map(json.loads,open(sys.argv[1])):
 print(r['layout'],r['cursor'],'definition', (r['definition'] or {}).get('uri'), 'refs',len(r['references'] or []),'prep',bool(r['prepareRename']),'edits',[(k,[i['range']['start']['line'] for i in v]) for k,v in (r['rename'] or {}).get('changes',{}).items()])
