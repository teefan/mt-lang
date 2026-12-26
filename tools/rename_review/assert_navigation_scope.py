"""Assert the additive M5.1.15B scope/identity probe (navigation_scope.py JSONL).

Locks the START-HERE.md section 1 extensions beyond the committed six rows:
  * includeDeclaration=false returns the uses only, with no provider declaration;
  * an inner-block local shadow of import alias ``a`` is a local field: null
    definition, no module references, null prepareRename and a rename refusal
    with zero edits;
  * after the block exits the alias is the imported value again, so a later
    ``a.BONUS`` resolves to the provider with the exact decl + use set.

Usage: python3 tools/rename_review/assert_navigation_scope.py <scope.jsonl>
"""
import json
import sys

rows = {}
for line in open(sys.argv[1]):
    line = line.strip()
    if line:
        r = json.loads(line)
        rows[r['case']] = r


def base(uri):
    return (uri or '').split('/')[-1]


def loc_target(loc):
    """(file, line, character) for a Location (definition / reference entry)."""
    if not loc:
        return None
    s = ((loc.get('range') or {}).get('start')) or {}
    return (base(loc.get('uri')), s.get('line'), s.get('character'))


def range_start(obj):
    """(line, character) for a bare range-bearing result (prepareRename)."""
    if not obj:
        return None
    s = ((obj.get('range') or {}).get('start')) or {}
    return (s.get('line'), s.get('character'))


def ref_set(result):
    out = set()
    for x in result or []:
        s = ((x.get('range') or {}).get('start')) or {}
        out.add((base(x.get('uri')), s.get('line'), s.get('character')))
    return out


DECL = ('left.mt', 0, 13)
USE_BEFORE = ('main.mt', 8, 19)
USE_AFTER = ('main.mt', 12, 22)
ALL = {DECL, USE_BEFORE, USE_AFTER}
USES = {USE_BEFORE, USE_AFTER}
IMPORTED_CASES = [('decl', DECL), ('use_before', USE_BEFORE), ('use_after', USE_AFTER)]

failures = []


def check(cond, msg):
    if not cond:
        failures.append(msg)


check(set(rows) == {'decl', 'use_before', 'field_block', 'use_after'},
      'unexpected case set: %r' % sorted(rows))

for case, cursor in IMPORTED_CASES:
    r = rows.get(case)
    if not r:
        failures.append('missing row %s' % case)
        continue

    check(loc_target(r.get('definition')) == DECL,
          '%s definition %r != %r' % (case, loc_target(r.get('definition')), DECL))

    refs = ref_set(r.get('references'))
    check(refs == ALL, '%s references %r != %r' % (case, sorted(refs), sorted(ALL)))

    check(range_start(r.get('prepareRename')) == (cursor[1], cursor[2]),
          '%s prepare %r != %r' % (case, range_start(r.get('prepareRename')), (cursor[1], cursor[2])))
    check((r.get('prepareRename') or {}).get('placeholder') == 'BONUS',
          '%s prepare placeholder %r' % (case, r.get('prepareRename')))

    ren = r.get('rename') or {}
    changes = ren.get('changes') or {}
    edits = set()
    texts = set()
    for uri, lst in changes.items():
        for e in lst:
            s = ((e.get('range') or {}).get('start')) or {}
            edits.add((base(uri), s.get('line'), s.get('character')))
            texts.add(e.get('newText'))
    check(edits == ALL, '%s rename edits %r != %r' % (case, sorted(edits), sorted(ALL)))
    check(texts == {'REWARD'}, '%s rename newText %r' % (case, texts))

    no_decl = ref_set(r.get('references_no_decl'))
    check(no_decl == USES,
          '%s includeDeclaration=false %r != uses %r' % (case, sorted(no_decl), sorted(USES)))
    check(not any(u == 'left.mt' for (u, _, _) in no_decl),
          '%s includeDeclaration=false leaked the declaration: %r' % (case, sorted(no_decl)))

# Inner-block shadow: the local field must never select the imported module.
f = rows.get('field_block')
if not f:
    failures.append('missing row field_block')
else:
    d = f.get('definition')
    check(not d or base(d.get('uri')) == 'main.mt',
          'shadowed field definition selected the module: %r' % (d,))

    frefs = ref_set(f.get('references'))
    check(all(u == 'main.mt' for (u, _, _) in frefs),
          'shadowed field references left the file: %r' % sorted(frefs))
    check(not any(u == 'left.mt' for (u, _, _) in frefs),
          'shadowed field references selected the provider module: %r' % sorted(frefs))

    check(f.get('prepareRename') is None,
          'shadowed field prepareRename must be null: %r' % (f.get('prepareRename'),))

    fren = f.get('rename') or {}
    check('changes' not in fren,
          'shadowed field rename must refuse with no edits, got: %r' % (fren.get('changes'),))

    check(ref_set(f.get('references_no_decl')) == set(),
          'shadowed field includeDeclaration=false not empty: %r' % (f.get('references_no_decl'),))

if failures:
    print('scope navigation: FAIL')
    for m in failures:
        print(' -', m)
    sys.exit(1)

print('scope navigation: 4/4 cases PASS '
      '(includeDeclaration=false, inner-block shadow, after-block scope exit)')
