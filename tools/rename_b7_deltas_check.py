"""Run from repository root with python3 /path/to/deltas.py /absolute/path/to/mtc."""
from pathlib import Path
import re,sys,tempfile
sys.path.insert(0,str(Path.cwd()/'tools'))
import rename_b7_callers_check as b
from rename_b7_unicode_dirty_check import apply_changes
files={
 'left.mt':'public function BONUS() -> int:\n    return 3\n\npublic function pair() -> int:\n    return BONUS() + BONUS()\n',
 'right.mt':'public function BONUS() -> int:\n    return 5\n',
 'main.mt':'import left as a\nimport right as b\n\nfunction pick(label: str, n: int) -> int:\n    return n\n\nfunction main() -> int:\n    return pick("🍵 café", b.BONUS() + a.BONUS() + b.BONUS() + a.BONUS() + a.pair() + a.BONUS() + b.BONUS())\n'}
def run(order):
 with tempfile.TemporaryDirectory() as tmp:
    root=Path(tmp)
    def write(src):
        for name,t in src.items(): (root/name).write_text(t)
    write(files)
    if b.run_app(root)!=30: raise RuntimeError('fixture should exit 30')
    srv=b.rmc.Server(tmp)
    try:
        srv.send('initialize',dict(rootUri=root.as_uri(),capabilities=dict(general=dict(positionEncodings=['utf-16'])),processId=None))
        srv.send('initialized',{},False)
        for n in order:
            srv.send('textDocument/didOpen',dict(textDocument=dict(uri=(root/n).as_uri(),version=1,languageId='milktea',text=files[n])),False)
        for provider,alias in [('left.mt','a'),('right.mt','b')]:
            sites=[]
            for name in [provider,'main.mt']:
                for i,line in enumerate(files[name].splitlines()):
                    for m in re.finditer('BONUS',line):
                        if name=='main.mt' and line[m.start()-2:m.start()]!=alias+'.':continue
                        sites.append(((root/name).as_uri(),i,len(line[:m.start()].encode('utf-16-le'))//2))
            for new in ('X','PRIZE','ELONGATED_REWARD'):
                expected=sorted((u,l,c,l,c+5,new) for u,l,c in sites)
                for u,l,c in sites:
                    reply=srv.send('textDocument/rename',dict(textDocument=dict(uri=u),position=dict(line=l,character=c),newName=new))
                    result=reply.get('result') or {}
                    changes=result.get('changes',{})
                    actual=sorted((uri,e['range']['start']['line'],e['range']['start']['character'],e['range']['end']['line'],e['range']['end']['character'],e['newText']) for uri,es in changes.items() for e in es)
                    if actual!=expected or set(changes)!={s[0] for s in sites} or 'documentChanges' in result or 'error' in reply:
                        raise AssertionError((new,u,l,c,expected,reply))
                    updated={name:apply_changes(src,changes.get((root/name).as_uri(),[])) for name,src in files.items()}
                    oracle=dict(files)
                    oracle[provider]=files[provider].replace('BONUS',new)
                    oracle['main.mt']=files['main.mt'].replace(alias+'.BONUS',alias+'.'+new)
                    if updated!=oracle: raise AssertionError(updated)
                write(updated)
                if b.run_app(root)!=30: raise AssertionError(updated)
                write(files)
                print('PASS',order[0],provider,new,len(sites),'origins, exit 30',flush=True)
    finally:srv.close()
for order in (list(files),list(files)[::-1]):run(order)
