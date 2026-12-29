"""Test the real batch-output loop without recompiling the compiler. Run from repo root."""
from pathlib import Path
from contextlib import redirect_stdout
from unittest.mock import patch
from subprocess import CompletedProcess
import sys, json, io
sys.path.insert(0,str(Path.cwd()/'tools'))
import rename_b7_provider_swap_late_check as suite

root='/fixture'
scenarios=[]
frames=[]
for i in range(16):
    r=root+str(i)
    edits={}
    expected=[]
    for file,col in [('left.mt',0),('main.mt',2)]:
        uri='file://'+r+'/'+file
        edits[uri]=[{'range':{'start':{'line':0,'character':col},'end':{'line':0,'character':col+5}},'newText':'REWARD'}]
        expected.append((uri,0,col,0,col+5,'REWARD'))
    scenarios.append(dict(kind='function', shared=True, provider_name='left',order=['main.mt'],root=r,body='function main() -> int:\n    return 0\n',sources={'left.mt':'BONUS','main.mt':'a.BONUS'},provider_file='left.mt',req_importer='main.mt',use_receiver='a',expected=expected))
    body=json.dumps({'result':{'changes':edits}}).encode()
    frames.append(b'Content-Length: %d\r\n\r\n'%len(body)+body+b'PASS late-swap\n')

def run(mutate=None):
    parts=list(frames)
    if mutate is not None:
        parts[mutate]=parts[mutate].replace(b'REWARD',b'BROKEN',1)
    with patch.object(suite.subprocess,'run',side_effect=[CompletedProcess([],0,'',''),CompletedProcess([],0,b''.join(parts),b'')]),patch.object(suite,'compile_and_run') as compile_control,redirect_stdout(io.StringIO()):
        suite.run_batched('unused','',scenarios)
        return compile_control.call_count

n=run()
print('good controls sent to compile_and_run:',n)
missed=[]
for i in range(16):
    try:run(i)
    except AssertionError as e:
        if 'edits mismatch' not in str(e):raise
    else:missed.append(i)
print('corrupted frame indices accepted:',missed)
sys.exit(int(bool(missed) or n!=16))
