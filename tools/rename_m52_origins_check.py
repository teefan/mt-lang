"""Run python3 -B origins.py /absolute/path/to/mtc. Exit 1 until M5.2 lands."""
import json, subprocess, sys, tempfile
from pathlib import Path
exe = Path(sys.argv[1]).resolve()
src = '''import std.stdio as io

function main() -> int:
    let x = 3
    io.print_format(f"Điểm 🍵 #{g(x = x)} / #{x}")
    return x

function g(x: int = 1, y: int = 2) -> int:
    return x * 10 + y
'''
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
    for i in sites(s)+[s.index('x = x'),s.index('Điểm')]:
        a=dict(textDocument=doc,position=pos(s,i))
        targets.append((i,send('textDocument/prepareRename',a),send('textDocument/rename',dict(**a,newName='score'))))
    send('shutdown',None);send('exit',None,True)
    p=run('lsp','--stdio',data=b''.join(frames))
    if p.returncode:raise RuntimeError(p.stderr)
    replies=unpack(p.stdout)
    wanted=[dict(range=span(s,i),newText='score') for i in sites(s)]
    for i,a,b in targets:
        label=('dirty' if dirty else 'open')+' '+str(pos(s,i))
        prep=replies[a]; ren=replies[b]; v=prep.get('result')
        if i in sites(s):
            check(isinstance(v,dict) and v.get('range',v)==span(s,i) and 'error' not in prep,label+' prepare')
            edits=(ren.get('result') or {}).get('changes',{})
            check('error' not in ren and set(edits)=={file.as_uri()} and sorted(edits[file.as_uri()],key=lambda e: tuple(e['range']['start'][k] for k in ('line','character')))==wanted,label+' rename')
        else:
            check('result' in prep and v is None and 'error' not in prep,label+' prepare refusal')
            check(('result' in ren and ren['result'] is None and 'error' not in ren) or ('result' not in ren and 'rename/' in ren.get('error',{}).get('message','')),label+' no edits')
with tempfile.TemporaryDirectory() as td:
    root=Path(td);file=root/'main.mt';file.write_bytes(src.encode())
    expected=[len(src[:i].encode()) for i in sites(src)]
    base=None
    for i in sites(src)+[src.index('x = x'),src.index('Điểm')]:
        line=src[:i].count('\n')+1;col=len(src[:i].split('\n')[-1].encode())+1
        p=run('rename','main.mt',str(line),str(col),'score','--format','json')
        plan=json.loads(p.stdout);label=f'CLI {line}:{col}'
        if i in sites(src):
            if base is None:base=plan.get('plan_id')
            check(p.returncode==0 and plan.get('ok') and plan.get('complete') and base and plan.get('plan_id')==base and [(e['start_byte'],e['end_byte']) for e in plan['edits']]==[(x,x+1) for x in expected],label+' exact plan')
        else:check(p.returncode==1 and plan.get('ok') is False and not plan.get('edits'),label+' refusal')
    lsp(src,False);lsp(src.replace('Điểm','🧋 Điểm mới').replace('    let x','    # shifted\n    let x'),True)
    check(file.read_bytes()==src.encode(),'disk unchanged')
print('Failures:',len(failures))
sys.exit(bool(failures))
