#!/usr/bin/env python3
"""B7 callable rename: dirty/open buffer differs from disk, with astral+accented chars on the call line.
Preserves exact UTF-16 ranges from both cursors and both rename lengths; exercises didChange versions.
Does not use Python code-point slicing for UTF-16 positions."""
import json, os, subprocess, sys, tempfile
from pathlib import Path

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO, "tools"))
import rename_memory_check as rmc  # noqa: E402

def utf16_col(line: str, token: str) -> int:
    # UTF-16 code units, not Python codepoints.
    prefix = line.split(token)[0]
    return len(prefix.encode("utf-16-le")) // 2

def apply_changes(text: str, changes: list) -> str:
    # changes are LSP TextEdits with UTF-16 positions.
    lines = text.split("\n")
    # compute line starts in UTF-16 units? easier to work by line/char using utf-16.
    # Convert to list of utf-16 code units per line for safe slicing.
    def line_to_u16(s):
        return s.encode("utf-16-le")
    def u16_to_str(b):
        return b.decode("utf-16-le")
    # build flat offsets by line/col in utf-16
    # Apply edits in reverse order (descending start).
    edits = []
    for e in changes:
        r = e["range"]
        edits.append((r["start"]["line"], r["start"]["character"], r["end"]["line"], r["end"]["character"], e["newText"]))
    edits.sort(reverse=True)
    # work on per-line utf-16 arrays
    u16_lines = [line.encode("utf-16-le") for line in lines]
    for sl, sc, el, ec, new_text in edits:
        # get prefix of start line, suffix of end line
        prefix = u16_lines[sl][:sc*2]
        suffix = u16_lines[el][ec*2:]
        new_u16 = new_text.encode("utf-16-le")
        # replace lines sl..el with single merged line
        merged = prefix + new_u16 + suffix
        u16_lines[sl:el+1] = [merged]
    return "\n".join(b.decode("utf-16-le") for b in u16_lines)

def run(exe):
    rmc.EXE = exe
    with tempfile.TemporaryDirectory(prefix="mt_b7_udirty_") as td:
        root = Path(td)
        # disk text differs from open text; open text has astral + accented chars on call line
        disk = {
            'left.mt': 'public function BONUS() -> int:\n    return 3\n',
            'main.mt': 'import left as a\n\nfunction pick(label: str, value: int) -> int:\n    return value\n\nfunction main() -> int:\n    return pick("disk", a.BONUS())\n',
        }
        opened = {
            'left.mt': '# changed\npublic function BONUS() -> int:\n    return 3\n',
            'main.mt': 'import left as a\n\nfunction pick(label: str, value: int) -> int:\n    return value\n\nfunction main() -> int:\n    return pick("🍵 café", a.BONUS())\n',
        }
        for n,t in disk.items():
            (root/n).write_text(t, encoding="utf-8")
        srv = rmc.Server(str(root))
        try:
            srv.send('initialize', dict(rootUri=root.as_uri(), capabilities=dict(general=dict(positionEncodings=['utf-16'])), processId=None))
            srv.send('initialized', {}, False)
            # Open disk text first so a stale v1 analysis cannot pass.
            for n,t in disk.items():
                srv.send('textDocument/didOpen', dict(textDocument=dict(uri=(root/n).as_uri(), version=1, languageId='milktea', text=t)), False)
            # Warm both documents before changing the declaration line and call column.
            for n,l,c in [('left.mt',0,16),('main.mt',6,utf16_col(disk['main.mt'].splitlines()[6], 'BONUS'))]:
                reply = srv.send('textDocument/definition', dict(textDocument=dict(uri=(root/n).as_uri()),position=dict(line=l,character=c)))
                if not reply.get('result'):
                    raise AssertionError(reply)
            for n,t in opened.items():
                srv.send('textDocument/didChange', dict(textDocument=dict(uri=(root/n).as_uri(), version=2), contentChanges=[dict(text=t)]), False)

            line = opened['main.mt'].splitlines()[6]
            col = utf16_col(line, 'BONUS')
            # Sanity: astral char means UTF-16 col is larger than codepoint col.
            codepoint_col = line.split('BONUS')[0].__len__()  # python codepoints
            if col <= codepoint_col:
                raise AssertionError(f"test setup bad: utf16 col {col} should be > codepoint col {codepoint_col}")

            sites = [('left.mt', 1, 16), ('main.mt', 6, col)]
            for name in ('GO', 'REWARDING'):
                for n,l,c in sites:
                    resp = srv.send('textDocument/rename', dict(textDocument=dict(uri=(root/n).as_uri()), position=dict(line=l, character=c), newName=name))
                    if 'error' in resp:
                        raise AssertionError(f"rename error for {n} {name}: {resp['error']}")
                    changes = (resp.get('result') or {}).get('changes', {})
                    spans = sorted((u.split('/')[-1], e['range']['start']['line'], e['range']['start']['character'], e['range']['end']['line'], e['range']['end']['character'], e['newText']) for u,es in changes.items() for e in es)
                    expected = sorted([('left.mt',1,16,1,21,name), ('main.mt',6,col,6,col+5,name)])
                    if spans != expected:
                        raise AssertionError(f"rename spans wrong for {n} {name}:\n got={spans}\n exp={expected}")
                    if set(changes) != {(root/doc).as_uri() for doc in opened}:
                        raise AssertionError('wrong document URI set')
                    if 'documentChanges' in resp['result']:
                        raise AssertionError('unexpected second edit representation')
                    applied = {doc: apply_changes(source, changes[(root/doc).as_uri()]) for doc,source in opened.items()}
                    if applied != {doc: source.replace('BONUS',name) for doc,source in opened.items()}:
                        raise AssertionError(applied)
                # Both origins produced identical transformed bytes. Compile those bytes.
                for doc,source in applied.items():
                    (root/doc).write_text(source, encoding='utf-8')
                build = subprocess.run([exe,'build', str(root/'main.mt'), '-I', str(root), '--single-file','--no-cache','-o', str(root/('out_'+name))], capture_output=True, text=True, timeout=120)
                if build.returncode != 0:
                    raise AssertionError(f"compile after rename {name} failed:\n{build.stdout}\n{build.stderr}")
                runp = subprocess.run([str(root/('out_'+name))], capture_output=True, text=True, timeout=30)
                # function returns 3 (BONUS returns 3); main returns pick(..., BONUS()) == 3
                if runp.returncode != 3:
                    raise AssertionError(f"run after rename {name} unexpected exit: {runp.returncode} stdout={runp.stdout!r} stderr={runp.stderr!r}")
                # restore opened buffers on disk for next iteration? no, next iteration renames again from opened buffer in LSP
                # but we overwrote disk; LSP is using open buffers. Restore disk to original disk text for clarity.
                for dn,dt in disk.items():
                    (root/dn).write_text(dt, encoding='utf-8')
            print("PASS unicode dirty-buffer callable rename (astral+accented call line, didChange v2, utf16 ranges, compile+run)")
        finally:
            srv.close()

if __name__ == '__main__':
    if len(sys.argv) < 2:
        print('usage: rename_b7_unicode_dirty_check.py /abs/path/to/mtc', file=sys.stderr); sys.exit(2)
    run(sys.argv[1])
