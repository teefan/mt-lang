"""From repo root, pass path to mtc. Compare definition, references, prepareRename, rename."""
import sys,ast,json,tempfile
from pathlib import Path
tree=ast.parse(Path('tools/rename_memory_check.py').read_text())
tree.body=[n for n in tree.body if isinstance(n,(ast.ClassDef,ast.Import,ast.ImportFrom))]
ns={'EXE':Path(sys.argv[1]).resolve()}
exec(compile(tree,'server','exec'),ns)
for layout in ['inline','split']:
    with tempfile.TemporaryDirectory() as td:
        root=Path(td)
        src='import left as a\nimport right as b\n\nfunction main() -> int:\n    return a.BONUS + b.BONUS + extra()\n\nstruct Box:\n    BONUS: int\n    REWARD: int\n\nfunction extra() -> int:\n    let a = Box(BONUS = 5, REWARD = 9)\n    return a.BONUS\n'
        if layout=='split':src=src.replace('a.BONUS','(a.\n        BONUS)',1)
        files={'main.mt':src,'left.mt':'public const BONUS: int = 3\n','right.mt':'public const BONUS: int = 7\n'}
        for k,v in files.items():(root/k).write_text(v)
        s=ns['Server'](td)
        try:
            s.send('initialize',dict(rootUri=root.as_uri(),capabilities={},processId=None))
            s.send('initialized',{},False)
            for k,v in files.items():
                s.send('textDocument/didOpen',dict(textDocument=dict(uri=(root/k).as_uri(),version=1,languageId='milktea',text=v)),False)
            def at(k,l):
                return dict(textDocument=dict(uri=(root/k).as_uri()),position=dict(line=l,character=files[k].splitlines()[l].index('BONUS')))
            for label,params in [('decl',at('left.mt',0)),('use',at('main.mt',4+int(layout=='split'))),('field',at('main.mt',len(src.splitlines())-1))]:
                replies={}
                for method,extra in [('definition',{}),('references',dict(context=dict(includeDeclaration=True))),('prepareRename',{}),('rename',dict(newName='REWARD'))]:
                    r=s.send('textDocument/'+method,dict(**params,**extra))
                    replies[method]=r.get('result',r.get('error'))
                print(json.dumps(dict(layout=layout,cursor=label,**replies)).replace(root.as_uri()+'/',''),flush=True)
        finally:s.close()
