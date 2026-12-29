"""M5.1.15B additive scope/identity probe (START-HERE.md section 1).

Runs the same left/right/consumer combined fixture as navigation.py and adds
the cases the committed six-row oracle does not cover:

* references with includeDeclaration=false return the uses only (no provider
  declaration);
* a local ``a`` shadowing import alias ``a`` inside a nested ``if`` block is a
  local field: definition/references/prepareRename/rename must never select the
  imported module;
* after the block exits the shadow is gone, so a later ``a.BONUS`` is the
  imported value again (definition left, exact references + rename edits).

From the repo root:  python3 tools/rename_review/navigation_scope.py tmp/mtc-dev
Output is one JSON object per cursor; assert with assert_navigation_scope.py.
"""
import sys, ast, json, tempfile
from pathlib import Path

tree = ast.parse(Path('tools/rename_memory_check.py').read_text())
tree.body = [n for n in tree.body if isinstance(n, (ast.ClassDef, ast.Import, ast.ImportFrom))]
ns = {'EXE': Path(sys.argv[1]).resolve()}
exec(compile(tree, 'server', 'exec'), ns)

SRC = (
    'import left as a\n'
    'import right as b\n'
    '\n'
    'struct Box:\n'
    '    BONUS: int\n'
    '    REWARD: int\n'
    '\n'
    'function main() -> int:\n'
    '    let before = a.BONUS + b.BONUS\n'
    '    if before > 0:\n'
    '        let a = Box(BONUS = 5, REWARD = 9)\n'
    '        let shadowed = a.BONUS\n'
    '    return before + a.BONUS\n'
)
FILES = {
    'main.mt': SRC,
    'left.mt': 'public const BONUS: int = 3\n',
    'right.mt': 'public const BONUS: int = 7\n',
}

with tempfile.TemporaryDirectory() as td:
    root = Path(td)
    for k, v in FILES.items():
        (root / k).write_text(v)
    s = ns['Server'](td)
    try:
        s.send('initialize', dict(rootUri=root.as_uri(), capabilities={}, processId=None))
        s.send('initialized', {}, False)
        for k, v in FILES.items():
            s.send('textDocument/didOpen', dict(textDocument=dict(
                uri=(root / k).as_uri(), version=1, languageId='milktea', text=v)), False)

        lines = FILES['main.mt'].splitlines()

        def main_pos(fragment, token='BONUS'):
            for i, line in enumerate(lines):
                if fragment in line:
                    return dict(textDocument=dict(uri=(root / 'main.mt').as_uri()),
                                position=dict(line=i, character=line.index(token)))
            raise AssertionError('fragment not found: %r' % (fragment,))

        decl_params = dict(textDocument=dict(uri=(root / 'left.mt').as_uri()),
                           position=dict(line=0, character=13))
        cursors = [
            ('decl', decl_params),
            ('use_before', main_pos('let before =')),
            ('field_block', main_pos('let shadowed =')),
            ('use_after', main_pos('return before +')),
        ]
        for label, params in cursors:
            replies = {}
            for method, extra in [
                ('definition', {}),
                ('references', dict(context=dict(includeDeclaration=True))),
                ('prepareRename', {}),
                ('rename', dict(newName='REWARD')),
            ]:
                r = s.send('textDocument/' + method, dict(**params, **extra))
                replies[method] = r.get('result', r.get('error'))
            # includeDeclaration=false: uses only, no provider declaration.
            rfalse = s.send('textDocument/references', dict(
                **params, context=dict(includeDeclaration=False)))
            replies['references_no_decl'] = rfalse.get('result', rfalse.get('error'))
            print(json.dumps(dict(case=label, **replies)).replace(root.as_uri() + '/', ''), flush=True)
    finally:
        s.close()
