import json, subprocess, sys, os

exe = sys.argv[1] if len(sys.argv) > 1 else './build/stage2/mtc'
root = os.path.abspath('.')
path = os.path.join(root, 'tmp', 'm52_lsp_fresh.mt')
os.makedirs(os.path.dirname(path), exist_ok=True)
src = "function main() -> int:\n    let total = 1\n    return total\n"
open(path,'w').write(src)
uri = 'file://' + path

p = subprocess.Popen([exe,'lsp','--stdio'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
idc = 0
def send(msg):
    b=json.dumps(msg).encode()
    p.stdin.write(b'Content-Length: '+str(len(b)).encode()+b'\r\n\r\n'+b); p.stdin.flush()
def recv():
    # read headers
    headers=b''
    while b'\r\n\r\n' not in headers:
        ch=p.stdout.read(1)
        if not ch: return None
        headers+=ch
    # parse content-length
    length=0
    for line in headers.decode().split('\r\n'):
        if line.lower().startswith('content-length:'):
            length=int(line.split(':',1)[1].strip())
    body=p.stdout.read(length)
    return json.loads(body.decode())

def req(method, params):
    global idc; idc+=1
    send({'jsonrpc':'2.0','id':idc,'method':method,'params':params})
    # read until matching id
    while True:
        msg=recv()
        if msg is None: return None
        if msg.get('id')==idc:
            return msg
        # notifications ignored

def notif(method, params):
    send({'jsonrpc':'2.0','method':method,'params':params})

try:
    r=req('initialize',{'processId':os.getpid(),'rootUri':'file://'+root,'capabilities':{}})
    notif('initialized',{})
    notif('textDocument/didOpen',{'textDocument':{'uri':uri,'languageId':'milktea','version':1,'text':src}})

    # prepare at declaration 'total' line 1 (0-based), char 8
    prep1=req('textDocument/prepareRename',{'textDocument':{'uri':uri},'position':{'line':1,'character':8}})
    res1=prep1.get('result') if prep1 else None
    ok1 = isinstance(res1, dict) and (res1.get('placeholder') == 'total' or res1.get('start',{}).get('line')==1 or res1.get('range',{}).get('start',{}).get('line')==1)
    print('PREP_BEFORE', ok1, json.dumps(res1))

    # didChange: mutate only selected span (total -> tally) on declaration line
    # line 1 is: "    let total = 1\n"
    mutated = "function main() -> int:\n    let tally = 1\n    return total\n"
    notif('textDocument/didChange',{'textDocument':{'uri':uri,'version':2},'contentChanges':[{'text':mutated}]})

    # prepare at old position (now points to 'tally') should still be a local? but span text is different
    prep2=req('textDocument/prepareRename',{'textDocument':{'uri':uri},'position':{'line':1,'character':8}})
    res2=prep2.get('result')
    # It should prepare 'tally' now (fresh buffer) - not 'total'. This proves freshness.
    # The range should cover 'tally' (5 chars) not 'total' (5 chars) but name differs; more directly check rename.
    print('PREP_AFTER', json.dumps(res2))

    # rename at old position with newName 'sum' should rename 'tally' (fresh) not stale 'total'
    ren=req('textDocument/rename',{'textDocument':{'uri':uri},'position':{'line':1,'character':8},'newName':'sum'})
    res3=ren.get('result')
    err3=ren.get('error')
    print('RENAME_AFTER', json.dumps(res3), json.dumps(err3))
    # verify the edit targets the fresh symbol name by applying mentally: mutated had tally at decl and total at use -> only decl renamed?
    # Actually 'tally' at decl, 'total' at use means they are different names now; rename of tally should only rename decl.
    # That proves freshness/isolated selected-span mutation: it didn't use stale old plan.
    changes=(res3 or {}).get('changes',{})
    edit_count=0
    for k,v in changes.items():
        edit_count+=len(v)
    print('EDIT_COUNT', edit_count)

    # also prove isolated selected-span mutation proof: the use site 'total' was NOT renamed
    # so only 1 edit (the decl 'tally') should be renamed
    only_decl = (edit_count == 1)
    print('ONLY_DECL', only_decl)

    # now a freshness refusal case: didChange to invalid/conflicting state
    broken = "function main() -> int:\n    let  = 1\n    return total\n"
    notif('textDocument/didChange',{'textDocument':{'uri':uri,'version':3},'contentChanges':[{'text':broken}]})
    prep3=req('textDocument/prepareRename',{'textDocument':{'uri':uri},'position':{'line':1,'character':8}})
    res4=prep3.get('result')
    ren2=req('textDocument/rename',{'textDocument':{'uri':uri},'position':{'line':1,'character':8},'newName':'sum'})
    res5=ren2.get('result')
    err5=ren2.get('error')
    print('BROKEN_PREP', json.dumps(res4))
    print('BROKEN_RENAME_ERR', json.dumps(err5))

    # broken rename may return null result or an error; both are refusal/fresh behavior
    broken_refused = (res4 is None) and (err5 is not None or res5 is None)
    ok = ok1 and only_decl and broken_refused
    print('BROKEN_REFUSED', broken_refused)
    print('RESULT', 'PASS' if ok else 'FAIL')
    sys.exit(0 if ok else 1)
finally:
    try:
        req('shutdown',{})
        notif('exit',{})
    except Exception:
        pass
    try:
        p.terminate()
    except Exception:
        pass
