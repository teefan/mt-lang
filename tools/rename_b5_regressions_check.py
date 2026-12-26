#!/usr/bin/env python3
"""Permanent B5 semantic-rename regressions (new 18 + extra 16 probes).

Covers:
- Unary/nested/chain constant initializer dependencies (decl & use cursors).
- Transitive closed importer dependency vs unrelated closed module.
- String interpolation imported-value occurrence.
- Shadowed import alias with method call vs field read (all cursors).
- Qualified vs bare capture, method, field/label, derived, write, closed importer.

Usage: python3 tools/rename_b5_regressions_check.py /absolute/path/to/mtc
"""
import ast
import json
import subprocess
import sys
import tempfile
from pathlib import Path

EXE = Path(sys.argv[1]).resolve()
REPO = Path(__file__).resolve().parent.parent

src = (REPO / 'tools' / 'rename_memory_check.py').read_text()
tree = ast.parse(src)
body = [n for n in tree.body if isinstance(n, (ast.Import, ast.ImportFrom))]
body += [n for n in tree.body if isinstance(n, ast.ClassDef) and n.name == 'Server']
ns = {'EXE': EXE}
exec(compile(ast.Module(body=body, type_ignores=[]), 'server', 'exec'), ns)
Server = ns['Server']


def apply_edits_and_run(root, files, changes, run_fn):
    for uri, edits in changes.items():
        k = uri.split('/')[-1]
        lines = files[k].splitlines(True)
        for e in sorted(edits, key=lambda e: tuple(e['range']['start'].values()), reverse=True):
            a, b = e['range']['start'], e['range']['end']
            l = a['line']
            lines[l] = lines[l][:a['character']] + e['newText'] + lines[l][b['character']:]
        (root / k).write_text(''.join(lines))
    after = run_fn()
    for k, v in files.items():
        (root / k).write_text(v)
    return after


def probe_new():
    rows = []
    for layout in ['unary', 'nested', 'chain', 'transitive', 'innocent', 'string', 'alias-method', 'alias-field']:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            left = 'public const BONUS: int = 3\n'
            main_src = 'import left as a\n\nfunction main() -> int:\n    return a.BONUS\n'
            files = {}
            if layout in ('unary', 'nested', 'chain'):
                expr = {'unary': '-BONUS', 'nested': '10 + -BONUS', 'chain': 'BONUS + BONUS'}[layout]
                left += 'public const SECOND: int = ' + expr + '\n'
                main_src = main_src.replace('a.BONUS', 'a.BONUS + a.SECOND + 10')
            if layout in ('transitive', 'innocent'):
                files['other.mt'] = 'import middle as m\n\npublic function extra() -> int:\n    return m.get()\n'
                files['middle.mt'] = 'import left as a\n\npublic function get() -> int:\n    return ' + ('a.BONUS' if layout == 'transitive' else '4') + '\n'
                main_src = 'import other as b\n' + main_src.replace('a.BONUS', 'a.BONUS + b.extra()')
            if layout == 'string':
                main_src = 'import std.stdio as io\n' + main_src.replace('    return', '    io.print_format(f"#{a.BONUS}")\n    return')
            if layout.startswith('alias-'):
                main_src = main_src.replace('    return a.BONUS', '    let n = a.BONUS\n    let a = Box(x = 5)\n    return n + a.BONUS()') + '\nstruct Box:\n    x: int\n\nextending Box:\n    function BONUS() -> int:\n        return this.x\n'
                if layout == 'alias-field':
                    main_src = main_src.split('extending')[0].replace('BONUS()', 'BONUS').replace('x = 5', 'BONUS = 5').replace('x: int', 'BONUS: int')
            files.update({'main.mt': main_src, 'left.mt': left})
            for k, v in files.items():
                (root / k).write_text(v)

            def run_app():
                p = subprocess.run([str(EXE), 'build', 'main.mt', '-I', '.', '-I', str(REPO), '-o', 'app'], cwd=root, capture_output=True)
                if p.returncode:
                    return p.stderr.decode()[:300]
                return subprocess.run([str(root / 'app')], cwd=root, capture_output=True).returncode

            before = run_app()
            s = Server(td)
            try:
                s.send('initialize', dict(rootUri=root.as_uri(), capabilities={}, processId=None))
                s.send('initialized', {}, False)
                for k, v in files.items():
                    if k in ('other.mt', 'middle.mt'):
                        continue
                    s.send('textDocument/didOpen', dict(textDocument=dict(uri=(root / k).as_uri(), version=1, languageId='milktea', text=v)), False)

                def at(k, l):
                    return dict(textDocument=dict(uri=(root / k).as_uri()), position=dict(line=l, character=files[k].splitlines()[l].index('BONUS')))

                targets = [('use', at('main.mt', next(i for i, l in enumerate(main_src.splitlines()) if 'a.BONUS' in l and 'print_format' not in l)))]
                targets.append(('decl', at('left.mt', 0)))
                if layout == 'alias-method':
                    targets.extend([('call', at('main.mt', 5)), ('method', at('main.mt', 11))])
                for label, params in targets:
                    replies = {}
                    for method, extra in [('definition', {}), ('references', dict(context=dict(includeDeclaration=True))), ('references', dict(context=dict(includeDeclaration=False))), ('prepareRename', {}), ('rename', dict(newName='REWARD'))]:
                        r = s.send('textDocument/' + method, dict(**params, **extra))
                        if method == 'rename':
                            replies['wire'] = r
                        replies[method if method not in replies else 'uses'] = r.get('result', r.get('error'))
                    changes = (replies['rename'] or {}).get('changes', {})
                    if changes:
                        replies['after'] = apply_edits_and_run(root, files, changes, run_app)
                    row = json.loads(json.dumps(dict(layout=layout, cursor=label, before=before, **replies)).replace(root.as_uri() + '/', ''))
                    rows.append(row)
            finally:
                s.close()
    return rows


def check_new(rows):
    v = {'unary': 10, 'nested': 20, 'chain': 19, 'transitive': 6, 'innocent': 7, 'string': 3, 'alias-method': 8, 'alias-field': 8}
    keys = [(k, c) for k in v for c in ['decl', 'use']] + [('alias-method', 'call'), ('alias-method', 'method')]
    if sorted(keys) != sorted((r['layout'], r['cursor']) for r in rows):
        print('new: missing/extra row')
        return 1

    def span(file, e):
        a, b = e['range']['start'], e['range']['end']
        return file, a['line'], a['character'], b['line'], b['character']

    def exact(f, l, c):
        return f, l, c, l, c + 5

    def loc(e):
        return span(e['uri'], e)

    fail = 0
    for r in rows:
        k, c = r['layout'], r['cursor']
        w = r['wire']
        checks = {'original': r['before'] == v[k]}
        if k == 'transitive':
            checks['refusal'] = 'result' not in w and 'rename/' in w.get('error', {}).get('message', '')
        else:
            m, l = 'main.mt', 'left.mt'
            decl = exact(l, 0, 13)
            use = exact(m, 3, 13)
            extras = []
            if k in ('unary', 'nested', 'chain'):
                extras = [exact(l, 1, i) for i in {'unary': [28], 'nested': [33], 'chain': [27, 35]}[k]]
            if k == 'innocent':
                use = exact(m, 4, 13)
            if k == 'string':
                use = exact(m, 5, 13)
                extras = [exact(m, 4, 26)]
            if k.startswith('alias-'):
                use = exact(m, 3, 14)
            if c in ['call', 'method']:
                decl, use = exact(m, 11, 13), exact(m, 5, 17)
            origin = decl if c in ('decl', 'method') else use
            expected = sorted([decl, use] + extras)
            edits = sorted((span(f, e), e['newText']) for f, es in (w.get('result') or {}).get('changes', {}).items() for e in es)
            checks.update(
                definition=r['definition'] and loc(r['definition']) == decl,
                references=sorted(map(loc, r['references'] or [])) == expected,
                uses=sorted(map(loc, r['uses'] or [])) == sorted([use] + extras),
                prepare=r['prepareRename'] and span(origin[0], r['prepareRename']) == origin,
                edits='error' not in w and edits == [(s, 'REWARD') for s in expected],
                runtime=r.get('after') == v[k],
            )
        bad = [a for a, b in checks.items() if not b]
        print('new', k, c, 'FAIL ' + ','.join(bad) if bad else 'PASS')
        fail += bool(bad)
    print(f'new: {len(rows) - fail} passed, {fail} failed')
    return fail


def probe_extra():
    rows = []
    for layout in ['qualified', 'bare-capture', 'method', 'field', 'derived', 'write', 'closed']:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            left = 'public const BONUS: int = 3\n'
            main_src = 'import left as a\n\nfunction main() -> int:\n    return a.BONUS\n'
            files = {}
            if layout == 'qualified':
                main_src = main_src.replace('    return a.BONUS', '    let REWARD = 5\n    return a.BONUS + REWARD')
            if layout == 'bare-capture':
                left += '\npublic function get() -> int:\n    let REWARD = 5\n    return BONUS + REWARD\n'
                main_src = main_src.replace('a.BONUS', 'a.BONUS + a.get()')
            if layout == 'derived':
                left += 'public const SECOND: int = BONUS + 1\n'
                main_src = main_src.replace('a.BONUS', 'a.BONUS + a.SECOND')
            if layout == 'write':
                left = 'public var BONUS: int = 3\n\npublic function bump() -> int:\n    BONUS = 5\n    return BONUS\n'
                main_src = main_src.replace('a.BONUS', 'a.bump() + a.BONUS')
            if layout == 'closed':
                files['other.mt'] = 'import left as a\n\npublic function extra() -> int:\n    return a.BONUS\n'
                main_src = 'import other as b\n' + main_src.replace('a.BONUS', 'a.BONUS + b.extra()')
            if layout == 'field':
                left += '\nstruct Box:\n    BONUS: int\n\npublic function get() -> int:\n    let box = Box(BONUS = 5)\n    return box.BONUS\n'
                main_src = main_src.replace('a.BONUS', 'a.BONUS + a.get()')
            if layout == 'method':
                main_src = 'function main() -> int:\n    let s = Box(x = 3)\n    return s.BONUS()\n\nstruct Box:\n    x: int\n\nextending Box:\n    function BONUS() -> int:\n        return this.x\n'
            files['main.mt'] = main_src
            if layout != 'method':
                files['left.mt'] = left
            for k, v in files.items():
                (root / k).write_text(v)

            def run_app():
                p = subprocess.run([str(EXE), 'build', 'main.mt', '-I', '.', '-o', 'app'], cwd=root, capture_output=True)
                if p.returncode:
                    return p.stderr.decode()[:300]
                return subprocess.run([str(root / 'app')], cwd=root).returncode

            before = run_app()
            s = Server(td)
            try:
                s.send('initialize', dict(rootUri=root.as_uri(), capabilities={}, processId=None))
                s.send('initialized', {}, False)
                for k, v in files.items():
                    if k == 'other.mt':
                        continue
                    s.send('textDocument/didOpen', dict(textDocument=dict(uri=(root / k).as_uri(), version=1, languageId='milktea', text=v)), False)

                def at(k, l):
                    return dict(textDocument=dict(uri=(root / k).as_uri()), position=dict(line=l, character=files[k].splitlines()[l].index('BONUS')))

                targets = [('use', at('main.mt', next(i for i, l in enumerate(main_src.splitlines()) if 'BONUS' in l)))]
                if layout == 'method':
                    targets.append(('decl', at('main.mt', 8)))
                else:
                    targets.append(('decl', at('left.mt', 0)))
                if layout == 'field':
                    targets.extend([('member', at('left.mt', 3)), ('label', at('left.mt', 6))])
                for label, params in targets:
                    replies = {}
                    for method, extra in [('definition', {}), ('references', dict(context=dict(includeDeclaration=True))), ('references', dict(context=dict(includeDeclaration=False))), ('prepareRename', {}), ('rename', dict(newName='REWARD'))]:
                        r = s.send('textDocument/' + method, dict(**params, **extra))
                        if method == 'rename':
                            replies['wire'] = r
                        replies[method if method not in replies else 'uses'] = r.get('result', r.get('error'))
                    changes = (replies['rename'] or {}).get('changes', {})
                    if changes:
                        replies['after'] = apply_edits_and_run(root, files, changes, run_app)
                    row = json.loads(json.dumps(dict(layout=layout, cursor=label, before=before, **replies)).replace(root.as_uri() + '/', ''))
                    rows.append(row)
            finally:
                s.close()
    return rows


def check_extra(rows):
    m, l = 'main.mt', 'left.mt'
    D = (l, 0, 13)
    U = (m, 3, 13)
    expected = {
        'qualified': (8, [D, (m, 4, 13)]),
        'method': (3, [(m, 8, 13), (m, 2, 13)]),
        'field': (8, [D, U]),
        'derived': (7, [D, (l, 1, 27), U]),
        'write': (10, [(l, 0, 11), (l, 3, 4), (l, 4, 11), (m, 3, 24)]),
        'bare-capture': (11, []),
        'closed': (6, []),
    }
    keys = [(k, c) for k in expected for c in ['use', 'decl']] + [('field', 'member'), ('field', 'label')]
    if sorted((r['layout'], r['cursor']) for r in rows) != sorted(keys):
        print('extra: wrong rows')
        return 1

    def loc(f, e):
        a, b = e['range']['start'], e['range']['end']
        return f, a['line'], a['character'], b['line'], b['character']

    def norm(positions):
        return sorted((f, i, j, i, j + 5) for f, i, j in positions)

    bad = 0
    for r in rows:
        k, c = r['layout'], r['cursor']
        value, pos = expected[k]
        w = r['wire']
        d = r['definition']
        checks = {'before': r['before'] == value}
        if c in ['member', 'label']:
            pos = []
            checks.update(
                definition=d is None or loc(d['uri'], d) == norm([(l, 3, 4)])[0],
                prep=r['prepareRename'] is None,
                refs=all(e['uri'] == l and e['range']['start']['line'] in [3, 6, 7] for e in r['references'] or []),
            )
        if not pos:
            checks.update(refusal='result' not in w and 'rename/' in w.get('error', {}).get('message', ''))
        else:
            edits = sorted((loc(f, e), e['newText']) for f, es in (w.get('result') or {}).get('changes', {}).items() for e in es)
            checks.update(
                edits=edits == [(x, 'REWARD') for x in norm(pos)],
                after=r.get('after') == value,
                definition=d and loc(d['uri'], d) == norm(pos[:1])[0],
                prep=bool(r['prepareRename']),
            )
            if k != 'method':
                for key, sites in [('references', pos), ('uses', pos[1:])]:
                    checks[key] = sorted(loc(e['uri'], e) for e in r[key] or []) == norm(sites)
        failed = [n for n, v in checks.items() if not v]
        bad += bool(failed)
        print('extra', k, c, 'FAIL ' + ','.join(failed) if failed else 'PASS')
    print(f'extra: {len(rows) - bad} passed, {bad} failed')
    return bad


def main():
    mode = sys.argv[2] if len(sys.argv) > 2 else 'all'
    bad = 0
    if mode in ('all', 'new'):
        bad += check_new(probe_new())
    if mode in ('all', 'extra'):
        bad += check_extra(probe_extra())
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
