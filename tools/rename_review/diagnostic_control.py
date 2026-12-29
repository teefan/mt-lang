"""Load the branch's actual assertion without starting its stress suite."""
import ast,sys,tempfile
from pathlib import Path
test=Path(sys.argv[1]); binary=Path(sys.argv[2]).resolve()
tree=ast.parse(test.read_text())
tree.body=[n for n in tree.body if isinstance(n,(ast.ClassDef,ast.FunctionDef,ast.Import,ast.ImportFrom))]
ns={'EXE':binary,'ORIGINAL_NAME':'BONUS'}
exec(compile(tree,str(test),'exec'),ns)
with tempfile.TemporaryDirectory() as td:
    f=Path(td)/'main.mt'
    src='function main() -> int:\n    return DOES_NOT_EXIST\n'
    f.write_text(src)
    srv=ns['Server'](td)
    try:
        doc=ns['initialize'](srv,f,src)
        d=srv.send('textDocument/diagnostic',dict(textDocument=doc))
        print(d)
        assert any(it['severity']==1 for it in d['result']['items'])
        class Replay:
            def send(self,*a):return d
        try:ns['assert_no_error_diagnostics'](Replay(),doc,'negative-control',1)
        except AssertionError:
            print('PASS: helper rejected known error')
        else:raise SystemExit('FAIL: helper accepted known error')
    finally:srv.close()
