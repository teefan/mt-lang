import json,sys,subprocess,re,tempfile
from pathlib import Path
EXE=Path(sys.argv[1]).resolve()
def _m515_pos(text, line_fragment, token):
    for i, line in enumerate(text.splitlines()):
        if line_fragment in line:
            return (i, line.index(token))
    raise AssertionError("line fragment not found: %r" % (line_fragment,))


def _m515_run(root, entry):
    r = subprocess.run(
        [EXE, "run", "-I", ".", entry], cwd=root,
        capture_output=True, timeout=90,
    )
    err = r.stderr.decode().replace(str(root), "ROOT")[:160]
    return [r.returncode, r.stdout.decode(), err]


def _m515_apply(root, changes):
    applied = {}
    for uri, edits in changes.items():
        path = Path(uri[7:]) if uri.startswith("file://") else Path(uri)
        lines = path.read_text().splitlines(True)
        for e in sorted(
            edits,
            key=lambda x: (x["range"]["start"]["line"], x["range"]["start"]["character"]),
            reverse=True,
        ):
            s, en = e["range"]["start"], e["range"]["end"]
            assert s["line"] == en["line"], "unexpected multiline edit: %r" % (e,)
            i = s["line"]
            b = lines[i].encode("utf-16-le")
            lines[i] = (
                b[:2 * s["character"]]
                + e["newText"].encode("utf-16-le")
                + b[2 * en["character"]:]
            ).decode("utf-16-le")
        text = "".join(lines)
        path.write_text(text)
        applied[path.name] = text
    return applied


def drive_project(files, entry, position, new_name):
    """Open a multi-file disposable project, rename, apply and run before/after."""
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        for name, text in disk.items():
            (root / name).write_text(text)
        frames = []
        request_id = [0]

        def add(method, params, request=True):
            obj = dict(jsonrpc="2.0", method=method, params=params)
            if request:
                request_id[0] += 1
                obj["id"] = request_id[0]
            body = json.dumps(obj).encode()
            frames.append(b"Content-Length: %d\r\n\r\n" % len(body) + body)

        add("initialize", dict(processId=None, rootUri=root.as_uri(), capabilities={}))
        add("initialized", {}, False)
        for name, text in disk.items():
            if name in closed: continue
            add("textDocument/didOpen", dict(textDocument=dict(
                uri=(root / name).as_uri(), languageId="milktea", version=1, text=text)), False)
        for name,text in files.items():
            if text!=disk[name]:
                add("textDocument/didChange",dict(textDocument=dict(uri=(root/name).as_uri(),version=2),contentChanges=[dict(text=text)]),False)
        line, character = position
        add("textDocument/rename", dict(
            textDocument=dict(uri=(root / entry).as_uri()),
            position=dict(line=line, character=character), newName=new_name))
        add("shutdown", None)
        add("exit", None, False)

        result = subprocess.run(
            [EXE, "lsp", "--stdio"], cwd=root, input=b"".join(frames),
            capture_output=True, timeout=30,
        )
        responses = [
            json.loads(chunk)
            for chunk in re.split(rb"Content-Length: \d+\r\n\r\n", result.stdout)
            if chunk.strip()
        ]
        reply = None
        for response in responses:
            if "method" in response or response.get("id")!=2:
                continue
            res = response.get("result")
            if "error" in response or (isinstance(res, dict) and "changes" in res):
                reply = response
                break
        changes = {}
        error = (reply or {}).get("error")
        res = (reply or {}).get("result")
        if isinstance(res, dict) and "changes" in res:
            changes = res["changes"]

        for name,text in files.items():
            assert (root/name).read_text()==disk[name]
            (root/name).write_text(text)
        before = _m515_run(root, 'main.mt')
        applied = _m515_apply(root, changes) if changes else {}
        after = _m515_run(root, 'main.mt') if changes else before
        return dict(reply=reply, error=error, changes=changes,
                    before=before, after=after, applied=applied)


closed=[]
main='import flat_mod\n\nfunction main() -> int:\n    return flat_mod.BONUS\n'
provider='public const BONUS: int = 3\n\npublic function internal() -> int:\n    return BONUS + 1\n'
for case in ['shift','new','both','consumer','alias','local']:
    for order in [0,1]:
        for cursor in ['decl','use']:
            files={'main.mt':main,'flat_mod.mt':provider}
            if order: files=dict(reversed(list(files.items())))
            disk=files.copy()
            if case=='shift':files['flat_mod.mt']='# moved\n\n'+provider
            if case=='new':disk['flat_mod.mt']=provider.replace('BONUS','OTHER')
            if case=='both':disk={k:v.replace('BONUS','OTHER') for k,v in files.items()}
            if case=='consumer':files['main.mt']=main.replace('flat_mod.BONUS','flat_mod.BONUS + flat_mod.BONUS')
            if case=='alias':files['main.mt']=main.replace('import flat_mod','import flat_mod as fm').replace('flat_mod.BONUS','fm.BONUS')
            if case=='local':files['main.mt']=main.replace('    return','    let REWARD = 9\n    return').replace('flat_mod.BONUS','flat_mod.BONUS + REWARD')
            entry='flat_mod.mt' if cursor=='decl' else 'main.mt'
            pos=_m515_pos(files[entry],'const BONUS' if cursor=='decl' else '.BONUS','BONUS')
            r=drive_project(files,entry,pos,'REWARD')
            expected={'consumer':6,'local':12}.get(case,3)
            ok=r['before']==r['after']==[expected,'',''] and r['applied']=={k:v.replace('BONUS','REWARD') for k,v in files.items()}
            print(json.dumps(dict(case=f'{case}-{order}-{cursor}',ok=ok,files=files,disk=disk,**r)),flush=True)
