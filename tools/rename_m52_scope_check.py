"""Run python3 -B origins.py /absolute/path/to/mtc. Exit 1 until M5.2 lands."""
import json, subprocess, sys, tempfile
from pathlib import Path
exe = Path(sys.argv[1]).resolve()
src = """import std.stdio as io

function f(parts: span[int]) -> int:
    let x = 1
    io.print_format(f"#{x}")
    for x in parts:
        let seen = x
    return x
"""
failures = []
def check(ok, label):
    print('PASS' if ok else 'FAIL',label)
    if not ok: failures.append(label)
def pos(s,i):
    return dict(line=s[:i].count('\n'),character=len(s[:i].split('\n')[-1].encode('utf-16-le'))//2)
def sites(s):
    return [s.index('x = 3'),s.index('x)}'),s.index('x}'),s.index('return x')+7]
def span(s,i): return dict(start=pos(s,i),end=pos(s,i+1))
def run(*args,data=None):
    return subprocess.run([str(exe),*args],cwd=root,input=data,capture_output=True,timeout=60)
def unpack(data):
    replies={}
    while data:
        head,sep,data=data.partition(b'\r\n\r\n')
        lengths=[int(l.split(b':',1)[1]) for l in head.split(b'\r\n') if l.lower().startswith(b'content-length:')]
        if not sep or len(lengths)!=1 or not 0<lengths[0]<=len(data): raise ValueError('bad framing')
        n=lengths[0]; obj=json.loads(data[:n]); data=data[n:]
        if 'id' in obj and 'method' not in obj:
            if obj['id'] in replies: raise ValueError('duplicate reply')
            replies[obj['id']]=obj
    return replies
def lsp(s,dirty):
    frames=[]; targets=[]
    def send(method,params,notify=False):
        item=dict(jsonrpc='2.0',method=method,params=params)
        if not notify:item['id']=len(frames)+1
        b=json.dumps(item).encode()
        frames.append(b'Content-Length: %d\r\n\r\n'%len(b)+b)
        return item.get('id')
    doc=dict(uri=file.as_uri())
    send('initialize',dict(rootUri=root.as_uri(),processId=None,capabilities={}))
    send('initialized',{},True)
    send('textDocument/didOpen',dict(textDocument=dict(**doc,version=1,text=src,languageId='milktea')),True)
    if dirty:send('textDocument/didChange',dict(textDocument=dict(**doc,version=2),contentChanges=[dict(text=s)]),True)
    i=s.index('x}')
    a=dict(textDocument=doc,position=pos(s,i))
    prep=send('textDocument/prepareRename',a)
    rename=send('textDocument/rename',dict(**a,newName='score'))
    send('shutdown',None); send('exit',None,True)
    p=run('lsp','--stdio',data=b''.join(frames))
    if p.returncode: raise RuntimeError(p.stderr)
    replies=unpack(p.stdout)
    print(replies[prep],replies[rename])
    check('result' in replies[prep] and replies[prep]['result'] is None and 'error' not in replies[prep],'prepare refuses unprovable scope')
    check('result' not in replies[rename] and 'rename/' in replies[rename].get('error',{}).get('message',''),'rename refuses')
with tempfile.TemporaryDirectory() as td:
    root=Path(td);file=root/'main.mt';file.write_bytes(src.encode())
    p=run('rename','main.mt','5',str(src.splitlines()[4].index('x}')+1),'score','--format','json')
    obj=json.loads(p.stdout)
    print(obj['diagnostics'])
    check(p.returncode==1 and not obj.get('edits') and 'rename/ambiguous-scope' in str(obj['diagnostics']),'CLI ambiguous-scope')
    lsp(src,False)
    lsp(src.replace('let x = 1','let x = 2'),True)
    check(file.read_bytes()==src.encode(),'unchanged')
sys.exit(bool(failures))
