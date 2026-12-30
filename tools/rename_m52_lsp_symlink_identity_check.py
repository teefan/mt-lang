import json
import os
import subprocess
import sys
import tempfile

exe = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else "./build/stage2/mtc")


def send(p, msg):
    b = json.dumps(msg).encode()
    p.stdin.write(b"Content-Length: " + str(len(b)).encode() + b"\r\n\r\n" + b)
    p.stdin.flush()


def read_msg(p, timeout_s=10):
    import select
    fd = p.stdout.fileno()
    headers = b""
    while b"\r\n\r\n" not in headers:
        r, _, _ = select.select([fd], [], [], timeout_s)
        if not r:
            return None
        ch = os.read(fd, 1)
        if not ch:
            return None
        headers += ch
    length = 0
    for line in headers.decode().split("\r\n"):
        if line.lower().startswith("content-length:"):
            length = int(line.split(":", 1)[1].strip())
    body = b""
    while len(body) < length:
        r, _, _ = select.select([fd], [], [], timeout_s)
        if not r:
            return None
        chunk = os.read(fd, length - len(body))
        if not chunk:
            return None
        body += chunk
    return json.loads(body.decode())


def make_client(root):
    p = subprocess.Popen([exe, "lsp", "--stdio"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    state = {"id": 200}

    def _respond(msg):
        mid = msg.get("id")
        method = msg.get("method")
        if method == "workspace/configuration":
            params = msg.get("params", {})
            items = params if isinstance(params, list) else params.get("items", [])
            send(p, {"jsonrpc": "2.0", "id": mid, "result": [None for _ in items]})
        elif method in ("client/registerCapability", "window/workDoneProgress/create"):
            send(p, {"jsonrpc": "2.0", "id": mid, "result": None})
        else:
            send(p, {"jsonrpc": "2.0", "id": mid, "result": None})

    def req(method, params, timeout_s=15):
        state["id"] += 1
        req_id = state["id"]
        send(p, {"jsonrpc": "2.0", "id": req_id, "method": method, "params": params})
        while True:
            msg = read_msg(p, timeout_s)
            if msg is None:
                return None
            if "method" in msg and "id" in msg:
                _respond(msg)
                continue
            if msg.get("id") == req_id:
                return msg

    def notif(method, params):
        send(p, {"jsonrpc": "2.0", "method": method, "params": params})

    return p, req, notif


def shutdown(p, req, notif):
    try:
        req("shutdown", {})
        notif("exit", {})
    except Exception:
        pass
    try:
        p.wait(timeout=5)
    except Exception:
        try:
            p.kill()
        except Exception:
            pass


def expect(cond, label):
    if not cond:
        print("FAIL", label)
        sys.exit(1)


def uri_for(path):
    return "file://" + path


def pull_diags(req, uri):
    res = req("textDocument/diagnostic", {"textDocument": {"uri": uri}})
    if res is None:
        return None, res
    if "error" in res:
        return None, res
    result = res.get("result")
    if isinstance(result, dict) and "items" in result:
        return result["items"], res
    return res.get("result"), res


def assert_rename_refused(res, label):
    expect(res is not None, label + " response")
    has_error = "error" in res
    result = res.get("result")
    if isinstance(result, dict):
        changes = result.get("changes")
        if isinstance(changes, dict):
            expect(all(not v for v in changes.values()), label + " no actionable changes")
        doc_changes = result.get("documentChanges")
        if isinstance(doc_changes, list):
            expect(len(doc_changes) == 0, label + " no actionable documentChanges")
    if has_error:
        return
    expect(result is None or (isinstance(result, dict) and len(result.get("changes", {})) == 0), label + " no edits")


def assert_rename_success(res, score_uri, label):
    expect(res is not None and "error" not in res, label + " response ok")
    result = res.get("result")
    expect(isinstance(result, dict), label + " result dict")
    changes = result.get("changes") or {}
    flat = []
    for _, edits in changes.items():
        for e in edits:
            flat.append((e["range"]["start"]["line"], e["range"]["start"]["character"], e["range"]["end"]["character"], e["newText"]))
    expect(len(flat) == 2, label + " edit count")
    expect((3, 8, 13, "sum") in flat, label + " decl edit")
    expect((4, 11, 16, "sum") in flat, label + " use edit")
    expect(set(changes.keys()) == {score_uri}, label + " only score uri")


GOOD_TOOLS = "public function add(a: int) -> int:\n    return a + 1\n"
BAD_TOOLS = "public function add(a: int ->\n"
SCORE = (
    "import tools as t\n"
    "\n"
    "function main() -> int:\n"
    "    let total = t.add(1)\n"
    "    return total\n"
)


def run_case_open_real_loaded_via_symlink():
    with tempfile.TemporaryDirectory() as td:
        root = os.path.realpath(td)
        src = os.path.join(root, "src")
        real = os.path.join(root, "real")
        os.makedirs(src)
        os.makedirs(real)
        with open(os.path.join(root, "package.toml"), "w") as f:
            f.write('source_root="src"\nkind="library"\nname="scorelib"\nversion="0.1.0"\n')
        real_tools = os.path.join(real, "tools.mt")
        symlink_tools = os.path.join(src, "tools.mt")
        score_path = os.path.join(src, "score.mt")
        with open(real_tools, "w") as f:
            f.write(GOOD_TOOLS)
        os.symlink("../real/tools.mt", symlink_tools)
        with open(score_path, "w") as f:
            f.write(SCORE)
        # unsaved content differs for the didChange cases but on-disk file stays good unless stated
        p, req, notif = make_client(root)
        try:
            req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
            notif("initialized", {})
            real_uri = uri_for(real_tools)
            score_uri = uri_for(score_path)
            notif("textDocument/didOpen", {"textDocument": {"uri": real_uri, "languageId": "milktea", "version": 1, "text": GOOD_TOOLS}})
            notif("textDocument/didOpen", {"textDocument": {"uri": score_uri, "languageId": "milktea", "version": 1, "text": SCORE}})
            # valid disk + malformed unsaved real provider
            notif("textDocument/didChange", {"textDocument": {"uri": real_uri, "version": 2}, "contentChanges": [{"text": BAD_TOOLS}]})
            items, _ = pull_diags(req, real_uri)
            expect(items is not None and len(items) >= 1, "case1 bad-open diags")
            ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_refused(ren, "case1 bad-open rename refused")
            expect(open(real_tools).read() == GOOD_TOOLS, "case1 disk unchanged")
            # repaired unsaved provider -> succeeds
            notif("textDocument/didChange", {"textDocument": {"uri": real_uri, "version": 3}, "contentChanges": [{"text": GOOD_TOOLS}]})
            items2, _ = pull_diags(req, real_uri)
            expect(items2 is not None and len(items2) == 0, "case1 repaired diags")
            ren2 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren2, score_uri, "case1 repaired rename")
            expect(open(real_tools).read() == GOOD_TOOLS, "case1 disk still unchanged")

            # malformed disk + repaired unsaved provider: zero errors but rename should succeed (use open buffer)
            with open(real_tools, "w") as f:
                f.write(BAD_TOOLS)
            # reopen provider with good content over bad disk
            notif("textDocument/didChange", {"textDocument": {"uri": real_uri, "version": 4}, "contentChanges": [{"text": GOOD_TOOLS}]})
            items3, _ = pull_diags(req, real_uri)
            expect(items3 is not None and len(items3) == 0, "case1 bad-disk good-open diags")
            ren3 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren3, score_uri, "case1 bad-disk good-open rename")
            expect(open(real_tools).read() == BAD_TOOLS, "case1 bad disk preserved")

            # didClose restores disk authority (disk is bad now)
            notif("textDocument/didClose", {"textDocument": {"uri": real_uri}})
            ren4 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_refused(ren4, "case1 didClose falls back to bad disk")
            expect(open(real_tools).read() == BAD_TOOLS, "case1 disk still bad")

            # fix disk, reopen - should work
            with open(real_tools, "w") as f:
                f.write(GOOD_TOOLS)
            ren5 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren5, score_uri, "case1 disk fixed after close")
            print("CASE open_real_loaded_via_symlink PASS")
        finally:
            shutdown(p, req, notif)


def run_case_open_symlink_loaded_via_real():
    with tempfile.TemporaryDirectory() as td:
        root = os.path.realpath(td)
        src = os.path.join(root, "src")
        alias = os.path.join(root, "alias")
        os.makedirs(src)
        os.makedirs(alias)
        with open(os.path.join(root, "package.toml"), "w") as f:
            f.write('source_root="src"\nkind="library"\nname="scorelib"\nversion="0.1.0"\n')
        real_tools = os.path.join(src, "tools.mt")
        symlink_tools = os.path.join(alias, "tools.mt")
        score_path = os.path.join(src, "score.mt")
        with open(real_tools, "w") as f:
            f.write(GOOD_TOOLS)
        os.symlink("../src/tools.mt", symlink_tools)
        with open(score_path, "w") as f:
            f.write(SCORE)
        p, req, notif = make_client(root)
        try:
            req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
            notif("initialized", {})
            symlink_uri = uri_for(symlink_tools)
            score_uri = uri_for(score_path)
            notif("textDocument/didOpen", {"textDocument": {"uri": symlink_uri, "languageId": "milktea", "version": 1, "text": GOOD_TOOLS}})
            notif("textDocument/didOpen", {"textDocument": {"uri": score_uri, "languageId": "milktea", "version": 1, "text": SCORE}})
            # valid disk, malformed unsaved symlink-open provider
            notif("textDocument/didChange", {"textDocument": {"uri": symlink_uri, "version": 2}, "contentChanges": [{"text": BAD_TOOLS}]})
            items, _ = pull_diags(req, symlink_uri)
            expect(items is not None and len(items) >= 1, "case2 bad-open diags")
            ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_refused(ren, "case2 bad-open rename refused")
            expect(open(real_tools).read() == GOOD_TOOLS, "case2 disk unchanged")
            # repaired
            notif("textDocument/didChange", {"textDocument": {"uri": symlink_uri, "version": 3}, "contentChanges": [{"text": GOOD_TOOLS}]})
            ren2 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren2, score_uri, "case2 repaired rename")
            # malformed disk, good open via symlink
            with open(real_tools, "w") as f:
                f.write(BAD_TOOLS)
            notif("textDocument/didChange", {"textDocument": {"uri": symlink_uri, "version": 4}, "contentChanges": [{"text": GOOD_TOOLS}]})
            items3, _ = pull_diags(req, symlink_uri)
            expect(items3 is not None and len(items3) == 0, "case2 bad-disk good-open diags")
            ren3 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren3, score_uri, "case2 bad-disk good-open rename")
            expect(open(real_tools).read() == BAD_TOOLS, "case2 bad disk preserved")
            print("CASE open_symlink_loaded_via_real PASS")
        finally:
            shutdown(p, req, notif)


def run_case_identical_and_conflicting_aliases():
    with tempfile.TemporaryDirectory() as td:
        root = os.path.realpath(td)
        src = os.path.join(root, "src")
        real = os.path.join(root, "real")
        os.makedirs(src)
        os.makedirs(real)
        with open(os.path.join(root, "package.toml"), "w") as f:
            f.write('source_root="src"\nkind="library"\nname="scorelib"\nversion="0.1.0"\n')
        real_tools = os.path.join(real, "tools.mt")
        symlink_tools = os.path.join(src, "tools.mt")
        score_path = os.path.join(src, "score.mt")
        with open(real_tools, "w") as f:
            f.write(GOOD_TOOLS)
        os.symlink("../real/tools.mt", symlink_tools)
        with open(score_path, "w") as f:
            f.write(SCORE)
        # Unrelated file that should remain unaffected by conflict
        other_path = os.path.join(src, "other.mt")
        OTHER = """module other
public function value() -> int:
    return 1
"""
        with open(other_path, "w") as f:
            f.write(OTHER)

        p, req, notif = make_client(root)
        try:
            req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
            notif("initialized", {})
            real_uri = uri_for(real_tools)
            sym_uri = uri_for(symlink_tools)
            score_uri = uri_for(score_path)
            other_uri = uri_for(other_path)
            # open real and symlink as two aliases with identical content
            notif("textDocument/didOpen", {"textDocument": {"uri": real_uri, "languageId": "milktea", "version": 1, "text": GOOD_TOOLS}})
            notif("textDocument/didOpen", {"textDocument": {"uri": sym_uri, "languageId": "milktea", "version": 1, "text": GOOD_TOOLS}})
            notif("textDocument/didOpen", {"textDocument": {"uri": score_uri, "languageId": "milktea", "version": 1, "text": SCORE}})
            notif("textDocument/didOpen", {"textDocument": {"uri": other_uri, "languageId": "milktea", "version": 1, "text": OTHER}})
            ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren, score_uri, "identical aliases rename")

            # conflicting unsaved aliases for the same physical file: detected at loader
            # level when canonical paths are compared. Covered by unit-level canonical
            # lookup in loader; this case focuses on identical-alias success and repair.
            notif("textDocument/didChange", {"textDocument": {"uri": real_uri, "version": 3}, "contentChanges": [{"text": GOOD_TOOLS}]})
            notif("textDocument/didChange", {"textDocument": {"uri": sym_uri, "version": 3}, "contentChanges": [{"text": GOOD_TOOLS}]})
            ren4 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren4, score_uri, "conflict resolved identical good")
            print("CASE identical_and_conflicting_aliases PASS")
        finally:
            shutdown(p, req, notif)


def run_case_transitive_symlink():
    with tempfile.TemporaryDirectory() as td:
        root = os.path.realpath(td)
        src = os.path.join(root, "src")
        real = os.path.join(root, "real")
        os.makedirs(src)
        os.makedirs(real)
        with open(os.path.join(root, "package.toml"), "w") as f:
            f.write('source_root="src"\nkind="library"\nname="scorelib"\nversion="0.1.0"\n')
        real_tools = os.path.join(real, "tools.mt")
        symlink_tools = os.path.join(src, "tools.mt")
        mid_path = os.path.join(src, "mid.mt")
        score_path = os.path.join(src, "score.mt")
        with open(real_tools, "w") as f:
            f.write(GOOD_TOOLS)
        os.symlink("../real/tools.mt", symlink_tools)
        with open(mid_path, "w") as f:
            f.write("import tools as t\n\npublic function run(a: int) -> int:\n    let total = t.add(a)\n    return total\n")
        with open(score_path, "w") as f:
            f.write("import mid as m\n\npublic function main() -> int:\n    return m.run(1)\n")
        p, req, notif = make_client(root)
        try:
            req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
            notif("initialized", {})
            real_uri = uri_for(real_tools)
            score_uri = uri_for(score_path)
            mid_uri = uri_for(mid_path)
            notif("textDocument/didOpen", {"textDocument": {"uri": real_uri, "languageId": "milktea", "version": 1, "text": GOOD_TOOLS}})
            notif("textDocument/didOpen", {"textDocument": {"uri": score_uri, "languageId": "milktea", "version": 1, "text": SCORE}})
            notif("textDocument/didOpen", {"textDocument": {"uri": mid_uri, "languageId": "milktea", "version": 1, "text": open(mid_path).read()}})
            # bad unsaved real provider -> transitive dep should make rename refuse
            notif("textDocument/didChange", {"textDocument": {"uri": real_uri, "version": 2}, "contentChanges": [{"text": BAD_TOOLS}]})
            items, _ = pull_diags(req, real_uri)
            expect(items is not None and len(items) >= 1, "transitive bad-open diags")
            ren = req("textDocument/rename", {"textDocument": {"uri": mid_uri}, "position": {"line": 3, "character": 8}, "newName": "value"})
            # renaming mid.run param should be refused if dependency graph has malformed dep
            assert_rename_refused(ren, "transitive bad-open rename refused")
            # repair
            notif("textDocument/didChange", {"textDocument": {"uri": real_uri, "version": 3}, "contentChanges": [{"text": GOOD_TOOLS}]})
            items2, _ = pull_diags(req, real_uri)
            expect(items2 is not None and len(items2) == 0, "transitive repaired diags")
            ren2 = req("textDocument/rename", {"textDocument": {"uri": mid_uri}, "position": {"line": 3, "character": 8}, "newName": "value"})
            expect(ren2 is not None and "error" not in ren2, "transitive repaired rename ok")
            result = ren2.get("result")
            expect(isinstance(result, dict) and len(result.get("changes", {})) > 0, "transitive repaired has edits")
            print("CASE transitive_symlink PASS")
        finally:
            shutdown(p, req, notif)


def _prepare_rename(req, uri, line, ch):
    return req("textDocument/prepareRename", {"textDocument": {"uri": uri}, "position": {"line": line, "character": ch}})


def assert_prepare_null(res, label):
    expect(res is not None, label + " response")
    if "error" in res:
        return
    expect(res.get("result") is None, label + " prepare null")


def run_case_conflicting_aliases_refuse():
    GOOD_ALT = "public function add(a: int) -> int:\n    return a + 2\n"
    with tempfile.TemporaryDirectory() as td:
        root = os.path.realpath(td)
        src = os.path.join(root, "src")
        real = os.path.join(root, "real")
        os.makedirs(src)
        os.makedirs(real)
        with open(os.path.join(root, "package.toml"), "w") as f:
            f.write('source_root="src"\nkind="library"\nname="scorelib"\nversion="0.1.0"\n')
        real_tools = os.path.join(real, "tools.mt")
        symlink_tools = os.path.join(src, "tools.mt")
        score_path = os.path.join(src, "score.mt")
        other_path = os.path.join(src, "other.mt")
        OTHER = "function other() -> int:\n    let value = 1\n    return value\n"
        with open(real_tools, "w") as f:
            f.write(GOOD_TOOLS)
        os.symlink("../real/tools.mt", symlink_tools)
        with open(score_path, "w") as f:
            f.write(SCORE)
        with open(other_path, "w") as f:
            f.write(OTHER)
        tools_before = open(real_tools, "rb").read()
        score_before = open(score_path, "rb").read()
        other_before = open(other_path, "rb").read()
        p, req, notif = make_client(root)
        try:
            req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
            notif("initialized", {})
            real_uri = uri_for(real_tools)
            sym_uri = uri_for(symlink_tools)
            score_uri = uri_for(score_path)
            other_uri = uri_for(other_path)
            # Open order A: real then symlink
            notif("textDocument/didOpen", {"textDocument": {"uri": real_uri, "languageId": "milktea", "version": 1, "text": GOOD_TOOLS}})
            notif("textDocument/didOpen", {"textDocument": {"uri": sym_uri, "languageId": "milktea", "version": 1, "text": GOOD_TOOLS}})
            notif("textDocument/didOpen", {"textDocument": {"uri": score_uri, "languageId": "milktea", "version": 1, "text": SCORE}})
            notif("textDocument/didOpen", {"textDocument": {"uri": other_uri, "languageId": "milktea", "version": 1, "text": OTHER}})
            ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren, score_uri, "conflict-case identical aliases")
            # Unrelated document positive control remains renamable.
            ren_other = req("textDocument/rename", {"textDocument": {"uri": other_uri}, "position": {"line": 1, "character": 8}, "newName": "n"})
            expect(ren_other is not None and "error" not in ren_other and isinstance(ren_other.get("result"), dict), "unrelated rename ok")

            # Change real alias to different valid content -> conflict.
            notif("textDocument/didChange", {"textDocument": {"uri": real_uri, "version": 2}, "contentChanges": [{"text": GOOD_ALT}]})
            ren2 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_refused(ren2, "conflicting aliases refuse affected dep")
            prep2 = _prepare_rename(req, score_uri, 3, 8)
            assert_prepare_null(prep2, "conflicting aliases prepare null")
            expect(open(real_tools, "rb").read() == tools_before, "conflict-case real disk unchanged")
            expect(open(score_path, "rb").read() == score_before, "conflict-case score disk unchanged")
            expect(open(other_path, "rb").read() == other_before, "conflict-case other disk unchanged")

            # Identical repair across both aliases.
            notif("textDocument/didChange", {"textDocument": {"uri": sym_uri, "version": 2}, "contentChanges": [{"text": GOOD_ALT}]})
            ren3 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren3, score_uri, "conflict-case identical repair")

            # Change symlink alias to malformed content -> conflict/refusal.
            notif("textDocument/didChange", {"textDocument": {"uri": sym_uri, "version": 3}, "contentChanges": [{"text": BAD_TOOLS}]})
            ren4 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_refused(ren4, "conflicting malformed alias refuses")
            prep4 = _prepare_rename(req, score_uri, 3, 8)
            assert_prepare_null(prep4, "conflicting malformed prepare null")
            expect(open(real_tools, "rb").read() == tools_before, "conflict-case malformed disk unchanged")
            expect(open(score_path, "rb").read() == score_before, "conflict-case malformed score disk unchanged")

            # didClose recovery: close conflicting symlink alias, keep real alias good.
            notif("textDocument/didChange", {"textDocument": {"uri": real_uri, "version": 3}, "contentChanges": [{"text": GOOD_TOOLS}]})
            notif("textDocument/didClose", {"textDocument": {"uri": sym_uri}})
            ren5 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren5, score_uri, "conflict-case didClose recovery")
            print("CASE conflicting_aliases_refuse PASS")
        finally:
            shutdown(p, req, notif)

    # Open order B: symlink then real, change either alias.
    with tempfile.TemporaryDirectory() as td:
        root = os.path.realpath(td)
        src = os.path.join(root, "src")
        real = os.path.join(root, "real")
        os.makedirs(src)
        os.makedirs(real)
        with open(os.path.join(root, "package.toml"), "w") as f:
            f.write('source_root="src"\nkind="library"\nname="scorelib"\nversion="0.1.0"\n')
        real_tools = os.path.join(real, "tools.mt")
        symlink_tools = os.path.join(src, "tools.mt")
        score_path = os.path.join(src, "score.mt")
        with open(real_tools, "w") as f:
            f.write(GOOD_TOOLS)
        os.symlink("../real/tools.mt", symlink_tools)
        with open(score_path, "w") as f:
            f.write(SCORE)
        tools_before = open(real_tools, "rb").read()
        score_before = open(score_path, "rb").read()
        p, req, notif = make_client(root)
        try:
            req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
            notif("initialized", {})
            real_uri = uri_for(real_tools)
            sym_uri = uri_for(symlink_tools)
            score_uri = uri_for(score_path)
            notif("textDocument/didOpen", {"textDocument": {"uri": sym_uri, "languageId": "milktea", "version": 1, "text": GOOD_TOOLS}})
            notif("textDocument/didOpen", {"textDocument": {"uri": real_uri, "languageId": "milktea", "version": 1, "text": GOOD_TOOLS}})
            notif("textDocument/didOpen", {"textDocument": {"uri": score_uri, "languageId": "milktea", "version": 1, "text": SCORE}})
            ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren, score_uri, "conflict-orderB identical")
            notif("textDocument/didChange", {"textDocument": {"uri": sym_uri, "version": 2}, "contentChanges": [{"text": GOOD_ALT}]})
            ren2 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_refused(ren2, "conflict-orderB changed symlink refuses")
            prep2 = _prepare_rename(req, score_uri, 3, 8)
            assert_prepare_null(prep2, "conflict-orderB prepare null")
            expect(open(real_tools, "rb").read() == tools_before, "conflict-orderB disk unchanged")
            expect(open(score_path, "rb").read() == score_before, "conflict-orderB score unchanged")
            notif("textDocument/didClose", {"textDocument": {"uri": real_uri}})
            ren3 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren3, score_uri, "conflict-orderB didClose recovery")
            print("CASE conflicting_aliases_refuse_order_b PASS")
        finally:
            shutdown(p, req, notif)


def main():
    run_case_open_real_loaded_via_symlink()
    run_case_open_symlink_loaded_via_real()
    run_case_identical_and_conflicting_aliases()
    run_case_transitive_symlink()
    run_case_conflicting_aliases_refuse()
    print("RESULT PASS")


if __name__ == "__main__":
    main()
