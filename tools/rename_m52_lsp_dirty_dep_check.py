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
    import select, os as _os
    fd = p.stdout.fileno()
    headers = b""
    while b"\r\n\r\n" not in headers:
        r, _, _ = select.select([fd], [], [], timeout_s)
        if not r:
            return None
        ch = _os.read(fd, 1)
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
        chunk = _os.read(fd, length - len(body))
        if not chunk:
            return None
        body += chunk
    return json.loads(body.decode())


def make_client(root):
    p = subprocess.Popen(
        [exe, "lsp", "--stdio"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    state = {"id": 100}

    def _respond_server_request(msg):
        # Server->client requests (have method+id) must be answered so the server continues.
        mid = msg.get("id")
        method = msg.get("method")
        if method == "workspace/configuration":
            # return nulls for each requested item
            params = msg.get("params", {})
            if isinstance(params, list):
                items = params
            else:
                items = params.get("items", [])
            send(p, {"jsonrpc": "2.0", "id": mid, "result": [None for _ in items]})
        elif method == "client/registerCapability":
            send(p, {"jsonrpc": "2.0", "id": mid, "result": None})
        elif method == "window/workDoneProgress/create":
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
                _respond_server_request(msg)
                continue
            if msg.get("id") == req_id:
                return msg
            # notification or unrelated response; ignore

    def notif(method, params):
        send(p, {"jsonrpc": "2.0", "method": method, "params": params})

    def drain_notifications(timeout_s=0.3):
        msgs = []
        while True:
            msg = read_msg(p, timeout_s)
            if msg is None:
                break
            if "method" in msg and "id" in msg:
                _respond_server_request(msg)
                continue
            msgs.append(msg)
        return msgs

    return p, req, notif, drain_notifications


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
        raise AssertionError(label)


def uri_for(path):
    return "file://" + path


def pull_diags(req, uri):
    res = req("textDocument/diagnostic", {"textDocument": {"uri": uri}})
    if res is None:
        return None, res
    result = res.get("result")
    if result is None:
        return None, res
    # LSP full report: {"kind":"full","items":[...]}
    items = result.get("items")
    return items, res


GOOD_TOOLS = "public function add(a: int) -> int:\n    return a + 1\n"
BAD_TOOLS = "public function add(a: int ->\n"
SCORE = (
    "import tools as t\n"
    "\n"
    "function main() -> int:\n"
    "    let total = t.add(1)\n"
    "    return total\n"
)
SCORE_URI_NAME = "src/score.mt"
TOOLS_URI_NAME = "src/tools.mt"


def write_project(root, tools_text):
    os.makedirs(os.path.join(root, "src"), exist_ok=True)
    with open(os.path.join(root, "package.toml"), "w") as f:
        f.write('source_root="src"\nkind="library"\nname="scorelib"\nversion="0.1.0"\n')
    with open(os.path.join(root, "src", "tools.mt"), "w") as f:
        f.write(tools_text)
    with open(os.path.join(root, "src", "score.mt"), "w") as f:
        f.write(SCORE)


def open_project(req, notif, root):
    req("initialize", {
        "processId": os.getpid(),
        "rootUri": uri_for(root),
        "capabilities": {},
        "workspaceFolders": [{"uri": uri_for(root), "name": "scorelib"}],
    })
    notif("initialized", {})
    score_uri = uri_for(os.path.join(root, SCORE_URI_NAME))
    tools_uri = uri_for(os.path.join(root, TOOLS_URI_NAME))
    notif("textDocument/didOpen", {"textDocument": {"uri": score_uri, "languageId": "milktea", "version": 1, "text": SCORE}})
    notif("textDocument/didOpen", {"textDocument": {"uri": tools_uri, "languageId": "milktea", "version": 1, "text": open(os.path.join(root, TOOLS_URI_NAME)).read()}})
    return score_uri, tools_uri


def assert_no_disk_mutation(root, tools_before, score_before):
    tools_now = open(os.path.join(root, TOOLS_URI_NAME), "rb").read()
    score_now = open(os.path.join(root, SCORE_URI_NAME), "rb").read()
    if isinstance(tools_before, str):
        tools_before = tools_before.encode("utf-8")
    if isinstance(score_before, str):
        score_before = score_before.encode("utf-8")
    expect(tools_now == tools_before, "tools.mt disk unchanged")
    expect(score_now == score_before, "score.mt disk unchanged")


def assert_rename_refused(res, label):
    # Must be an error or null result (no actionable workspace edit)
    if res is None:
        raise AssertionError(label + ": no response")
    has_error = "error" in res and res["error"] is not None
    result = res.get("result")
    if isinstance(result, dict):
        changes = result.get("changes")
        if isinstance(changes, dict):
            expect(all(not v for v in changes.values()), label + ": no actionable changes")
        doc_changes = result.get("documentChanges")
        if isinstance(doc_changes, list):
            expect(len(doc_changes) == 0, label + ": no actionable documentChanges")
    if has_error:
        return
    expect(result is None, label + ": expected null/error refusal, got " + json.dumps(result))


def assert_rename_success(res, score_uri, label):
    expect(res is not None, label + ": no response")
    expect("error" not in res or res["error"] is None, label + ": unexpected error " + json.dumps(res.get("error")))
    result = res.get("result")
    expect(isinstance(result, dict), label + ": result not dict")
    changes = result.get("changes")
    expect(isinstance(changes, dict), label + ": missing changes")
    expect(list(changes.keys()) == [score_uri], label + ": exact edited URI set")
    edits = changes[score_uri]
    expect(len(edits) == 2, label + ": exact edit count")
    # declaration at line 3, char 8-13
    expect(edits[0]["range"]["start"] == {"line": 3, "character": 8}, label + ": decl start")
    expect(edits[0]["range"]["end"] == {"line": 3, "character": 13}, label + ": decl end")
    expect(edits[0]["newText"] == "sum", label + ": decl newText")
    # use at line 4, char 11-16 ("    return total")
    expect(edits[1]["range"]["start"] == {"line": 4, "character": 11}, label + ": use start")
    expect(edits[1]["range"]["end"] == {"line": 4, "character": 16}, label + ": use end")
    expect(edits[1]["newText"] == "sum", label + ": use newText")


def run_case_good_disk_bad_open():
    with tempfile.TemporaryDirectory() as td:
        root = td
        write_project(root, GOOD_TOOLS)
        score_before = open(os.path.join(root, SCORE_URI_NAME), "rb").read()
        tools_before = open(os.path.join(root, TOOLS_URI_NAME), "rb").read()
        p, req, notif, drain = make_client(root)
        try:
            score_uri, tools_uri = open_project(req, notif, root)
            # Make provider bad in editor (unsaved)
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 2}, "contentChanges": [{"text": BAD_TOOLS}]})
            # Pull provider diagnostics before rename (must reflect bad open buffer)
            items, diag_res = pull_diags(req, tools_uri)
            expect(diag_res is not None, "good_disk_bad_open: diagnostics response")
            expect(items is not None, "good_disk_bad_open: diagnostics items")
            expect(len(items) >= 1, "good_disk_bad_open: diagnostics show errors")
            # Rename should refuse (provider is broken in editor)
            ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_refused(ren, "good_disk_bad_open rename")
            assert_no_disk_mutation(root, tools_before, score_before)
            # Repair provider in editor
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 3}, "contentChanges": [{"text": GOOD_TOOLS}]})
            items2, _ = pull_diags(req, tools_uri)
            expect(items2 is not None, "good_disk_bad_open repaired: diagnostics items")
            expect(len(items2) == 0, "good_disk_bad_open repaired: diagnostics clear")
            ren2 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren2, score_uri, "good_disk_bad_open repaired rename")
            assert_no_disk_mutation(root, tools_before, score_before)
            print("CASE good_disk_bad_open PASS")
        finally:
            shutdown(p, req, notif)


def run_case_bad_disk_good_open():
    with tempfile.TemporaryDirectory() as td:
        root = td
        # Disk is bad
        write_project(root, BAD_TOOLS)
        score_before = open(os.path.join(root, SCORE_URI_NAME), "rb").read()
        tools_bad = open(os.path.join(root, TOOLS_URI_NAME), "rb").read()
        p, req, notif, drain = make_client(root)
        try:
            score_uri, tools_uri = open_project(req, notif, root)
            # Repair provider in editor (unsaved) while disk remains bad
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 2}, "contentChanges": [{"text": GOOD_TOOLS}]})
            items, diag_res = pull_diags(req, tools_uri)
            expect(diag_res is not None, "bad_disk_good_open: diagnostics response")
            expect(items is not None, "bad_disk_good_open: diagnostics items")
            expect(len(items) == 0, "bad_disk_good_open: diagnostics clear on repaired open")
            ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren, score_uri, "bad_disk_good_open rename")
            # Disk must remain bad (unchanged)
            expect(open(os.path.join(root, TOOLS_URI_NAME), "rb").read() == tools_bad, "bad_disk_good_open: tools disk still bad")
            expect(open(os.path.join(root, SCORE_URI_NAME), "rb").read() == score_before, "bad_disk_good_open: score disk unchanged")
            # Break provider again in editor
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 3}, "contentChanges": [{"text": BAD_TOOLS}]})
            items2, _ = pull_diags(req, tools_uri)
            expect(items2 is not None and len(items2) >= 1, "bad_disk_good_open broken again: diagnostics show errors")
            ren2 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_refused(ren2, "bad_disk_good_open broken again rename")
            expect(open(os.path.join(root, TOOLS_URI_NAME), "rb").read() == tools_bad, "bad_disk_good_open: tools disk still bad after refusal")
            expect(open(os.path.join(root, SCORE_URI_NAME), "rb").read() == score_before, "bad_disk_good_open: score disk unchanged after refusal")
            print("CASE bad_disk_good_open PASS")
        finally:
            shutdown(p, req, notif)


def run_case_use_cursor_and_didclose():
    with tempfile.TemporaryDirectory() as td:
        root = td
        write_project(root, GOOD_TOOLS)
        score_before = open(os.path.join(root, SCORE_URI_NAME), "rb").read()
        tools_before = open(os.path.join(root, TOOLS_URI_NAME), "rb").read()
        p, req, notif, drain = make_client(root)
        try:
            score_uri, tools_uri = open_project(req, notif, root)
            # Use cursor on return total (line 4, char 11)
            ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 4, "character": 11}, "newName": "sum"})
            assert_rename_success(ren, score_uri, "use_cursor rename")
            # Dirty bad provider should block
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 2}, "contentChanges": [{"text": BAD_TOOLS}]})
            items, _ = pull_diags(req, tools_uri)
            expect(items is not None and len(items) >= 1, "use_cursor bad diags")
            ren2 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 4, "character": 11}, "newName": "sum"})
            assert_rename_refused(ren2, "use_cursor dirty bad rename")
            # didClose restores disk authority (disk is good)
            notif("textDocument/didClose", {"textDocument": {"uri": tools_uri}})
            # after close, diagnostics/rename should use disk (good)
            ren3 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 4, "character": 11}, "newName": "sum"})
            assert_rename_success(ren3, score_uri, "use_cursor after didClose rename")
            assert_no_disk_mutation(root, tools_before, score_before)
            print("CASE use_cursor_and_didclose PASS")
        finally:
            shutdown(p, req, notif)


def run_case_unrelated_malformed_open_file():
    with tempfile.TemporaryDirectory() as td:
        root = td
        write_project(root, GOOD_TOOLS)
        # unrelated broken file
        unrelated = os.path.join(root, "src", "unrelated.mt")
        with open(unrelated, "w") as f:
            f.write("function broken( ->\n")
        score_before = open(os.path.join(root, SCORE_URI_NAME), "rb").read()
        tools_before = open(os.path.join(root, TOOLS_URI_NAME), "rb").read()
        p, req, notif, drain = make_client(root)
        try:
            score_uri, tools_uri = open_project(req, notif, root)
            unrelated_uri = uri_for(unrelated)
            notif("textDocument/didOpen", {"textDocument": {"uri": unrelated_uri, "languageId": "milktea", "version": 1, "text": "function broken( ->\n"}})
            items, _ = pull_diags(req, unrelated_uri)
            expect(items is not None and len(items) >= 1, "unrelated malformed has diagnostics")
            # rename in score should still work (unrelated file not a dependency)
            ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren, score_uri, "unrelated malformed rename")
            assert_no_disk_mutation(root, tools_before, score_before)
            print("CASE unrelated_malformed_open_file PASS")
        finally:
            shutdown(p, req, notif)


def run_case_disk_bad_but_closed_after_open_good():
    # bad disk, open good, close -> should revert to bad disk (refuse)
    with tempfile.TemporaryDirectory() as td:
        root = td
        write_project(root, BAD_TOOLS)
        score_before = open(os.path.join(root, SCORE_URI_NAME), "rb").read()
        tools_bad = open(os.path.join(root, TOOLS_URI_NAME), "rb").read()
        p, req, notif, drain = make_client(root)
        try:
            score_uri, tools_uri = open_project(req, notif, root)
            # repair in editor
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 2}, "contentChanges": [{"text": GOOD_TOOLS}]})
            ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren, score_uri, "bad_disk good_open before close")
            # close dirty buffer => disk authority (bad)
            notif("textDocument/didClose", {"textDocument": {"uri": tools_uri}})
            ren2 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_refused(ren2, "bad_disk after close")
            expect(open(os.path.join(root, TOOLS_URI_NAME), "rb").read() == tools_bad, "disk still bad")
            expect(open(os.path.join(root, SCORE_URI_NAME), "rb").read() == score_before, "score unchanged")
            print("CASE disk_bad_but_closed_after_open_good PASS")
        finally:
            shutdown(p, req, notif)


def run_case_transitive_dirty_dep():
    with tempfile.TemporaryDirectory() as td:
        root = td
        os.makedirs(os.path.join(root, "src"), exist_ok=True)
        with open(os.path.join(root, "package.toml"), "w") as f:
            f.write('source_root="src"\nkind="library"\nname="scorelib"\nversion="0.1.0"\n')
        with open(os.path.join(root, "src", "tools.mt"), "w") as f:
            f.write(GOOD_TOOLS)
        with open(os.path.join(root, "src", "mid.mt"), "w") as f:
            f.write("import tools as t\n\npublic function wrap(a: int) -> int:\n    return t.add(a)\n")
        score = "import mid as m\n\nfunction main() -> int:\n    let total = m.wrap(1)\n    return total\n"
        with open(os.path.join(root, "src", "score.mt"), "w") as f:
            f.write(score)
        score_before = score.encode()
        tools_before = GOOD_TOOLS.encode()
        mid_before = open(os.path.join(root, "src", "mid.mt"), "rb").read()
        mid_text = mid_before.decode()
        p, req, notif, _ = make_client(root)
        try:
            score_uri = uri_for(os.path.join(root, "src/score.mt"))
            tools_uri = uri_for(os.path.join(root, "src/tools.mt"))
            mid_uri = uri_for(os.path.join(root, "src/mid.mt"))
            req("initialize", {"processId": os.getpid(), "rootUri": uri_for(root), "capabilities": {}, "workspaceFolders": [{"uri": uri_for(root), "name": "scorelib"}]})
            notif("initialized", {})
            # open in mixed order (dep first, then mid, then score)
            notif("textDocument/didOpen", {"textDocument": {"uri": tools_uri, "languageId": "milktea", "version": 1, "text": GOOD_TOOLS}})
            notif("textDocument/didOpen", {"textDocument": {"uri": mid_uri, "languageId": "milktea", "version": 1, "text": mid_text}})
            notif("textDocument/didOpen", {"textDocument": {"uri": score_uri, "languageId": "milktea", "version": 1, "text": score}})
            # break deepest provider
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 2}, "contentChanges": [{"text": BAD_TOOLS}]})
            items, _ = pull_diags(req, tools_uri)
            expect(items is not None and len(items) >= 1, "transitive: deep diag errors")
            ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_refused(ren, "transitive dirty dep rename")
            assert_no_disk_mutation(os.path.join(root), tools_before, score_before)
            expect(open(os.path.join(root, "src/mid.mt"), "rb").read() == mid_before, "mid unchanged")
            # repair
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 3}, "contentChanges": [{"text": GOOD_TOOLS}]})
            ren2 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren2, score_uri, "transitive repaired rename")
            print("CASE transitive_dirty_dep PASS")
        finally:
            shutdown(p, req, notif)


def run_case_dirty_target_and_dirty_dep():
    with tempfile.TemporaryDirectory() as td:
        root = td
        write_project(root, GOOD_TOOLS)
        score_before = open(os.path.join(root, SCORE_URI_NAME), "rb").read()
        tools_before = open(os.path.join(root, TOOLS_URI_NAME), "rb").read()
        p, req, notif, _ = make_client(root)
        try:
            score_uri, tools_uri = open_project(req, notif, root)
            # dirty target (rename total->tally in buffer) AND dirty broken dep
            dirty_score = SCORE.replace("let total = t.add(1)", "let tally = t.add(1)").replace("return total", "return tally")
            notif("textDocument/didChange", {"textDocument": {"uri": score_uri, "version": 2}, "contentChanges": [{"text": dirty_score}]})
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 2}, "contentChanges": [{"text": BAD_TOOLS}]})
            items, _ = pull_diags(req, tools_uri)
            expect(items is not None and len(items) >= 1, "dirty target+dep: dep errors")
            ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_refused(ren, "dirty target+dirty dep rename")
            # repair dep, keep dirty target
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 3}, "contentChanges": [{"text": GOOD_TOOLS}]})
            ren2 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            expect(ren2 is not None and ("error" not in ren2 or ren2["error"] is None), "dirty target fixed dep rename ok")
            result = ren2.get("result")
            expect(isinstance(result, dict), "dirty target fixed dep result dict")
            changes = result.get("changes")
            edits = changes[score_uri]
            expect(len(edits) == 2, "dirty target fixed dep edit count")
            expect(edits[0]["range"]["start"] == {"line": 3, "character": 8}, "dirty target decl start")
            expect(edits[0]["newText"] == "sum", "dirty target newText")
            assert_no_disk_mutation(root, tools_before, score_before)
            print("CASE dirty_target_and_dirty_dep PASS")
        finally:
            shutdown(p, req, notif)


def run_case_two_importers_and_sequential_versions():
    with tempfile.TemporaryDirectory() as td:
        root = td
        os.makedirs(os.path.join(root, "src"), exist_ok=True)
        with open(os.path.join(root, "package.toml"), "w") as f:
            f.write('source_root="src"\nkind="library"\nname="scorelib"\nversion="0.1.0"\n')
        with open(os.path.join(root, "src", "tools.mt"), "w") as f:
            f.write(GOOD_TOOLS)
        score = "import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n"
        other = "import tools as t\n\npublic function other() -> int:\n    let value = t.add(2)\n    return value\n"
        with open(os.path.join(root, "src", "score.mt"), "w") as f:
            f.write(score)
        with open(os.path.join(root, "src", "other.mt"), "w") as f:
            f.write(other)
        tools_before = GOOD_TOOLS.encode()
        score_before = score.encode()
        other_before = other.encode()
        p, req, notif, _ = make_client(root)
        try:
            score_uri = uri_for(os.path.join(root, "src/score.mt"))
            other_uri = uri_for(os.path.join(root, "src/other.mt"))
            tools_uri = uri_for(os.path.join(root, "src/tools.mt"))
            req("initialize", {"processId": os.getpid(), "rootUri": uri_for(root), "capabilities": {}, "workspaceFolders": [{"uri": uri_for(root), "name": "scorelib"}]})
            notif("initialized", {})
            # open other first (different order), then score, then tools
            notif("textDocument/didOpen", {"textDocument": {"uri": other_uri, "languageId": "milktea", "version": 1, "text": other}})
            notif("textDocument/didOpen", {"textDocument": {"uri": score_uri, "languageId": "milktea", "version": 1, "text": score}})
            notif("textDocument/didOpen", {"textDocument": {"uri": tools_uri, "languageId": "milktea", "version": 1, "text": GOOD_TOOLS}})
            # sequential versions: good -> bad -> good -> bad -> good
            for ver, txt, should_ok in [(2, BAD_TOOLS, False), (3, GOOD_TOOLS, True), (4, BAD_TOOLS, False), (5, GOOD_TOOLS, True)]:
                notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": ver}, "contentChanges": [{"text": txt}]})
                items, _ = pull_diags(req, tools_uri)
                if should_ok:
                    expect(items is not None and len(items) == 0, f"v{ver} expected clean diags")
                    ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
                    assert_rename_success(ren, score_uri, f"v{ver} rename")
                else:
                    expect(items is not None and len(items) >= 1, f"v{ver} expected error diags")
                    ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
                    assert_rename_refused(ren, f"v{ver} rename")
            expect(open(os.path.join(root, "src/tools.mt"), "rb").read() == tools_before, "tools disk unchanged")
            expect(open(os.path.join(root, "src/score.mt"), "rb").read() == score_before, "score disk unchanged")
            expect(open(os.path.join(root, "src/other.mt"), "rb").read() == other_before, "other disk unchanged")
            print("CASE two_importers_and_sequential_versions PASS")
        finally:
            shutdown(p, req, notif)


def run_case_utf16_positions():
    # UTF-16 source with non-ascii content; positions are UTF-16 code units.
    # The identifier itself is ASCII (rename engine requires plain ASCII identifier).
    with tempfile.TemporaryDirectory() as td:
        root = td
        os.makedirs(os.path.join(root, "src"), exist_ok=True)
        with open(os.path.join(root, "package.toml"), "w") as f:
            f.write('source_root="src"\nkind="library"\nname="scorelib"\nversion="0.1.0"\n')
        tools = "public function add(a: int) -> int:\n    return a + 1\n"
        score = "import tools as t\n\n# café 🍣\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n"
        with open(os.path.join(root, "src", "tools.mt"), "w") as f:
            f.write(tools)
        with open(os.path.join(root, "src", "score.mt"), "w") as f:
            f.write(score)
        tools_before = tools.encode("utf-8")
        score_before = score.encode("utf-8")
        p, req, notif, _ = make_client(root)
        try:
            score_uri = uri_for(os.path.join(root, "src", "score.mt"))
            tools_uri = uri_for(os.path.join(root, "src", "tools.mt"))
            req("initialize", {"processId": os.getpid(), "rootUri": uri_for(root), "capabilities": {}, "workspaceFolders": [{"uri": uri_for(root), "name": "scorelib"}]})
            notif("initialized", {})
            notif("textDocument/didOpen", {"textDocument": {"uri": score_uri, "languageId": "milktea", "version": 1, "text": score}})
            notif("textDocument/didOpen", {"textDocument": {"uri": tools_uri, "languageId": "milktea", "version": 1, "text": tools}})
            ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 4, "character": 8}, "newName": "sum"})
            expect(ren is not None and ("error" not in ren or ren["error"] is None), "utf16 rename ok: " + json.dumps(ren))
            result = ren.get("result")
            expect(isinstance(result, dict), "utf16 result dict")
            changes = result["changes"]
            expect(list(changes.keys()) == [score_uri], "utf16 uri set")
            edits = changes[score_uri]
            expect(len(edits) == 2, "utf16 edit count")
            expect(edits[0]["range"]["start"] == {"line": 4, "character": 8}, "utf16 decl start")
            expect(edits[0]["range"]["end"] == {"line": 4, "character": 13}, "utf16 decl end")
            expect(edits[0]["newText"] == "sum", "utf16 decl text")
            expect(edits[1]["range"]["start"] == {"line": 5, "character": 11}, "utf16 use start")
            expect(edits[1]["range"]["end"] == {"line": 5, "character": 16}, "utf16 use end")
            expect(edits[1]["newText"] == "sum", "utf16 use text")
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 2}, "contentChanges": [{"text": BAD_TOOLS}]})
            items, _ = pull_diags(req, tools_uri)
            expect(items is not None and len(items) >= 1, "utf16 bad dep diags")
            ren2 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 4, "character": 8}, "newName": "sum"})
            assert_rename_refused(ren2, "utf16 dirty dep rename")
            assert_no_disk_mutation(root, tools_before, score_before)
            print("CASE utf16_positions PASS")
        finally:
            shutdown(p, req, notif)


def run_case_valid_i_roots():
    # dependency resolved via an extra workspace/module root (not source_root)
    with tempfile.TemporaryDirectory() as td:
        root = td
        os.makedirs(os.path.join(root, "src"), exist_ok=True)
        os.makedirs(os.path.join(root, "lib"), exist_ok=True)
        with open(os.path.join(root, "package.toml"), "w") as f:
            f.write('source_root="src"\nkind="library"\nname="scorelib"\nversion="0.1.0"\n')
        tools = "public function add(a: int) -> int:\n    return a + 1\n"
        with open(os.path.join(root, "lib", "tools.mt"), "w") as f:
            f.write(tools)
        score = "import tools as t\n\nfunction main() -> int:\n    let total = t.add(1)\n    return total\n"
        with open(os.path.join(root, "src", "score.mt"), "w") as f:
            f.write(score)
        tools_before = tools.encode("utf-8")
        score_before = score.encode("utf-8")
        p, req, notif, _ = make_client(root)
        try:
            score_uri = uri_for(os.path.join(root, "src", "score.mt"))
            tools_uri = uri_for(os.path.join(root, "lib", "tools.mt"))
            # include both src and lib as workspace roots so lib is discoverable
            req("initialize", {"processId": os.getpid(), "rootUri": uri_for(root), "capabilities": {}, "workspaceFolders": [
                {"uri": uri_for(root), "name": "scorelib"},
                {"uri": uri_for(os.path.join(root, "lib")), "name": "lib"},
            ]})
            notif("initialized", {})
            notif("textDocument/didOpen", {"textDocument": {"uri": tools_uri, "languageId": "milktea", "version": 1, "text": tools}})
            notif("textDocument/didOpen", {"textDocument": {"uri": score_uri, "languageId": "milktea", "version": 1, "text": score}})
            # dirty bad provider in lib root
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 2}, "contentChanges": [{"text": BAD_TOOLS}]})
            items, _ = pull_diags(req, tools_uri)
            expect(items is not None and len(items) >= 1, "i-roots bad dep diags")
            ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_refused(ren, "i-roots bad dep rename")
            # repair
            notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 3}, "contentChanges": [{"text": tools}]})
            items2, _ = pull_diags(req, tools_uri)
            expect(items2 is not None and len(items2) == 0, "i-roots repaired diags")
            ren2 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
            assert_rename_success(ren2, score_uri, "i-roots repaired rename")
            expect(open(os.path.join(root, "lib", "tools.mt"), "rb").read() == tools_before, "i-roots lib disk unchanged")
            expect(open(os.path.join(root, "src", "score.mt"), "rb").read() == score_before, "i-roots score disk unchanged")
            print("CASE valid_i_roots PASS")
        finally:
            shutdown(p, req, notif)


def run_case_stress_overlay_refresh():
    with tempfile.TemporaryDirectory() as td:
        root = td
        write_project(root, GOOD_TOOLS)
        score_before = open(os.path.join(root, SCORE_URI_NAME), "rb").read()
        tools_before = open(os.path.join(root, TOOLS_URI_NAME), "rb").read()
        p, req, notif, _ = make_client(root)
        try:
            score_uri, tools_uri = open_project(req, notif, root)
            for i in range(40):
                bad = BAD_TOOLS if (i % 2 == 0) else "public function add(a: int ->\n# broken\n"
                notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 2 + i * 2}, "contentChanges": [{"text": bad}]})
                items, _ = pull_diags(req, tools_uri)
                expect(items is not None and len(items) >= 1, f"stress {i} bad diags")
                ren = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
                assert_rename_refused(ren, f"stress {i} bad rename")
                notif("textDocument/didChange", {"textDocument": {"uri": tools_uri, "version": 3 + i * 2}, "contentChanges": [{"text": GOOD_TOOLS}]})
                items2, _ = pull_diags(req, tools_uri)
                expect(items2 is not None and len(items2) == 0, f"stress {i} good diags")
                ren2 = req("textDocument/rename", {"textDocument": {"uri": score_uri}, "position": {"line": 3, "character": 8}, "newName": "sum"})
                assert_rename_success(ren2, score_uri, f"stress {i} good rename")
            assert_no_disk_mutation(root, tools_before, score_before)
            print("CASE stress_overlay_refresh PASS")
        finally:
            shutdown(p, req, notif)


def main():
    run_case_good_disk_bad_open()
    run_case_bad_disk_good_open()
    run_case_use_cursor_and_didclose()
    run_case_unrelated_malformed_open_file()
    run_case_disk_bad_but_closed_after_open_good()
    run_case_transitive_dirty_dep()
    run_case_dirty_target_and_dirty_dep()
    run_case_two_importers_and_sequential_versions()
    run_case_utf16_positions()
    run_case_valid_i_roots()
    run_case_stress_overlay_refresh()
    print("RESULT PASS")


if __name__ == "__main__":
    main()
