import json
import os
import subprocess
import sys
import tempfile

exe = sys.argv[1] if len(sys.argv) > 1 else "./build/stage2/mtc"
exe = os.path.abspath(exe)


def send(p, msg):
    b = json.dumps(msg).encode()
    p.stdin.write(b"Content-Length: " + str(len(b)).encode() + b"\r\n\r\n" + b)
    p.stdin.flush()


def recv(p):
    headers = b""
    while b"\r\n\r\n" not in headers:
        ch = p.stdout.read(1)
        if not ch:
            return None
        headers += ch
    length = 0
    for line in headers.decode().split("\r\n"):
        if line.lower().startswith("content-length:"):
            length = int(line.split(":", 1)[1].strip())
    body = p.stdout.read(length)
    return json.loads(body.decode())


def make_client(root):
    p = subprocess.Popen(
        [exe, "lsp", "--stdio"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    state = {"id": 0}

    def req(method, params):
        state["id"] += 1
        send(p, {"jsonrpc": "2.0", "id": state["id"], "method": method, "params": params})
        while True:
            msg = recv(p)
            if msg is None:
                return None
            if msg.get("id") == state["id"]:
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
        p.terminate()
    except Exception:
        pass
    try:
        p.wait(timeout=5)
    except Exception:
        pass


def expect(condition, label):
    if not condition:
        raise AssertionError(label)


def validate_fresh(actual):
    # exact prepare-before
    prep1 = actual["prep1"]
    expect(prep1["result"]["range"]["start"] == {"line": 1, "character": 8}, "prep1 start")
    expect(prep1["result"]["range"]["end"] == {"line": 1, "character": 13}, "prep1 end")
    expect(prep1["result"]["placeholder"] == "total", "prep1 placeholder")

    # exact prepare-after (fresh buffer: total->tally at decl only)
    prep2 = actual["prep2"]
    expect(prep2["result"]["range"]["start"] == {"line": 1, "character": 8}, "prep2 start")
    expect(prep2["result"]["range"]["end"] == {"line": 1, "character": 13}, "prep2 end")
    expect(prep2["result"]["placeholder"] == "tally", "prep2 placeholder is fresh")

    # exact rename result
    ren = actual["ren"]
    changes = ren["result"]["changes"]
    expect(list(changes.keys()) == [actual["uri"]], "rename edited URI set")
    edits = changes[actual["uri"]]
    expect(len(edits) == 1, "rename edit count")
    expect(edits[0]["range"]["start"] == {"line": 1, "character": 8}, "rename edit start")
    expect(edits[0]["range"]["end"] == {"line": 1, "character": 13}, "rename edit end")
    expect(edits[0]["newText"] == "sum", "rename newText")
    # selected-span / freshness proof: use site on line 2 was NOT renamed
    expect(all(e["range"]["start"]["line"] != 2 for e in edits), "use site unchanged")

    # disk unchanged
    expect(actual["disk_after"] == actual["disk_before"], "disk bytes unchanged")

    # broken buffer refusal
    expect(actual["prep_broken"]["result"] is None, "broken prepare refused")
    broken_ren = actual["ren_broken"]
    broken_refused = ("error" in broken_ren and broken_ren["error"] is not None) or broken_ren.get("result") is None
    expect(broken_refused, "broken rename refused")


def mutation_proof(actual):
    # Each mutation must be detected by validate_fresh.
    mutations = []
    m = json.loads(json.dumps(actual)); m["prep1"]["result"]["placeholder"] = "tally"; mutations.append(("prep1 placeholder", m))
    m = json.loads(json.dumps(actual)); m["prep1"]["result"]["range"]["start"]["line"] = 99; mutations.append(("prep1 range", m))
    m = json.loads(json.dumps(actual)); m["prep2"]["result"]["placeholder"] = "total"; mutations.append(("prep2 stale placeholder", m))
    m = json.loads(json.dumps(actual)); m["ren"]["result"]["changes"][actual["uri"]][0]["newText"] = "WRONG"; mutations.append(("rename newText", m))
    m = json.loads(json.dumps(actual)); m["ren"]["result"]["changes"][actual["uri"]][0]["range"]["start"]["line"] = 99; mutations.append(("rename range line", m))
    m = json.loads(json.dumps(actual)); m["ren"]["result"]["changes"]["file:///wrong.mt"] = m["ren"]["result"]["changes"].pop(actual["uri"]); mutations.append(("rename uri", m))
    m = json.loads(json.dumps(actual)); extra = json.loads(json.dumps(m["ren"]["result"]["changes"][actual["uri"]][0])); extra["range"]["start"]["line"] = 2; extra["range"]["end"]["line"] = 2; extra["range"]["start"]["character"] = 11; extra["range"]["end"]["character"] = 16; m["ren"]["result"]["changes"][actual["uri"]].append(extra); mutations.append(("extra edit", m))
    m = json.loads(json.dumps(actual)); m["disk_after"] = m["disk_after"] + "\n"; mutations.append(("disk mutated", m))
    m = json.loads(json.dumps(actual)); m["prep_broken"]["result"] = {"placeholder": "x"}; mutations.append(("broken prep accepted", m))
    m = json.loads(json.dumps(actual)); m["ren_broken"] = {"jsonrpc": "2.0", "id": 99, "result": {"changes": {actual["uri"]: []}}}; mutations.append(("broken rename accepted", m))

    for name, mutated in mutations:
        try:
            validate_fresh(mutated)
        except AssertionError:
            print("MUTATION_CAUGHT", name)
            continue
        raise SystemExit(f"FAIL mutation not caught: {name}")


with tempfile.TemporaryDirectory() as td:
    root = td
    path = os.path.join(root, "m52_lsp_fresh.mt")
    src = "function main() -> int:\n    let total = 1\n    return total\n"
    with open(path, "w") as f:
        f.write(src)
    uri = "file://" + path
    disk_before = open(path).read()

    p, req, notif = make_client(root)
    try:
        req("initialize", {"processId": os.getpid(), "rootUri": "file://" + root, "capabilities": {}})
        notif("initialized", {})
        notif("textDocument/didOpen", {"textDocument": {"uri": uri, "languageId": "milktea", "version": 1, "text": src}})

        prep1 = req("textDocument/prepareRename", {"textDocument": {"uri": uri}, "position": {"line": 1, "character": 8}})
        print("PREP_BEFORE", json.dumps(prep1.get("result")))

        mutated = "function main() -> int:\n    let tally = 1\n    return total\n"
        notif("textDocument/didChange", {"textDocument": {"uri": uri, "version": 2}, "contentChanges": [{"text": mutated}]})

        prep2 = req("textDocument/prepareRename", {"textDocument": {"uri": uri}, "position": {"line": 1, "character": 8}})
        print("PREP_AFTER", json.dumps(prep2.get("result")))

        ren = req("textDocument/rename", {"textDocument": {"uri": uri}, "position": {"line": 1, "character": 8}, "newName": "sum"})
        print("RENAME_AFTER", json.dumps(ren.get("result")), json.dumps(ren.get("error")))

        broken = "function main() -> int:\n    let  = 1\n    return total\n"
        notif("textDocument/didChange", {"textDocument": {"uri": uri, "version": 3}, "contentChanges": [{"text": broken}]})
        prep_broken = req("textDocument/prepareRename", {"textDocument": {"uri": uri}, "position": {"line": 1, "character": 8}})
        ren_broken = req("textDocument/rename", {"textDocument": {"uri": uri}, "position": {"line": 1, "character": 8}, "newName": "sum"})
        print("BROKEN_PREP", json.dumps(prep_broken.get("result")))
        print("BROKEN_RENAME_ERR", json.dumps(ren_broken.get("error")))

        disk_after = open(path).read()

        actual = {
            "uri": uri,
            "prep1": prep1,
            "prep2": prep2,
            "ren": ren,
            "prep_broken": prep_broken,
            "ren_broken": ren_broken,
            "disk_before": disk_before,
            "disk_after": disk_after,
        }
        validate_fresh(actual)
        print("VALIDATE_FRESH PASS")
        mutation_proof(actual)
        print("RESULT PASS")
    finally:
        shutdown(p, req, notif)
