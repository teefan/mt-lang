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
    state = {"id": 300}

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


def disk_bytes(path):
    with open(path, "rb") as f:
        return f.read()


SCORE = "\n\nfunction main() -> int:\n    let total = 1\n    return total\n"
SCORE_TALLY = "\n\nfunction main() -> int:\n    let tally = 1\n    return tally\n"
SCORE_INTERP = "\n\nfunction main() -> int:\n    let total = 1\n    return f\"#{total}\"\n"
SCORE_INTERP_TALLY = "\n\nfunction main() -> int:\n    let tally = 1\n    return f\"#{tally}\"\n"

# zero-based line/char for 'total' decl and use in SCORE
DECL_POS = {"line": 3, "character": 8}
USE_POS = {"line": 4, "character": 11}
INTERP_POS = {"line": 4, "character": 15}  # inside #{total}

DECL_RANGE = {"start": {"line": 3, "character": 8}, "end": {"line": 3, "character": 13}}
USE_RANGE = {"start": {"line": 4, "character": 11}, "end": {"line": 4, "character": 16}}
INTERP_USE_RANGE = {"start": {"line": 4, "character": 15}, "end": {"line": 4, "character": 20}}


def setup(score_text=SCORE):
    td = tempfile.mkdtemp()
    root = os.path.realpath(td)
    src = os.path.join(root, "src")
    os.makedirs(src)
    with open(os.path.join(root, "package.toml"), "w") as f:
        f.write('source_root="src"\nkind="library"\nname="scorelib"\nversion="0.1.0"\n')
    real = os.path.join(src, "score.mt")
    alias = os.path.join(src, "alias.mt")
    with open(real, "wb") as f:
        f.write(score_text.encode("utf-8"))
    os.symlink("score.mt", alias)
    return root, real, alias


def open_doc(notif, path, text, version=1):
    notif("textDocument/didOpen", {"textDocument": {"uri": uri_for(path), "languageId": "milktea", "version": version, "text": text}})


def change_doc(notif, path, text, version):
    notif("textDocument/didChange", {"textDocument": {"uri": uri_for(path), "version": version}, "contentChanges": [{"text": text}]})


def close_doc(notif, path):
    notif("textDocument/didClose", {"textDocument": {"uri": uri_for(path)}})


def prepare(req, path, pos):
    return req("textDocument/prepareRename", {"textDocument": {"uri": uri_for(path)}, "position": pos})


def rename(req, path, pos, new_name="sum"):
    return req("textDocument/rename", {"textDocument": {"uri": uri_for(path)}, "position": pos, "newName": new_name})


def assert_prepare_ok(res, label, expected_range=DECL_RANGE, expected_placeholder="total"):
    expect(res is not None and "error" not in res, label + " response")
    result = res.get("result")
    expect(isinstance(result, dict), label + " dict")
    expect(result.get("range") == expected_range, label + " range")
    expect(result.get("placeholder") == expected_placeholder, label + " placeholder")


def assert_prepare_null(res, label):
    expect(res is not None, label + " response")
    expect("error" not in res, label + " no error")
    expect(res.get("result") is None, label + " null result")


def assert_rename_refused(res, label):
    expect(res is not None, label + " response")
    if "error" in res:
        err = res["error"]
        expect(isinstance(err.get("code"), int), label + " error code")
        msg = err.get("message", "")
        expect(isinstance(msg, str) and len(msg) > 0, label + " error message")
    result = res.get("result")
    if result is None:
        return
    if isinstance(result, dict):
        changes = result.get("changes")
        if isinstance(changes, dict):
            expect(all(not v for v in changes.values()), label + " no actionable changes")
        doc_changes = result.get("documentChanges")
        if isinstance(doc_changes, list):
            expect(len(doc_changes) == 0, label + " no actionable documentChanges")
        if "error" not in res:
            expect((changes is None or (isinstance(changes, dict) and len(changes) == 0)) and doc_changes is None, label + " no edits")
        return
    if "error" not in res:
        expect(False, label + " no edits")


def assert_rename_ok(res, path, label, edits, new_name="sum"):
    expect(res is not None and "error" not in res, label + " response ok")
    result = res.get("result")
    expect(isinstance(result, dict), label + " result dict")
    changes = result.get("changes") or {}
    expect(set(changes.keys()) == {uri_for(path)}, label + " only requested uri")
    flat = []
    for _, items in changes.items():
        for e in items:
            flat.append((e["range"]["start"]["line"], e["range"]["start"]["character"], e["range"]["end"]["line"], e["range"]["end"]["character"], e["newText"]))
    expected = []
    for r in edits:
        expected.append((r["start"]["line"], r["start"]["character"], r["end"]["line"], r["end"]["character"], new_name))
    expect(sorted(flat) == sorted(expected), label + " exact edits " + str(flat))


def assert_disk_unchanged(real, alias, real_before, alias_before, label):
    expect(disk_bytes(real) == real_before, label + " real disk unchanged")
    expect(disk_bytes(alias) == alias_before, label + " alias disk unchanged")


def run_real_only():
    root, real, alias = setup()
    real_before, alias_before = disk_bytes(real), disk_bytes(alias)
    p, req, notif = make_client(root)
    try:
        req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
        notif("initialized", {})
        open_doc(notif, real, SCORE)
        assert_prepare_ok(prepare(req, real, DECL_POS), "real_only prepare decl")
        assert_prepare_ok(prepare(req, real, USE_POS), "real_only prepare use", expected_range=USE_RANGE)
        assert_rename_ok(rename(req, real, DECL_POS), real, "real_only rename decl", [DECL_RANGE, USE_RANGE])
        assert_rename_ok(rename(req, real, USE_POS), real, "real_only rename use", [DECL_RANGE, USE_RANGE])
        assert_disk_unchanged(real, alias, real_before, alias_before, "real_only")
        print("CASE real_only PASS")
    finally:
        shutdown(p, req, notif)


def run_alias_only():
    root, real, alias = setup()
    real_before, alias_before = disk_bytes(real), disk_bytes(alias)
    p, req, notif = make_client(root)
    try:
        req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
        notif("initialized", {})
        open_doc(notif, alias, SCORE)
        # The bug: prepare succeeded but rename failed validation. Both must succeed.
        assert_prepare_ok(prepare(req, alias, DECL_POS), "alias_only prepare decl")
        assert_prepare_ok(prepare(req, alias, USE_POS), "alias_only prepare use", expected_range=USE_RANGE)
        assert_rename_ok(rename(req, alias, DECL_POS), alias, "alias_only rename decl", [DECL_RANGE, USE_RANGE])
        assert_rename_ok(rename(req, alias, USE_POS), alias, "alias_only rename use", [DECL_RANGE, USE_RANGE])
        assert_disk_unchanged(real, alias, real_before, alias_before, "alias_only")
        print("CASE alias_only PASS")
    finally:
        shutdown(p, req, notif)


def run_both_identical_real_cursor():
    root, real, alias = setup()
    real_before, alias_before = disk_bytes(real), disk_bytes(alias)
    p, req, notif = make_client(root)
    try:
        req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
        notif("initialized", {})
        open_doc(notif, real, SCORE)
        open_doc(notif, alias, SCORE)
        assert_prepare_ok(prepare(req, real, DECL_POS), "both_identical real prepare")
        assert_rename_ok(rename(req, real, DECL_POS), real, "both_identical real rename", [DECL_RANGE, USE_RANGE])
        assert_disk_unchanged(real, alias, real_before, alias_before, "both_identical_real")
        print("CASE both_identical_real_cursor PASS")
    finally:
        shutdown(p, req, notif)


def run_both_identical_alias_cursor():
    root, real, alias = setup()
    real_before, alias_before = disk_bytes(real), disk_bytes(alias)
    p, req, notif = make_client(root)
    try:
        req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
        notif("initialized", {})
        open_doc(notif, real, SCORE)
        open_doc(notif, alias, SCORE)
        assert_prepare_ok(prepare(req, alias, DECL_POS), "both_identical alias prepare")
        assert_rename_ok(rename(req, alias, DECL_POS), alias, "both_identical alias rename", [DECL_RANGE, USE_RANGE])
        assert_disk_unchanged(real, alias, real_before, alias_before, "both_identical_alias")
        print("CASE both_identical_alias_cursor PASS")
    finally:
        shutdown(p, req, notif)


def run_both_identical_alias_opened_first():
    root, real, alias = setup()
    real_before, alias_before = disk_bytes(real), disk_bytes(alias)
    p, req, notif = make_client(root)
    try:
        req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
        notif("initialized", {})
        open_doc(notif, alias, SCORE)
        open_doc(notif, real, SCORE)
        assert_prepare_ok(prepare(req, real, DECL_POS), "alias_first real prepare")
        assert_rename_ok(rename(req, real, DECL_POS), real, "alias_first real rename", [DECL_RANGE, USE_RANGE])
        assert_prepare_ok(prepare(req, alias, DECL_POS), "alias_first alias prepare")
        assert_rename_ok(rename(req, alias, DECL_POS), alias, "alias_first alias rename", [DECL_RANGE, USE_RANGE])
        assert_disk_unchanged(real, alias, real_before, alias_before, "alias_first")
        print("CASE both_identical_alias_opened_first PASS")
    finally:
        shutdown(p, req, notif)


def run_conflicting_real_changed_real_cursor():
    # real buffer changed to tally, alias still total => conflict
    root, real, alias = setup()
    real_before, alias_before = disk_bytes(real), disk_bytes(alias)
    p, req, notif = make_client(root)
    try:
        req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
        notif("initialized", {})
        open_doc(notif, real, SCORE)
        open_doc(notif, alias, SCORE)
        change_doc(notif, real, SCORE_TALLY, 2)
        pr = prepare(req, real, DECL_POS)
        rn = rename(req, real, DECL_POS)
        assert_prepare_null(pr, "conflict real_changed real prepare")
        assert_rename_refused(rn, "conflict real_changed real rename")
        # also alias cursor must not authorize
        pr_a = prepare(req, alias, DECL_POS)
        rn_a = rename(req, alias, DECL_POS)
        assert_prepare_null(pr_a, "conflict real_changed alias prepare")
        assert_rename_refused(rn_a, "conflict real_changed alias rename")
        assert_disk_unchanged(real, alias, real_before, alias_before, "conflict_real_changed")
        print("CASE conflicting_real_changed_real_cursor PASS")
    finally:
        shutdown(p, req, notif)


def run_conflicting_alias_changed_alias_cursor():
    # alias buffer changed to tally, real still total => conflict
    root, real, alias = setup()
    real_before, alias_before = disk_bytes(real), disk_bytes(alias)
    p, req, notif = make_client(root)
    try:
        req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
        notif("initialized", {})
        open_doc(notif, real, SCORE)
        open_doc(notif, alias, SCORE)
        change_doc(notif, alias, SCORE_TALLY, 2)
        pr_a = prepare(req, alias, DECL_POS)
        rn_a = rename(req, alias, DECL_POS)
        assert_prepare_null(pr_a, "conflict alias_changed alias prepare")
        assert_rename_refused(rn_a, "conflict alias_changed alias rename")
        pr_r = prepare(req, real, DECL_POS)
        rn_r = rename(req, real, DECL_POS)
        assert_prepare_null(pr_r, "conflict alias_changed real prepare")
        assert_rename_refused(rn_r, "conflict alias_changed real rename")
        assert_disk_unchanged(real, alias, real_before, alias_before, "conflict_alias_changed")
        print("CASE conflicting_alias_changed_alias_cursor PASS")
    finally:
        shutdown(p, req, notif)


def run_conflict_repair_and_didclose():
    root, real, alias = setup()
    real_before, alias_before = disk_bytes(real), disk_bytes(alias)
    unrelated_path = os.path.join(root, "src", "other.mt")
    with open(unrelated_path, "wb") as f:
        f.write(b"\n\nfunction other() -> int:\n    let value = 9\n    return value\n")
    unrelated_before = disk_bytes(unrelated_path)
    p, req, notif = make_client(root)
    try:
        req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
        notif("initialized", {})
        open_doc(notif, unrelated_path, "\n\nfunction other() -> int:\n    let value = 9\n    return value\n")
        open_doc(notif, real, SCORE)
        open_doc(notif, alias, SCORE)
        # make conflict
        change_doc(notif, real, SCORE_TALLY, 2)
        assert_prepare_null(prepare(req, real, DECL_POS), "conflict before repair prepare real")
        assert_rename_refused(rename(req, real, DECL_POS), "conflict before repair rename real")
        assert_prepare_null(prepare(req, alias, DECL_POS), "conflict before repair prepare alias")
        assert_rename_refused(rename(req, alias, DECL_POS), "conflict before repair rename alias")
        # repair: make real same as alias again
        change_doc(notif, real, SCORE, 3)
        assert_prepare_ok(prepare(req, real, DECL_POS), "repaired real prepare")
        assert_rename_ok(rename(req, real, DECL_POS), real, "repaired real rename", [DECL_RANGE, USE_RANGE])
        assert_prepare_ok(prepare(req, alias, DECL_POS), "repaired alias prepare")
        assert_rename_ok(rename(req, alias, DECL_POS), alias, "repaired alias rename", [DECL_RANGE, USE_RANGE])

        # conflict again, then close conflicting alias -> real should work
        change_doc(notif, alias, SCORE_TALLY, 2)
        assert_prepare_null(prepare(req, real, DECL_POS), "conflict2 prepare real")
        assert_rename_refused(rename(req, real, DECL_POS), "conflict2 rename real")
        close_doc(notif, alias)
        # after closing alias, only real (which is still SCORE from version 3) remains
        assert_prepare_ok(prepare(req, real, DECL_POS), "after close alias prepare real")
        assert_rename_ok(rename(req, real, DECL_POS), real, "after close alias rename real", [DECL_RANGE, USE_RANGE])

        assert_disk_unchanged(real, alias, real_before, alias_before, "conflict_repair")
        expect(disk_bytes(unrelated_path) == unrelated_before, "unrelated disk unchanged")
        print("CASE conflict_repair_and_didclose PASS")
    finally:
        shutdown(p, req, notif)


def run_conflict_other_opening_order():
    # open alias first, then real, then make conflict
    root, real, alias = setup()
    real_before, alias_before = disk_bytes(real), disk_bytes(alias)
    p, req, notif = make_client(root)
    try:
        req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
        notif("initialized", {})
        open_doc(notif, alias, SCORE)
        open_doc(notif, real, SCORE)
        change_doc(notif, real, SCORE_TALLY, 2)
        assert_prepare_null(prepare(req, alias, DECL_POS), "order2 prepare alias")
        assert_rename_refused(rename(req, alias, DECL_POS), "order2 rename alias")
        assert_prepare_null(prepare(req, real, DECL_POS), "order2 prepare real")
        assert_rename_refused(rename(req, real, DECL_POS), "order2 rename real")
        assert_disk_unchanged(real, alias, real_before, alias_before, "order2")
        print("CASE conflict_other_opening_order PASS")
    finally:
        shutdown(p, req, notif)


def run_interpolation_origins():
    root, real, alias = setup(SCORE_INTERP)
    real_before, alias_before = disk_bytes(real), disk_bytes(alias)
    p, req, notif = make_client(root)
    try:
        req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
        notif("initialized", {})
        open_doc(notif, alias, SCORE_INTERP)
        # alias only should work for interpolation origin
        assert_prepare_ok(prepare(req, alias, DECL_POS), "interp alias prepare decl")
        assert_prepare_ok(prepare(req, alias, INTERP_POS), "interp alias prepare use", expected_range=INTERP_USE_RANGE)
        assert_rename_ok(rename(req, alias, DECL_POS), alias, "interp alias rename decl", [DECL_RANGE, INTERP_USE_RANGE])
        assert_rename_ok(rename(req, alias, INTERP_POS), alias, "interp alias rename use", [DECL_RANGE, INTERP_USE_RANGE])
        # both open identical
        open_doc(notif, real, SCORE_INTERP)
        assert_rename_ok(rename(req, real, INTERP_POS), real, "interp real cursor rename use", [DECL_RANGE, INTERP_USE_RANGE])
        assert_rename_ok(rename(req, alias, INTERP_POS), alias, "interp alias cursor rename use", [DECL_RANGE, INTERP_USE_RANGE])
        # conflict
        change_doc(notif, real, SCORE_INTERP_TALLY, 2)
        assert_prepare_null(prepare(req, alias, DECL_POS), "interp conflict prepare")
        assert_rename_refused(rename(req, alias, INTERP_POS), "interp conflict rename alias")
        assert_rename_refused(rename(req, real, DECL_POS), "interp conflict rename real")
        assert_disk_unchanged(real, alias, real_before, alias_before, "interp")
        print("CASE interpolation_origins PASS")
    finally:
        shutdown(p, req, notif)


def run_conflict_real_changed_alias_opened_first():
    # both opening orders for conflict - alias opened first
    root, real, alias = setup()
    real_before, alias_before = disk_bytes(real), disk_bytes(alias)
    p, req, notif = make_client(root)
    try:
        req("initialize", {"processId": None, "rootUri": uri_for(root), "capabilities": {}})
        notif("initialized", {})
        open_doc(notif, alias, SCORE)
        open_doc(notif, real, SCORE)
        change_doc(notif, alias, SCORE_TALLY, 2)  # alias changed this time
        assert_prepare_null(prepare(req, real, DECL_POS), "alias_first_conflict prepare real")
        assert_rename_refused(rename(req, real, DECL_POS), "alias_first_conflict rename real")
        assert_prepare_null(prepare(req, alias, DECL_POS), "alias_first_conflict prepare alias")
        assert_rename_refused(rename(req, alias, DECL_POS), "alias_first_conflict rename alias")
        assert_disk_unchanged(real, alias, real_before, alias_before, "alias_first_conflict")
        print("CASE conflict_real_changed_alias_opened_first PASS")
    finally:
        shutdown(p, req, notif)


def main():
    run_real_only()
    run_alias_only()
    run_both_identical_real_cursor()
    run_both_identical_alias_cursor()
    run_both_identical_alias_opened_first()
    run_conflicting_real_changed_real_cursor()
    run_conflicting_alias_changed_alias_cursor()
    run_conflict_repair_and_didclose()
    run_conflict_other_opening_order()
    run_conflict_real_changed_alias_opened_first()
    run_interpolation_origins()
    print("RESULT PASS")


if __name__ == "__main__":
    main()
