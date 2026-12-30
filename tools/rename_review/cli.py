import json,sys,subprocess,tempfile
from pathlib import Path
exe=Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory() as td:
    root=Path(td)
    def run(*args):
        return subprocess.run([exe,*args],cwd=root,capture_output=True,text=True,timeout=45)
    for p in (Path(__file__).parent/'minimal').glob('*.mt'):
        (root/p.name).write_text(p.read_text().replace('let a =','let box =').replace('return a.BONUS','return box.BONUS'))
    before=run('run','-I','.','main.mt')
    print('before',before.returncode,before.stderr)
    args=['rename','main.mt','9','9','a','--format','json','-I','.']
    preview=run(*args)
    print(preview.stdout,preview.stderr)
    plan=json.loads(preview.stdout)
    applied=run(*args,'--apply',plan['plan_id'])
    print('apply',applied.returncode,applied.stdout,applied.stderr)
    after=run('run','-I','.','main.mt')
    print('after',after.returncode,after.stderr)
    assert before.returncode==after.returncode==5 and applied.returncode==0
