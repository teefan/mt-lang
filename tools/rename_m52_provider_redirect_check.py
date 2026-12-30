import json, os, subprocess, sys, tempfile, pathlib

exe = sys.argv[1] if len(sys.argv) > 1 else './build/stage2/mtc'

def run_in(root, *args):
    return subprocess.run([exe, *args], cwd=root, capture_output=True, text=True)

def make_case(prefix, dep2_content):
    root = pathlib.Path(tempfile.mkdtemp(prefix=prefix))
    src = root / 'src'
    src.mkdir()
    (root/'package.toml').write_text('[package]\nname = "scorelib"\nversion = "0.1.0"\nkind = "library"\nsource_root = "src"\n')
    (root/'src/score.mt').write_text("import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n")
    real1 = root / 'real1'
    real2 = root / 'real2'
    real1.mkdir(); real2.mkdir()
    dep1_content = "public function add(a: int) -> int:\n    return a + 1\n"
    (real1/'tools.mt').write_text(dep1_content)
    (real2/'tools.mt').write_text(dep2_content)
    dep = src/'tools.mt'
    os.symlink(str(real1/'tools.mt'), str(dep))
    return root, src, dep, real1, real2

# Control: different provider contents => redirect must be refused (existing behavior).
root, src, dep, real1, real2 = make_case('mt-rename-redirect-diff-', "public function add(a: int) -> int:\n    return a + 2\n")
p = run_in(root, 'rename','src/score.mt','4','9','sum','--format','json')
plan = json.loads(p.stdout)
os.unlink(dep)
os.symlink(str(real2/'tools.mt'), str(dep))
p2 = run_in(root, 'rename','src/score.mt','4','9','sum','--apply', plan['plan_id'], '--format','json')
res = json.loads(p2.stdout) if p2.stdout.strip() else {}
code = None
diags = res.get('diagnostics', [])
if diags:
    code = diags[0].get('code')
score = (src/'score.mt').read_text()
dep_target = os.path.realpath(str(dep))
control_ok = (p.returncode == 0 and plan.get('ok') is True and p2.returncode != 0 and res.get('ok') is False and code == 'rename/stale-plan' and score == "import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n" and dep_target == str((real2/'tools.mt').resolve()))
print('CONTROL_DIFFERENT_CONTENT', 'PASS' if control_ok else 'FAIL')
if not control_ok:
    print('  plan_ok=', plan.get('ok'), 'apply_ok=', res.get('ok'), 'code=', code)
    print('  score_preserved=', score == "import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n")
    print('  dep_target=', dep_target)

# Regression: IDENTICAL provider contents but different canonical provider identity.
# Preview on real1, redirect symlink to real2 (same bytes), re-preview must produce
# a different plan ID (identity-bound), applying original ID must be refused as stale,
# target/redirect preserved, and fresh apply on re-previewed plan must succeed.
root2, src2, dep2, real1b, real2b = make_case('mt-rename-redirect-same-', "public function add(a: int) -> int:\n    return a + 1\n")
p3 = run_in(root2, 'rename','src/score.mt','4','9','sum','--format','json')
plan1 = json.loads(p3.stdout)
os.unlink(dep2)
os.symlink(str(real2b/'tools.mt'), str(dep2))
# Re-preview after redirect (same contents, different canonical provider path).
p4 = run_in(root2, 'rename','src/score.mt','4','9','sum','--format','json')
plan2 = json.loads(p4.stdout) if p4.stdout.strip() else {}
# Apply ORIGINAL plan id after redirect.
p5 = run_in(root2, 'rename','src/score.mt','4','9','sum','--apply', plan1.get('plan_id',''), '--format','json')
res5 = json.loads(p5.stdout) if p5.stdout.strip() else {}
code5 = None
diags5 = res5.get('diagnostics', [])
if diags5:
    code5 = diags5[0].get('code')
score_after_stale = (src2/'score.mt').read_text()
dep_target_after_stale = os.path.realpath(str(dep2))
ids_different = plan1.get('plan_id') and plan2.get('plan_id') and plan1['plan_id'] != plan2['plan_id']
stale_refused = (p5.returncode != 0 and res5.get('ok') is False and code5 == 'rename/stale-plan')
target_preserved = score_after_stale == "import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n"
redirect_preserved = dep_target_after_stale == str((real2b/'tools.mt').resolve())

# Fresh apply on the re-previewed plan must succeed.
p6 = run_in(root2, 'rename','src/score.mt','4','9','sum','--apply', plan2.get('plan_id',''), '--format','json')
res6 = json.loads(p6.stdout) if p6.stdout.strip() else {}
score_after_fresh = (src2/'score.mt').read_text()
fresh_ok = (p6.returncode == 0 and res6.get('ok') is True and score_after_fresh == "import tools as t\n\nfunction main() -> int:\n    let sum = t.add(1)\n    return sum\n")

same_ok = ids_different and stale_refused and target_preserved and redirect_preserved and fresh_ok
print('IDENTICAL_CONTENT_IDS_DIFFERENT', ids_different)
print('IDENTICAL_CONTENT_STALE_REFUSED', stale_refused, 'code=', code5)
print('IDENTICAL_CONTENT_TARGET_PRESERVED', target_preserved)
print('IDENTICAL_CONTENT_REDIRECT_PRESERVED', redirect_preserved)
print('IDENTICAL_CONTENT_FRESH_APPLY', fresh_ok)
print('IDENTICAL_CONTENT_RESULT', 'PASS' if same_ok else 'FAIL')

ok = control_ok and same_ok
print('RESULT', 'PASS' if ok else 'FAIL')
sys.exit(0 if ok else 1)
