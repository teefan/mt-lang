import json, os, subprocess, sys, tempfile, pathlib

exe = sys.argv[1] if len(sys.argv) > 1 else './build/stage2/mtc'
root = pathlib.Path(tempfile.mkdtemp(prefix='mt-rename-redirect-'))
src = root / 'src'
src.mkdir()
(root/'package.toml').write_text('[package]\nname = "scorelib"\nversion = "0.1.0"\nkind = "library"\nsource_root = "src"\n')
(root/'src/score.mt').write_text("import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n")

real1 = root / 'real1'
real2 = root / 'real2'
real1.mkdir(); real2.mkdir()
(real1/'tools.mt').write_text("public function add(a: int) -> int:\n    return a + 1\n")
(real2/'tools.mt').write_text("public function add(a: int) -> int:\n    return a + 2\n")
# dep is a symlink to real1/tools.mt
dep = src/'tools.mt'
os.symlink(str(real1/'tools.mt'), str(dep))

def run(*args):
    return subprocess.run([exe, *args], cwd=root, capture_output=True, text=True)

p = run('rename','src/score.mt','4','9','sum','--format','json')
plan = json.loads(p.stdout)
print('INSPECT_OK', p.returncode == 0, plan.get('ok'))

# redirect provider: point symlink to a different canonical path (real2)
os.unlink(dep)
os.symlink(str(real2/'tools.mt'), str(dep))

p2 = run('rename','src/score.mt','4','9','sum','--apply', plan['plan_id'], '--format','json')
res = json.loads(p2.stdout) if p2.stdout.strip() else {}
code = None
diags = res.get('diagnostics', [])
if diags:
    code = diags[0].get('code')
score = (src/'score.mt').read_text()
dep_target = os.path.realpath(str(dep))
print('APPLY_OK', p2.returncode == 0, res.get('ok'))
print('CODE', code)
print('SCORE_PRESERVED', score == "import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n")
print('DEP_REDIRECTED', dep_target == str((real2/'tools.mt').resolve()))
ok = (p.returncode == 0 and plan.get('ok') is True and p2.returncode != 0 and res.get('ok') is False and code == 'rename/stale-plan' and score == "import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n" and dep_target == str((real2/'tools.mt').resolve()))
print('RESULT', 'PASS' if ok else 'FAIL')
sys.exit(0 if ok else 1)
