#!/usr/bin/env python3
"""Permanent semantic-identity rename regression (M5.1.15B3).

Reproduces the independent B3 probe: module-value rename/definition/references/
prepareRename must use semantic occurrence identity (binding ids + exact imported
value sites), not name scanning.  Covers bare provider uses, split-line member
access, local receivers shadowing import aliases, a bare local with the same
name as an imported member on the same line, and self-field same-name cases.

Usage: python3 tools/rename_semantic_identity_check.py /absolute/path/to/mtc
"""
import sys, ast, json, tempfile, subprocess
from pathlib import Path

EXE = Path(sys.argv[1]).resolve()
REPO = Path(__file__).resolve().parent.parent

# Load the real LSP Server harness (per START-HERE: borrows rename_memory_check.Server).
src = (REPO / 'tools' / 'rename_memory_check.py').read_text()
tree = ast.parse(src)
body = [n for n in tree.body if isinstance(n, (ast.Import, ast.ImportFrom))]
body += [n for n in tree.body if isinstance(n, ast.ClassDef) and n.name == 'Server']
ns = {'EXE': EXE}
exec(compile(ast.Module(body=body, type_ignores=[]), 'server', 'exec'), ns)
Server = ns['Server']


def run_layout(layout):
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        src = 'import left as a\nimport right as b\n\nfunction main() -> int:\n    return a.BONUS + b.BONUS + extra()\n\n'
        extra = ('struct Box:\n    BONUS: int\n    REWARD: int\n\n'
                 'function extra() -> int:\n    let a = Box(BONUS = 5, REWARD = 9)\n    return a.BONUS\n')
        left = 'public const BONUS: int = 3\n'
        if layout == 'bare':
            left += '\npublic function get() -> int:\n    return BONUS\n'
            src = src.replace('extra()', 'a.get() + extra()')
        if layout == 'split-field':
            extra = extra.replace('a.BONUS', '(a.\n        BONUS)')
        if layout in ['other-field', 'self-field']:
            extra = extra.replace('let a =', 'let box =').replace('a.BONUS', 'box.BONUS')
        if layout == 'local-name':
            extra = 'function extra() -> int:\n    let BONUS = 5\n    return a.BONUS + BONUS\n'
        if layout == 'self-field':
            left += '\n' + extra.replace('function extra', 'public function extra')
            src = src.replace('extra()', 'a.extra()')
        else:
            src += extra
        files = {'main.mt': src, 'left.mt': left, 'right.mt': 'public const BONUS: int = 7\n'}
        for k, v in files.items():
            (root / k).write_text(v)

        def run_app():
            p = subprocess.run([str(EXE), 'build', 'main.mt', '-I', '.', '-o', 'app'],
                               cwd=root, capture_output=True)
            if p.returncode:
                return p.stderr.decode()[:300]
            return subprocess.run([str(root / 'app')], cwd=root).returncode

        before = run_app()
        s = Server(td)
        try:
            s.send('initialize', dict(rootUri=root.as_uri(), capabilities={}, processId=None))
            s.send('initialized', {}, False)
            for k, v in files.items():
                s.send('textDocument/didOpen', dict(textDocument=dict(
                    uri=(root / k).as_uri(), version=1, languageId='milktea', text=v)), False)

            def at(k, l, which=0):
                line = files[k].splitlines()[l]
                idx = -1
                for _ in range(which + 1):
                    idx = line.index('BONUS', idx + 1)
                return dict(textDocument=dict(uri=(root / k).as_uri()), position=dict(line=l, character=idx))

            rows = [('decl', at('left.mt', 0)), ('use', at('main.mt', 4))]
            if layout == 'bare':
                rows.append(('bare', at('left.mt', 3)))
            k = 'left.mt' if layout == 'self-field' else 'main.mt'
            last = len(files[k].splitlines()) - 1
            rows.append(('extra', at(k, last)))
            if layout == 'local-name':
                # The second BONUS on the same line is a bare local.
                rows.append(('local_bare', at(k, last, 1)))

            for label, params in rows:
                replies = {}
                for method, extra_param in [('definition', {}), ('references', dict(context=dict(includeDeclaration=True))), ('references', dict(context=dict(includeDeclaration=False))), ('prepareRename', {}), ('rename', dict(newName='REWARD'))]:
                    r = s.send('textDocument/' + method, dict(**params, **extra_param))
                    if method == 'rename':
                        replies['wire'] = r
                    replies[method if method not in replies else 'uses'] = r.get('result', r.get('error'))
                changes = (replies['rename'] or {}).get('changes', {})
                if changes:
                    for uri, edits in changes.items():
                        name = uri.split('/')[-1]
                        lines = files[name].splitlines(True)
                        for e in sorted(edits, key=lambda e: tuple(e['range']['start'].values()), reverse=True):
                            a, b = e['range']['start'], e['range']['end']
                            l = a['line']
                            lines[l] = lines[l][:a['character']] + e['newText'] + lines[l][b['character']:]
                        (root / name).write_text(''.join(lines))
                    replies['after'] = run_app()
                    for k2, v2 in files.items():
                        (root / k2).write_text(v2)
                yield dict(layout=layout, cursor=label, before=before, **replies)
        finally:
            s.close()


def span(uri, r):
    a, b = r['start'], r['end']
    name = uri.rsplit('/', 1)[-1]
    return name, a['line'], a['character'], b['line'], b['character']

def at_loc(k, l, c):
    return k, l, c, l, c + 5

def loc(x):
    return span(x['uri'], x['range'])


def check(rows):
    failed = 0
    for r in rows:
        k, c = r['layout'], r['cursor']
        main, left = 'main.mt', 'left.mt'
        target = at_loc(left, 0, 13)
        origins = {'decl': target, 'use': at_loc(main, 4, 13)}
        if k == 'bare':
            origins['bare'] = at_loc(left, 3, 11)
        if k == 'local-name':
            origins['extra'] = at_loc(main, 8, 13)
        want = sorted(origins.values())
        refs = sorted(map(loc, r['references']))
        uses = sorted(map(loc, r['uses']))
        w = r['wire']
        d = r['definition']
        p = r['prepareRename']
        value = 18 if k in ['bare', 'local-name'] else 15
        checks = {'build': r['before'] == value}
        if c == 'local_bare':
            decl = at_loc(main, 7, 8)
            use = at_loc(main, 8, 21)
            want_local = sorted([decl, use])
            edits = sorted((span(u, e['range']), e['newText']) for u, es in (w.get('result') or {}).get('changes', {}).items() for e in es)
            checks.update(definition=d and loc(d) == decl,
                          refs=refs == want_local,
                          uses=uses == [use],
                          prepare=p and span(at_loc(main, 8, 21)[0], p['range']) == at_loc(main, 8, 21),
                          edits='error' not in w and edits == [(s_, 'REWARD') for s_ in want_local],
                          runtime=r.get('after') == 18)
        elif c in origins:
            o = origins[c]
            edits = sorted((span(u, e['range']), e['newText']) for u, es in (w.get('result') or {}).get('changes', {}).items() for e in es)
            checks.update(definition=d and loc(d) == target,
                          refs=refs == want,
                          uses=uses == sorted(set(want) - {target}),
                          prepare=p and span(o[0], p['range']) == o,
                          edits='error' not in w and edits == [(s_, 'REWARD') for s_ in want],
                          runtime=r.get('after') == value)
        else:
            f = left if k == 'self-field' else main
            n = 3 if f == left else 7
            decl = at_loc(f, n, 4)
            label = at_loc(f, n + 4, 18 if k in ['self-field', 'other-field'] else 16)
            use = at_loc(f, n + 6, 8) if k == 'split-field' else at_loc(f, n + 5, 15 if k in ['self-field', 'other-field'] else 13)
            checks.update(definition=d is None or loc(d) == decl,
                          refs=set(refs) <= {decl, label, use},
                          uses=set(uses) <= {label, use},
                          prepare=p is None,
                          refuse='result' not in w and 'rename/' in w.get('error', {}).get('message', ''))
        bad = [x for x in checks if not checks[x]]
        print(k, c, 'FAIL ' + ','.join(bad) if bad else 'PASS')
        failed += bool(bad)
    return failed


def main():
    layouts = ['bare', 'split-field', 'other-field', 'local-name', 'self-field', 'plain']
    rows = []
    for layout in layouts:
        rows.extend(run_layout(layout))
    failed = check(rows)
    print(len(rows) - failed, 'passed,', failed, 'failed')
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
